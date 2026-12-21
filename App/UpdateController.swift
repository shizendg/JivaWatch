// 应用委托持有更新调度器，关窗不会结束定时任务。界面只观察状态和用户的设置。
import Combine
import Foundation

enum UpdateProxyMode: String, CaseIterable {
    case direct, system, http
}

// 只列可持久化的设置。用户名和密码没有对应的存储键。
struct UpdatePreferences: Equatable {
    static let key = "updateSettings"
    var checkAtLaunch = true
    var scheduled = true
    var intervalText = "24"
    var proxyMode = UpdateProxyMode.direct
    var proxyHost = ""
    var portText = "8080"
    var proxyAuth = false

    // 对每一项独立校验。布尔值与整数在属性列表中都可能桥接为 NSNumber。
    init(saved: [String: Any] = [:]) {
        for (key, value) in saved {
            if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
                switch key {
                case "checkAtLaunch": checkAtLaunch = number.boolValue
                case "scheduled": scheduled = number.boolValue
                case "proxyAuth": proxyAuth = number.boolValue
                default: break
                }
            } else if let number = value as? Int {
                if key == "intervalHours", (1...168).contains(number) { intervalText = String(number) }
                if key == "proxyPort", (1...65535).contains(number) { portText = String(number) }
            }
        }
        if let mode = saved["proxyMode"] as? String, let selected = UpdateProxyMode(rawValue: mode) { proxyMode = selected }
        if let host = saved["proxyHost"] as? String { proxyHost = Self.validHost(host) ?? "" }
    }

    var intervalHours: Int? {
        guard intervalText.allSatisfy(\.isNumber), let value = Int(intervalText), (1...168).contains(value) else { return nil }
        return value
    }

    var proxyPort: Int? {
        guard portText.allSatisfy(\.isNumber), let value = Int(portText), (1...65535).contains(value) else { return nil }
        return value
    }

    // 与网络层共用主机校验，禁止把含账号、密码、协议或路径的 URL 存进主机字段。
    private static func validHost(_ input: String) -> String? {
        let host = input.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try UpdateProxy.http(host: host, port: 1, username: "", password: "").validate()
            return host
        } catch {
            return nil
        }
    }

    // 只保存有效的主机和数字，编辑框中的临时草稿不会被当成连接参数。
    var stored: [String: Any] {
        ["checkAtLaunch": checkAtLaunch, "scheduled": scheduled, "intervalHours": intervalHours ?? 24,
         "proxyMode": proxyMode.rawValue, "proxyHost": Self.validHost(proxyHost) ?? "",
         "proxyPort": proxyPort ?? 8080, "proxyAuth": proxyAuth]
    }

    // 凭据仅在使用自定义代理且明确启用认证时参与本次请求。
    func proxy(username: String, password: String) throws -> UpdateProxy {
        switch proxyMode {
        case .system: return .system
        case .direct: return .direct
        case .http:
            guard let host = Self.validHost(proxyHost) else { throw UpdateProblem.host }
            guard let port = proxyPort else { throw UpdateProblem.port }
            if proxyAuth && (username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty) {
                throw UpdateProblem.credentials
            }
            let proxy = UpdateProxy.http(host: host, port: port, username: proxyAuth ? username : "",
                                         password: proxyAuth ? password : "")
            do { try proxy.validate() } catch { throw UpdateProblem.credentials }
            return proxy
        }
    }
}

// 不传递底层错误原文或请求地址，避免错误提示、日志和读屏暴露代理或临时下载地址。
enum UpdateProblem: Error, Equatable {
    case interval, host, port, credentials, authentication, network, timeout, rateLimit
    case server(Int), invalidRelease, integrity, save

    init(_ error: Error) {
        if let problem = error as? Self { self = problem; return }
        switch error as? UpdateServiceError {
        case .invalidProxy: self = .host
        case .proxyAuthentication: self = .authentication
        case .timeout: self = .timeout
        case .httpStatus(403), .httpStatus(429): self = .rateLimit
        case .httpStatus(let code): self = .server(code)
        case .untrustedURL, .invalidRelease: self = .invalidRelease
        case .invalidSize, .checksumMismatch: self = .integrity
        case .network, nil: self = .network
        }
    }
}

@MainActor
final class UpdateController: ObservableObject {
    enum Status: Equatable {
        case idle, checking, current, downloading, choosing, saving, saved, restored, failed(UpdateProblem)
    }

    private enum Action { case launch, scheduled, manual, download }
    private let defaults: UserDefaults
    private let lastCheckKey = "updateLastCheck"
    private let request: (String, UpdateProxy) async throws -> UpdateRelease?
    private let fetch: (UpdateRelease, UpdateProxy) async throws -> Data
    private let sleep: (Int) async throws -> Void
    private var started = false
    private var timer: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var action: Action?
    let currentVersion: String

    @Published private(set) var status = Status.idle
    @Published private(set) var release: UpdateRelease?
    @Published private(set) var lastCheck: Date?
    @Published var preferences: UpdatePreferences {
        didSet {
            guard oldValue != preferences else { return }
            defaults.set(preferences.stored, forKey: UpdatePreferences.key)
            if preferences.proxyMode != oldValue.proxyMode || preferences.proxyHost != oldValue.proxyHost ||
                preferences.portText != oldValue.portText || preferences.proxyAuth != oldValue.proxyAuth {
                // 更改目的主机时也清空认证字段，防止把凭据发给另一台代理。
                username = ""
                password = ""
                proxyChanged()
            }
            if !preferences.checkAtLaunch && action == .launch { cancel() }
            if preferences.scheduled != oldValue.scheduled || preferences.intervalHours != oldValue.intervalHours {
                if action == .scheduled { cancel() }
                reschedule()
                if status == .failed(.interval) { status = .idle }
            }
        }
    }
    @Published var username = "" { didSet { if oldValue != username { proxyChanged() } } }
    @Published var password = "" { didSet { if oldValue != password { proxyChanged() } } }

