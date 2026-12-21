// 在仓库根目录运行。默认只使用合成数据，额外指定 --live 时才访问公开的 GitHub 稳定版。
// mkdir -p .build
// xcrun swiftc -O -swift-version 5 -warnings-as-errors App/UpdateService.swift Tests/UpdateServiceTests.swift -o .build/update-tests
// .build/update-tests
// .build/update-tests --live
import Foundation
import CryptoKit
import CFNetwork

@main
enum UpdateServiceTests {
    private static let repo = "https://github.com/shizendg/JivaWatch/releases"
    private static let api = "https://api.github.com/repos/shizendg/JivaWatch/releases"
    private static let bytes = Data([0x50, 0x4b, 0x03, 0x04])
    private static let hash = "sha256:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    private static let asset = "https://release-assets.githubusercontent.com/github-production-release-asset/1505484186/00000000-1234-1234-1234-000000000000"

    // 每个反例必须抛出预期错误，不能用空结果或任意异常冒充失败。
    private static func expect(_ failure: UpdateServiceError, _ operation: () throws -> Void) {
        do {
            try operation()
            preconditionFailure("没有拒绝异常输入")
        } catch {
            precondition(error as? UpdateServiceError == failure, "错误分类不符")
        }
    }

    // 生成最小 GitHub 响应，允许每个测试只替换要核验的字段。
    private static func release(_ tag: String = "MacOS-v1.10.0", overrides: [String: Any] = [:],
                                assetOverrides: [String: Any] = [:], current: [Int] = [1, 9, 10]) throws -> UpdateRelease? {
        let version = tag.components(separatedBy: "v").last!
        let name = "JivaWatch-\(version)-macOS.zip"
        var zip: [String: Any] = ["name": name, "digest": hash, "size": bytes.count, "state": "uploaded",
                                  "browser_download_url": "\(repo)/download/\(tag)/\(name)"]
        zip.merge(assetOverrides) { _, replacement in replacement }
        var response: [String: Any] = ["id": 1, "url": api + "/1", "html_url": "\(repo)/tag/\(tag)",
                                       "tag_name": tag, "draft": false, "prerelease": false, "assets": [zip]]
        response.merge(overrides) { _, replacement in replacement }
        return try UpdateService.parse(JSONSerialization.data(withJSONObject: response), current: current)
    }

    // 检查新旧标签、数值比较、来源、附件和 SHA-256。更高的开发版本不能被提示降级。
    private static func checkReleases() throws {
        let result = try release()
        guard let result else { preconditionFailure("未发现新版") }
        precondition(result.version == "1.10.0" && result.fileName == "JivaWatch-1.10.0-macOS.zip")
        precondition(result.size == bytes.count && result.releaseURL.absoluteString == repo + "/tag/MacOS-v1.10.0")
        let legacy = try release("v0.1.1", current: [0, 1, 0])
        let same = try release("MacOS-v0.1.2", current: [0, 1, 2])
        let older = try release("MacOS-v0.1.2", current: [0, 1, 3])
        precondition(legacy?.version == "0.1.1" && same == nil && older == nil)
        for tag in ["Linux-v1.10.0", "Windows-v1.10.0", "1.10.0", "v1.2", "v1..2", "v1.02.3", "v1.+2.3",
                    "v1.-1.3", "v1.2.3-beta", "v1.2.3.4", "v1.2.3/zip", "v999999999999999999999.1.0"] {
            expect(.invalidRelease) { _ = try release(tag) }
        }
        for flag in ["draft", "prerelease"] {
            expect(.invalidRelease) { _ = try release(overrides: [flag: true]) }
        }
        expect(.invalidRelease) { _ = try UpdateService.parse(Data(), current: [0, 1, 1]) }
        expect(.invalidRelease) { _ = try release(assetOverrides: ["state": "new"]) }
        expect(.invalidRelease) { _ = try release(assetOverrides: ["name": "JivaWatch-1.10.0-Windows.zip"]) }
        expect(.untrustedURL) { _ = try release(overrides: ["url": "https://api.github.com/repos/other/JivaWatch/releases/1"]) }
        expect(.untrustedURL) { _ = try release(overrides: ["html_url": "\(repo)/tag/v1.10.0"]) }
        expect(.untrustedURL) { _ = try release(assetOverrides: ["browser_download_url": "https://github.com/other/file"]) }
        for size in [-1, 0, 64 * 1024 * 1024 + 1] {
            expect(.invalidSize) { _ = try release(assetOverrides: ["size": size]) }
        }
        for digest in [NSNull(), "sha256:123", "sha256:" + String(repeating: "x", count: 64), "md5:" + hash] as [Any] {
            expect(.checksumMismatch) { _ = try release(assetOverrides: ["digest": digest]) }
        }
        try result.verify(bytes)
        expect(.invalidSize) { try result.verify(Data()) }
        expect(.checksumMismatch) { try result.verify(Data(repeating: 0, count: bytes.count)) }
    }

