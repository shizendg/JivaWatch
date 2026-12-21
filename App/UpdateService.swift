// 下载与版本检查均由调用方触发；这里不存偏好、写文件或操作已安装的应用。
import Foundation
import CFNetwork
import CryptoKit
import Darwin
import os

// 错误只携带本地化所需的类别和状态码，避免把代理信息或带签名的临时地址显示给用户。
enum UpdateServiceError: Error, Equatable {
    case invalidProxy, proxyAuthentication, network, timeout
    case httpStatus(Int)
    case invalidRelease, untrustedURL, invalidSize, checksumMismatch
}

enum UpdateProxy: Sendable, Equatable, CustomStringConvertible {
    case system
    case direct
    case http(host: String, port: Int, username: String, password: String)

    // 即使调试时输出代理模式，也不展开用户名和密码。
    var description: String {
        switch self {
        case .system: return "system"
        case .direct: return "direct"
        case .http: return "http"
        }
    }

    // 自定义代理接受域名、IPv4 和带或不带方括号的 IPv6。主机栏不可混入端口、凭据或路径。
    private static func proxyHost(_ input: String) -> String? {
        guard !input.isEmpty, input.utf8.count <= 253, !input.utf8.contains(0) else { return nil }
        if input.contains(":") {
            let host = input.first == "[" && input.last == "]" ? String(input.dropFirst().dropLast()) : input
            var address = in6_addr()
            return inet_pton(AF_INET6, host, &address) == 1 ? host.lowercased() : nil
        }
        if input.allSatisfy({ $0.isNumber || $0 == "." }) {
            var address = in_addr()
            return inet_pton(AF_INET, input, &address) == 1 ? input : nil
        }
        for label in input.split(separator: ".", omittingEmptySubsequences: false) {
            guard !label.isEmpty, label.utf8.count <= 63, label.first != "-", label.last != "-",
                  label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
            else { return nil }
        }
        return input.lowercased()
    }

    // 允许匿名代理或只有用户名的代理，拒绝孤立密码和不能安全编码的认证字段。
    func validate() throws {
        guard case let .http(host, port, username, password) = self else { return }
        guard Self.proxyHost(host) != nil, (1...65535).contains(port),
              !username.isEmpty || password.isEmpty, !username.contains(":"),
              username.rangeOfCharacter(from: .controlCharacters) == nil,
              password.rangeOfCharacter(from: .controlCharacters) == nil
        else { throw UpdateServiceError.invalidProxy }
    }

    // 只修改本次会话。HTTPS 目标由 CFNetwork 用 HTTP CONNECT 转发，凭据不放入配置或请求头。
    func configure(_ configuration: URLSessionConfiguration) throws {
        try validate()
        switch self {
        // nil 继承系统代理。直连须显式覆盖为空字典，只作用于当前会话。
        case .system: configuration.connectionProxyDictionary = nil
        case .direct: configuration.connectionProxyDictionary = [:]
        case let .http(host, port, _, _):
            guard let name = Self.proxyHost(host) else { throw UpdateServiceError.invalidProxy }
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: name,
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        }
    }

    // 仅响应用户指定的代理首次发出的认证挑战。源站、其他代理及重试均不能拿到凭据。
    func credential(for space: URLProtectionSpace, previousFailures: Int) -> URLCredential? {
        guard case let .http(host, port, username, password) = self, !username.isEmpty,
              previousFailures == 0, space.isProxy(), space.port == port,
              let expected = Self.proxyHost(host), Self.proxyHost(space.host) == expected,
              space.authenticationMethod == NSURLAuthenticationMethodHTTPBasic ||
              space.authenticationMethod == NSURLAuthenticationMethodHTTPDigest else { return nil }
        return URLCredential(user: username, password: password, persistence: .none)
    }
}

// 只有通过仓库、标签和附件校验后才能创建下载描述。界面仅接触版本、文件名、字节数和发布页。
struct UpdateRelease: Sendable, Equatable {
    let version: String
    let fileName: String
    let size: Int
    let releaseURL: URL
    fileprivate let downloadURL: URL
    fileprivate let sha256: String

    // 字节数与摘要都必须匹配。即使 CDN 返回成功状态，也不能把错误页面当作安装包交给用户。
    func verify(_ data: Data) throws {
        guard data.count == size else { throw UpdateServiceError.invalidSize }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw UpdateServiceError.checksumMismatch }
    }
}