    var busy: Bool { action != nil }
    var canCancel: Bool { status == .checking || status == .downloading }

    // 生产环境使用包内短版本号、GitHub 正式版服务和连续时钟。测试可提供独立偏好域、请求及等待函数。
    init(defaults: UserDefaults = .standard,
         currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         request: @escaping (String, UpdateProxy) async throws -> UpdateRelease? = {
             try await UpdateService.check(currentVersion: $0, proxy: $1)
         },
         fetch: @escaping (UpdateRelease, UpdateProxy) async throws -> Data = {
             try await UpdateService.download($0, proxy: $1)
         },
         sleep: @escaping (Int) async throws -> Void = { hours in
             try await Task.sleep(for: .seconds(hours * 3600), tolerance: .seconds(30))
         }) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.request = request
        self.fetch = fetch
        self.sleep = sleep
        preferences = UpdatePreferences(saved: defaults.dictionary(forKey: UpdatePreferences.key) ?? [:])
        lastCheck = defaults.object(forKey: lastCheckKey) as? Date
    }

    // 仅应用启动时调用。启用定时检查后先等足一个间隔，启动开关独立决定是否立刻联网。
    func start() {
        guard !started else { return }
        started = true
        reschedule()
        if preferences.checkAtLaunch { check(.launch) }
    }

    // 改变间隔后重新计时，睡眠跨过多个周期也只检查一次。
    private func reschedule() {
        timer?.cancel()
        timer = nil
        guard started, preferences.scheduled, let hours = preferences.intervalHours else { return }
        timer = Task { [weak self, sleep] in
            while !Task.isCancelled {
                do { try await sleep(hours) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.check(.scheduled)
            }
        }
    }

    // 清理本次会话的提示和请求，保留已经核实的新版，以便用新设置重试。
    private func proxyChanged() {
        cancel()
        if !busy { status = .idle }
    }

    // 还原仅影响更新选项，保留最近检查时间和已发现的版本，避免重置动作触发联网。
    func restoreDefaults() {
        guard !busy || canCancel else { return }
        cancel()
        preferences = UpdatePreferences()
        username = ""
        password = ""
        defaults.removeObject(forKey: UpdatePreferences.key)
        status = .restored
    }

    // 手动检查不受两项自动开关限制。
    func checkNow() { check(.manual) }

    // 所有检查和下载共用一条请求通道，自动检查不打断手动下载。
    private func check(_ reason: Action) {
        guard !busy else { return }
        guard !preferences.scheduled || preferences.intervalHours != nil else { status = .failed(.interval); return }
        let proxy: UpdateProxy
        do { proxy = try preferences.proxy(username: username, password: password) }
        catch { status = .failed(UpdateProblem(error)); return }
        action = reason
        status = .checking
        operation = Task { [weak self, request, currentVersion] in
            do {
                let next = try await request(currentVersion, proxy)
                guard !Task.isCancelled, let self else { return }
                self.lastCheck = Date()
                self.defaults.set(self.lastCheck, forKey: self.lastCheckKey)
                self.release = next
                self.finish(next == nil ? .current : .idle)
            } catch {
                guard !Task.isCancelled else { return }
                self?.finish(.failed(UpdateProblem(error)))
            }
        }
    }

    // 只有主动操作才下载。服务已校验大小和摘要，用户确认目标后才允许写文件。
    func download(selectURL: @escaping @MainActor (String) async -> URL?) {
        guard !busy, let release else { return }
        let proxy: UpdateProxy
        do { proxy = try preferences.proxy(username: username, password: password) }
        catch { status = .failed(UpdateProblem(error)); return }
        action = .download
        status = .downloading
        operation = Task { [weak self, fetch] in
            do {
                let data = try await fetch(release, proxy)
                guard !Task.isCancelled, let self else { return }
                self.status = .choosing
                let url = await selectURL(release.fileName)
                guard !Task.isCancelled else { return }
                guard let url else { self.finish(.idle); return }
                self.status = .saving
                try await Self.writeZip(data, to: url)
                self.finish(.saved)
            } catch {
                guard !Task.isCancelled else { return }
                self?.finish(.failed(UpdateProblem(error)))
            }
        }
    }

    // 只写入用户明确选定的本地 ZIP。写入在主线程外完成，失败时不留下半包。
    private nonisolated static func writeZip(_ data: Data, to url: URL) async throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "zip" else { throw UpdateProblem.save }
        do { try data.write(to: url, options: .atomic) } catch { throw UpdateProblem.save }
    }

    // 先取消旧任务再释放通道。迟到的旧响应不能改写新请求的状态。
    func cancel() {
        guard canCancel else { return }
        operation?.cancel()
        finish(.idle)
    }

    // 仅当前操作完成时回收其任务引用；保存面板和原子写入期间不接受新请求。
    private func finish(_ result: Status) {
        operation = nil
        action = nil
        status = result
    }

    deinit {
        timer?.cancel()
        operation?.cancel()
    }
}