    // 在实际 URLSession 的配置副本上解析 GitHub 的 HTTPS 代理，既不发请求也不改系统设置。
    private static func verifyRoute(_ configuration: URLSessionConfiguration, expected: CFString) {
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        guard let settings = session.configuration.connectionProxyDictionary else {
            preconditionFailure("直连或自定义代理不能继承系统设置")
        }
        for address in [api + "/latest", repo, asset] {
            let routes = CFNetworkCopyProxiesForURL(URL(string: address)! as CFURL, settings as CFDictionary)
                .takeRetainedValue() as! [[String: Any]]
            precondition(routes.count == 1 && routes[0][kCFProxyTypeKey as String] as? String == expected as String)
        }
    }

    // 代理配置不含认证信息。验证来源挑战、缺少账号和错误密码均不会泄露凭据或被误认为用户取消。
    private static func checkProxy() throws {
        for host in ["", "user@proxy", "http://proxy", "host:3128", "host/path", "a..b", "1.2.3.999", "x\nhost"] {
            expect(.invalidProxy) { try UpdateProxy.http(host: host, port: 80, username: "", password: "").validate() }
        }
        for port in [0, -1, 65536] {
            expect(.invalidProxy) { try UpdateProxy.http(host: "localhost", port: port, username: "", password: "").validate() }
        }
        let password = UUID().uuidString
        expect(.invalidProxy) { try UpdateProxy.http(host: "proxy", port: 80, username: "", password: password).validate() }
        let anonymous = UpdateProxy.http(host: "[::1]", port: 8080, username: "", password: "")
        let proxy = UpdateProxy.http(host: "proxy.example", port: 3128, username: "test", password: password)
        let configuration = URLSessionConfiguration.ephemeral
        try UpdateProxy.system.configure(configuration)
        precondition(configuration.connectionProxyDictionary == nil)
        try UpdateProxy.direct.configure(configuration)
        precondition(configuration.connectionProxyDictionary?.isEmpty == true)
        try anonymous.configure(configuration)
        try proxy.configure(configuration)
        let fields = configuration.connectionProxyDictionary!
        precondition(fields[kCFNetworkProxiesHTTPSProxy as String] as? String == "proxy.example")
        precondition(fields[kCFNetworkProxiesHTTPSPort as String] as? Int == 3128)
        precondition(!String(describing: fields).contains(password) && !String(reflecting: proxy).contains(password))
        verifyRoute(configuration, expected: kCFProxyTypeHTTPS)
        try UpdateProxy.direct.configure(configuration)
        verifyRoute(configuration, expected: kCFProxyTypeNone)
        try UpdateProxy.system.configure(configuration)
        precondition(configuration.connectionProxyDictionary == nil)
        let origin = URLProtectionSpace(host: "proxy.example", port: 3128, protocol: "https", realm: nil,
                                        authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
        let expected = URLProtectionSpace(proxyHost: "proxy.example", port: 3128, type: NSURLProtectionSpaceHTTPSProxy,
                                          realm: nil, authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
        let delegate = UpdateDelegate(proxy: proxy, downloadURL: nil)
        precondition(delegate.authentication(for: origin, previousFailures: 0).1 == nil)
        let credential = delegate.authentication(for: expected, previousFailures: 0).1
        precondition(credential?.password == password && credential?.persistence == URLCredential.Persistence.none)
        let wrongHost = UpdateProxy.http(host: "other", port: 3128, username: "test", password: password)
        let wrongPort = UpdateProxy.http(host: "proxy.example", port: 123, username: "test", password: password)
        for (mode, failures) in [(anonymous, 0), (proxy, 1), (wrongHost, 0), (wrongPort, 0)] {
            let request = UpdateDelegate(proxy: mode, downloadURL: nil)
            let decision = request.authentication(for: expected, previousFailures: failures)
            precondition(decision.0 == .cancelAuthenticationChallenge && decision.1 == nil)
            precondition(request.failure(for: URLError(.cancelled)) as? UpdateServiceError == .proxyAuthentication)
            precondition(request.failure(for: CancellationError()) is CancellationError)
        }
        precondition(delegate.failure(for: URLError(.timedOut)) as? UpdateServiceError == .timeout)
        precondition(delegate.failure(for: URLError(.notConnectedToInternet)) as? UpdateServiceError == .network)
    }

    // 构造跳转请求但不启动任务，检查状态码、长度限制和凭据清除。
    private static func checkHTTP() async throws {
        let url = URL(string: "\(repo)/download/MacOS-v1.10.0/JivaWatch-1.10.0-macOS.zip")!
        let apiURL = URL(string: api + "/latest")!
        let cdn = URL(string: asset + "?temporary=1")!
        let headers = ["Content-Length": "4"]
        for status in [302, 403, 407, 429, 500] {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            let error: UpdateServiceError = status == 302 ? .untrustedURL : (status == 407 ? .proxyAuthentication : .httpStatus(status))
            expect(error) { try UpdateService.validate(response, original: url, limit: 4) }
        }
        let response = HTTPURLResponse(url: cdn, statusCode: 200, httpVersion: nil, headerFields: headers)!
        try UpdateService.validate(response, original: url, limit: 4)
        expect(.invalidSize) { try UpdateService.validate(response, original: url, limit: 3) }
        expect(.untrustedURL) { try UpdateService.validate(response, original: apiURL, limit: 4) }
        for invalid in [asset.replacingOccurrences(of: "https:", with: "http:"),
                        asset.replacingOccurrences(of: "1505484186", with: "123"),
                        asset.replacingOccurrences(of: ".com/", with: ".com.evil.example/"),
                        asset.replacingOccurrences(of: ".com/", with: ".com:8443/"),
                        asset.replacingOccurrences(of: "https://", with: "https://x@"), asset + "#fragment"] {
            precondition(!UpdateDelegate.allowsAsset(URL(string: invalid)!))
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url)
        let delegate = UpdateDelegate(proxy: .direct, downloadURL: url)
        let hop = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        var request = URLRequest(url: cdn)
        request.setValue("test", forHTTPHeaderField: "Proxy-Authorization")
        let allowed = await delegate.urlSession(session, task: task, willPerformHTTPRedirection: hop, newRequest: request)
        precondition(allowed?.url == cdn && allowed?.value(forHTTPHeaderField: "Proxy-Authorization") == nil)
        let denied = await delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request)
        precondition(denied == nil)
    }

    // 默认测试无需联网。可选实测仅在内存中校验公开 ZIP，不安装或覆盖应用。
    static func main() async throws {
        try checkReleases()
        try checkProxy()
        try await checkHTTP()
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await UpdateService.check(currentVersion: "0.1.1")
                return false
            } catch { return error is CancellationError }
        }.value
        precondition(cancelled)
        print("更新服务离线测试通过")
        if CommandLine.arguments.contains("--live") {
            guard let release = try await UpdateService.check(currentVersion: "0.1.1") else {
                preconditionFailure("未发现高于 0.1.1 的公开版本")
            }
            let data = try await UpdateService.download(release)
            print("已验证", release.fileName, data.count, SHA256.hash(data: data))
        }
    }
}