enum UpdateService {
    private static let repository = "https://github.com/shizendg/JivaWatch/releases"
    private static let api = "https://api.github.com/repos/shizendg/JivaWatch/releases"
    private static let latest = URL(string: api + "/latest")!
    private static let metadataLimit = 1024 * 1024
    private static let zipLimit = 64 * 1024 * 1024

    // 只解码校验所需的 GitHub 字段。其他平台或校验文件允许没有摘要。
    private struct ReleaseInfo: Decodable {
        let id: Int
        let url, htmlUrl, tagName: String
        let draft, prerelease: Bool
        let assets: [Asset]

        struct Asset: Decodable {
            let name, state, browserDownloadUrl: String
            let size: Int
            let digest: String?
        }
    }

    // 检查公开仓库的最新正式版。本机版本相同或更高时返回 nil，任务取消时抛出 CancellationError。
    static func check(currentVersion: String, proxy: UpdateProxy = .direct) async throws -> UpdateRelease? {
        try Task.checkCancellation()
        let current = try versionNumbers(currentVersion)
        let data = try await fetch(latest, proxy: proxy, expectedSize: nil)
        let result = try parse(data, current: current)
        try Task.checkCancellation()
        return result
    }

    // 只有用户请求下载时才调用。完成校验后把内容交给调用方选择的保存流程。
    static func download(_ release: UpdateRelease, proxy: UpdateProxy = .direct) async throws -> Data {
        try Task.checkCancellation()
        let data = try await fetch(release.downloadURL, proxy: proxy, expectedSize: release.size)
        try release.verify(data)
        try Task.checkCancellation()
        return data
    }

    // 只接受三段十进制版本，拒绝符号、溢出、前导零和测试版后缀。
    static func versionNumbers(_ text: String) throws -> [Int] {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw UpdateServiceError.invalidRelease }
        return try parts.map { part in
            guard let value = Int(part), value >= 0, String(value) == part else { throw UpdateServiceError.invalidRelease }
            return value
        }
    }

    // 用可信的仓库前缀和验证过的标签构造地址，要求 API 中的发布页、附件名与完整下载地址吻合。
    static func parse(_ data: Data, current: [Int]) throws -> UpdateRelease? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let info = try? decoder.decode(ReleaseInfo.self, from: data), !info.draft, !info.prerelease,
              info.id > 0, info.tagName.hasPrefix("MacOS-v") || info.tagName.hasPrefix("v")
        else { throw UpdateServiceError.invalidRelease }
        let version = String(info.tagName.dropFirst(info.tagName.hasPrefix("v") ? 1 : 7))
        let remote = try versionNumbers(version)
        let fileName = "JivaWatch-\(version)-macOS.zip"
        let page = "\(repository)/tag/\(info.tagName)"
        let download = "\(repository)/download/\(info.tagName)/\(fileName)"
        guard info.url == "\(api)/\(info.id)", info.htmlUrl == page, let releaseURL = URL(string: page)
        else { throw UpdateServiceError.untrustedURL }
        let matches = info.assets.filter { $0.name == fileName }
        guard matches.count == 1, let zip = matches.first, zip.state == "uploaded"
        else { throw UpdateServiceError.invalidRelease }
        guard zip.browserDownloadUrl == download, let downloadURL = URL(string: download)
        else { throw UpdateServiceError.untrustedURL }
        guard (1...zipLimit).contains(zip.size) else { throw UpdateServiceError.invalidSize }
        guard let digest = zip.digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71,
              digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit })
        else { throw UpdateServiceError.checksumMismatch }
        guard current.lexicographicallyPrecedes(remote) else { return nil }
        return UpdateRelease(version: version, fileName: fileName, size: zip.size, releaseURL: releaseURL,
                             downloadURL: downloadURL, sha256: digest.dropFirst(7).lowercased())
    }

    // 检查最终响应。拒绝重定向后 URLSession 会交回 3xx，不能把它当作更新数据。
    static func validate(_ response: URLResponse, original: URL, limit: Int) throws {
        guard let http = response as? HTTPURLResponse else { throw UpdateServiceError.network }
        if (300...399).contains(http.statusCode) { throw UpdateServiceError.untrustedURL }
        if http.statusCode == 407 { throw UpdateServiceError.proxyAuthentication }
        guard http.statusCode == 200 else { throw UpdateServiceError.httpStatus(http.statusCode) }
        guard let url = http.url, url == original || (original != latest && UpdateDelegate.allowsAsset(url))
        else { throw UpdateServiceError.untrustedURL }
        guard response.expectedContentLength <= limit else { throw UpdateServiceError.invalidSize }
    }

    // 使用临时会话和流式读取。无 Content-Length 或长度不实的响应也受逐字节上限约束。
    private static func fetch(_ url: URL, proxy: UpdateProxy, expectedSize: Int?) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = expectedSize == nil ? 30 : 120
        try proxy.configure(configuration)
        let delegate = UpdateDelegate(proxy: proxy, downloadURL: expectedSize == nil ? nil : url)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("JivaWatch", forHTTPHeaderField: "User-Agent")
        request.setValue(expectedSize == nil ? "application/vnd.github+json" : "application/octet-stream",
                         forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let limit = expectedSize ?? metadataLimit
            try validate(response, original: url, limit: limit)
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw UpdateServiceError.invalidSize }
                if data.count.isMultiple(of: 16384) { try Task.checkCancellation() }
                data.append(byte)
            }
            try Task.checkCancellation()
            return data
        } catch {
            throw delegate.failure(for: error)
        }
    }
}

