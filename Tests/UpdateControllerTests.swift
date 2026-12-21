// 独立运行，不联网、不打开窗口。所有输入均为合成数据，偏好和保存测试使用独立目录。
// mkdir -p .build
// xcrun swiftc -O -swift-version 5 -warnings-as-errors App/UpdateService.swift App/UpdateController.swift Tests/UpdateControllerTests.swift -o .build/update-controller-tests
// .build/update-controller-tests
import Foundation
import CryptoKit

// 测试控制时钟与响应的先后次序，特意允许被取消的请求稍后返回，验证旧结果不会污染新操作。
@MainActor
private final class UpdateHarness {
    var ticks: [(hours: Int, continuation: CheckedContinuation<Void, Never>)] = []
    var checks: [(proxy: UpdateProxy, continuation: CheckedContinuation<UpdateRelease?, Error>)] = []
    var downloads: [CheckedContinuation<Data, Error>] = []
    var downloadProxies: [UpdateProxy] = []

    // 每个测试使用自己的控制器，检查实际传入的版本和代理。
    func makeController(_ defaults: UserDefaults) -> UpdateController {
        UpdateController(defaults: defaults, currentVersion: "0.1.2", request: { version, proxy in
            precondition(version == "0.1.2")
            return try await self.check(proxy)
        }, fetch: { release, proxy in
            let bytes = try await self.download(proxy)
            try release.verify(bytes)
            return bytes
        }, sleep: { hours in await self.sleep(hours) })
    }

    // 下次网络请求由用例在主线程指定结果，避免真实时序引入随机性。
    private func check(_ proxy: UpdateProxy) async throws -> UpdateRelease? {
        try await withCheckedThrowingContinuation { checks.append((proxy, $0)) }
    }

    // 不通过网络取得文件，字节仍须通过真实的校验逻辑。
    private func download(_ proxy: UpdateProxy) async throws -> Data {
        downloadProxies.append(proxy)
        return try await withCheckedThrowingContinuation { downloads.append($0) }
    }

    // 显式推进一次定时间隔。
    private func sleep(_ hours: Int) async {
        await withCheckedContinuation { ticks.append((hours, $0)) }
    }
}

@main
@MainActor
enum UpdateControllerTests {
    private static let bytes = Data([0x50, 0x4b, 0x03, 0x04])

    // 用真实解析器建立可信的发布描述，生产代码不提供绕过校验的初始化入口。
    private static func makeRelease() throws -> UpdateRelease {
        let api = "https://api.github.com/repos/shizendg/JivaWatch/releases"
        let web = "https://github.com/shizendg/JivaWatch/releases"
        let tag = "MacOS-v0.1.3"
        let name = "JivaWatch-0.1.3-macOS.zip"
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let asset: [String: Any] = ["name": name, "state": "uploaded", "size": bytes.count, "digest": "sha256:" + hash,
                                    "browser_download_url": "\(web)/download/\(tag)/\(name)"]
        let response: [String: Any] = ["id": 42, "url": api + "/42", "html_url": web + "/tag/" + tag,
                                       "tag_name": tag, "draft": false, "prerelease": false, "assets": [asset]]
        guard let release = try UpdateService.parse(JSONSerialization.data(withJSONObject: response), current: [0, 1, 2])
        else { preconditionFailure("未发现测试版本") }
        return release
    }

    // 等待显式信号，失败时标出等待点，避免异步回归测试无限挂起。
    private static func until(_ condition: () -> Bool, line: UInt = #line) async {
        let end = ContinuousClock.now.advanced(by: .seconds(4))
        while !condition() {
            precondition(ContinuousClock.now < end, "异步状态未就绪，测试行 \(line)")
            await Task.yield()
        }
    }

    // 未选择、缺少或损坏的代理模式默认直连，明确选择的系统代理和自定义代理应跨进程保留。
    private static func verifyProxyDefaults(_ defaults: UserDefaults) throws {
        precondition(UpdateProxyMode.allCases == [.direct, .system, .http])
        for saved: [String: Any] in [[:], ["scheduled": true], ["proxyMode": "unsupported"], ["proxyMode": 1]] {
            let preferences = UpdatePreferences(saved: saved)
            let proxy = try preferences.proxy(username: "", password: "")
            precondition(preferences.proxyMode == .direct && proxy == .direct)
        }
        let harness = UpdateHarness()
        let controller = harness.makeController(defaults)
        controller.preferences.proxyMode = .system
        let system = harness.makeController(defaults).preferences
        let systemProxy = try system.proxy(username: "", password: "")
        precondition(system.proxyMode == .system && systemProxy == .system)
        controller.preferences.proxyMode = .http
        controller.preferences.proxyHost = "proxy.example"
        let custom = harness.makeController(defaults).preferences
        let customProxy = try custom.proxy(username: "", password: "")
        precondition(customProxy == .http(host: "proxy.example", port: 8080, username: "", password: ""))
        controller.restoreDefaults()
        precondition(controller.preferences.proxyMode == .direct)
        precondition(harness.makeController(defaults).preferences.proxyMode == .direct)
    }