// 每个会话限制到一次检查或下载，禁止把 API 请求或临时资源地址重定向至其他站点。
final class UpdateDelegate: NSObject, URLSessionTaskDelegate {
    private let proxy: UpdateProxy
    private let downloadURL: URL?
    private let rejectedProxy = OSAllocatedUnfairLock(initialState: false)

    // API 检查传入 nil，仅 ZIP 下载可跳转到 GitHub 资源服务器。
    init(proxy: UpdateProxy, downloadURL: URL?) {
        self.proxy = proxy
        self.downloadURL = downloadURL
    }

    // 仅允许 HTTPS、默认端口与 GitHub 的发布附件路径。临时签名参数由 GitHub 生成，不记录。
    static func allowsAsset(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host,
              ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(host),
              url.port == nil || url.port == 443, url.user == nil, url.password == nil, url.fragment == nil
        else { return false }
        let parts = url.path(percentEncoded: true).split(separator: "/", omittingEmptySubsequences: false)
        // GitHub 的资源地址以仓库数字 ID 区分同一台 CDN 上的不同项目。
        return parts.count == 4 && parts[1] == "github-production-release-asset" &&
               parts[2] == "1505484186" && UUID(uuidString: String(parts[3])) != nil
    }

    // 只允许从目标附件跳转一次。重新构造请求，避免沿用原请求的认证字段。
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let downloadURL, response.url == downloadURL, let url = request.url,
              Self.allowsAsset(url) else { return nil }
        var next = URLRequest(url: url)
        next.setValue("JivaWatch", forHTTPHeaderField: "User-Agent")
        return next
    }

    // 证书信任交给系统。自定义代理只使用本次传入的凭据，不查询或写入系统凭据库。
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        authentication(for: challenge.protectionSpace, previousFailures: challenge.previousFailureCount)
    }

    // URLSession 在拒绝代理认证后也会报告 cancelled，单独记录本次会话拒绝的原因。
    func authentication(for space: URLProtectionSpace, previousFailures: Int)
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust { return (.performDefaultHandling, nil) }
        guard space.isProxy() else { return (.rejectProtectionSpace, nil) }
        if case .system = proxy { return (.performDefaultHandling, nil) }
        guard let credential = proxy.credential(for: space, previousFailures: previousFailures) else {
            rejectedProxy.withLock { $0 = true }
            return (.cancelAuthenticationChallenge, nil)
        }
        return (.useCredential, credential)
    }

    // 任务主动取消优先于网络层错误；其余结果按本次认证状态和 URL 错误分类。
    func failure(for error: Error) -> Error {
        if Task.isCancelled || error is CancellationError { return CancellationError() }
        if rejectedProxy.withLock({ $0 }) { return UpdateServiceError.proxyAuthentication }
        if let failure = error as? UpdateServiceError { return failure }
        if (error as? URLError)?.code == .timedOut { return UpdateServiceError.timeout }
        return UpdateServiceError.network
    }
}