    // 首次启动、重复启动、关掉启动检查以及定时器与手动请求发生竞争的情况。
    private static func scheduling(_ defaults: UserDefaults, next: UpdateRelease) async {
        let harness = UpdateHarness()
        let updates = harness.makeController(defaults)
        precondition(updates.preferences == UpdatePreferences() && updates.preferences.proxyMode == .direct)
        updates.start()
        updates.start()
        await until { harness.checks.count == 1 && harness.ticks.count == 1 }
        precondition(harness.ticks[0].hours == 24 && harness.checks[0].proxy == .direct)
        updates.checkNow()
        harness.ticks.removeFirst().continuation.resume()
        await until { harness.ticks.count == 1 }
        precondition(harness.checks.count == 1)
        updates.preferences.checkAtLaunch = false
        precondition(!updates.busy)
        updates.checkNow()
        await until { harness.checks.count == 2 }
        harness.checks.removeLast().continuation.resume(returning: next)
        await until { updates.release == next && !updates.busy }
        let success = updates.lastCheck
        precondition(success != nil)
        harness.checks.removeFirst().continuation.resume(returning: nil)

        // 改间隔使旧等待失效，旧等待恢复也不能立即触发新请求。
        updates.preferences.intervalText = "1"
        await until { harness.ticks.count == 2 }
        harness.ticks.removeFirst().continuation.resume()
        precondition(harness.ticks[0].hours == 1)
        harness.ticks.removeFirst().continuation.resume()
        await until { harness.checks.count == 1 && harness.ticks.count == 1 }
        precondition(updates.release == next)
        updates.preferences.scheduled = false
        precondition(!updates.busy)
        harness.checks.removeFirst().continuation.resume(throwing: UpdateServiceError.network)
        harness.ticks.removeFirst().continuation.resume()

        let reopened = harness.makeController(defaults)
        precondition(reopened.lastCheck == success)
        reopened.start()
        precondition(!reopened.busy && !reopened.preferences.scheduled && !reopened.preferences.checkAtLaunch)
        reopened.preferences.intervalText = "168"
        reopened.preferences.scheduled = true
        await until { harness.ticks.count == 1 }
        precondition(!reopened.busy && harness.checks.isEmpty && harness.ticks[0].hours == 168)
        harness.ticks.removeFirst().continuation.resume()
        await until { harness.checks.count == 1 && harness.ticks.count == 1 }
        harness.checks.removeFirst().continuation.resume(returning: nil)
        await until { reopened.status == .current }
        reopened.preferences.scheduled = false
        harness.ticks.removeFirst().continuation.resume()
        precondition(updates.status == .idle && updates.release == next)
    }

    // 检验临时凭据、错误提示、取消竞态、边界及还原设置的作用范围。
    private static func preferences(_ defaults: UserDefaults) async {
        defaults.set(["network", "fan"], forKey: "menuMetrics")
        let harness = UpdateHarness()
        let updates = harness.makeController(defaults)
        for invalid in ["", "0", "169", "-1", "1.5"] {
            updates.preferences.intervalText = invalid
            updates.checkNow()
            precondition(updates.status == .failed(.interval) && !updates.busy)
        }
        updates.preferences.intervalText = "168"
        updates.preferences.proxyMode = .http
        updates.preferences.proxyHost = "http://demo:fictional@localhost:8080"
        updates.checkNow()
        precondition(updates.status == .failed(.host) && !updates.busy)
        precondition(harness.makeController(defaults).preferences.proxyHost.isEmpty)
        updates.preferences.proxyHost = "example.invalid"
        for invalid in ["", "0", "65536", "1.5"] {
            updates.preferences.portText = invalid
            updates.checkNow()
            precondition(updates.status == .failed(.port))
        }
        updates.preferences.portText = "65535"
        updates.preferences.proxyAuth = true
        updates.username = "demo"
        updates.checkNow()
        precondition(updates.status == .failed(.credentials))
        updates.password = "fictional"
        updates.checkNow()
        await until { harness.checks.count == 1 }
        precondition(harness.checks[0].proxy == .http(host: "example.invalid", port: 65535, username: "demo", password: "fictional"))
        let saved = defaults.dictionary(forKey: UpdatePreferences.key)!
        precondition(!saved.description.contains("fictional") && !saved.description.contains("demo"))
        let reloaded = harness.makeController(defaults)
        precondition(reloaded.preferences == updates.preferences && reloaded.username.isEmpty && reloaded.password.isEmpty)
        reloaded.checkNow()
        precondition(reloaded.status == .failed(.credentials))
        updates.preferences.proxyMode = .direct
        precondition(!updates.busy && updates.username.isEmpty && updates.password.isEmpty)
        updates.checkNow()
        await until { harness.checks.count == 2 }
        precondition(harness.checks[1].proxy == .direct)
        harness.checks.removeFirst().continuation.resume(returning: nil)
        harness.checks.removeFirst().continuation.resume(throwing: UpdateServiceError.timeout)
        await until { updates.status == .failed(.timeout) }
        precondition(updates.lastCheck == nil)
        updates.preferences.proxyMode = .http
        updates.username = "example"
        updates.password = "sample"
        updates.preferences.proxyAuth = false
        precondition(updates.username.isEmpty && updates.password.isEmpty)
        updates.restoreDefaults()
        precondition(updates.preferences == UpdatePreferences() && updates.status == .restored)
        precondition(defaults.object(forKey: UpdatePreferences.key) == nil)
        precondition(harness.makeController(defaults).preferences.proxyMode == .direct)
        precondition(defaults.stringArray(forKey: "menuMetrics") == ["network", "fan"])
        precondition(harness.checks.isEmpty)
    }

    // 保存只允许用户选定的本地 ZIP，拒绝校验失败、非 ZIP、取消及改代理后迟到的响应。
    private static func saving(_ defaults: UserDefaults, next: UpdateRelease, directory: URL) async throws {
        let harness = UpdateHarness()
        let updates = harness.makeController(defaults)
        let destination = directory.appendingPathComponent(next.fileName)
        updates.checkNow()
        await until { harness.checks.count == 1 }
        harness.checks.removeFirst().continuation.resume(returning: next)
        await until { updates.release == next }
        updates.download { _ in preconditionFailure("校验失败不能打开保存面板") }
        await until { harness.downloads.count == 1 }
        harness.downloads.removeFirst().resume(returning: Data([1, 2, 3, 4]))
        await until { updates.status == .failed(.integrity) }
        updates.download { _ in preconditionFailure("取消后不能再打开保存面板") }
        await until { harness.downloads.count == 1 }
        precondition(harness.downloadProxies == [.direct, .direct])
        updates.preferences.proxyMode = .system
        harness.downloads.removeFirst().resume(returning: bytes)
        updates.download { name in
            precondition(name == next.fileName)
            return nil
        }
        await until { harness.downloads.count == 1 }
        harness.downloads.removeFirst().resume(returning: bytes)
        await until { !updates.busy }
        precondition(!FileManager.default.fileExists(atPath: destination.path) && updates.release == next)
        let wrong = directory.appendingPathComponent("not-a-zip.txt")
        updates.download { _ in wrong }
        await until { harness.downloads.count == 1 }
        harness.downloads.removeFirst().resume(returning: bytes)
        await until { updates.status == .failed(.save) }
        precondition(!FileManager.default.fileExists(atPath: wrong.path))
        updates.download { _ in destination }
        await until { harness.downloads.count == 1 }
        updates.checkNow()
        precondition(updates.status == .downloading && harness.checks.isEmpty)
        harness.downloads.removeFirst().resume(returning: bytes)
        await until { updates.status == .saved }
        let saved = try Data(contentsOf: destination)
        precondition(saved == bytes && harness.downloadProxies.last == .system)
    }

    static func main() async throws {
        let suite = "JivaWatch.UpdateTests." + UUID().uuidString
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build").appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("无法创建测试偏好域") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let next = try makeRelease()
        try verifyProxyDefaults(defaults)
        await scheduling(defaults, next: next)
        defaults.removePersistentDomain(forName: suite)
        await preferences(defaults)
        defaults.removePersistentDomain(forName: suite)
        try await saving(defaults, next: next, directory: directory)
        try FileManager.default.removeItem(at: directory)
        for (input, expected) in [(UpdateServiceError.proxyAuthentication, UpdateProblem.authentication),
                                  (.httpStatus(429), .rateLimit), (.httpStatus(403), .rateLimit),
                                  (.httpStatus(500), .server(500)), (.invalidRelease, .invalidRelease),
                                  (.network, .network), (.timeout, .timeout), (.invalidSize, .integrity),
                                  (.untrustedURL, .invalidRelease)] {
            precondition(UpdateProblem(input) == expected)
        }
        print("更新调度、重入与取消、代理隐私、错误分类、校验后选择与原子保存通过")
    }
}
