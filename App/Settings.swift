// 显示偏好只保存在本应用的沙盒里，两处设置界面共享同一个可观察对象。
import Combine
import Foundation
// 登录项交给系统管理，用户可以在应用退出时从系统设置更改授权。
import ServiceManagement

/// 原始值同时作为偏好标识，调整中文显示文字不会丢失用户已选的项目。
enum MenuMetric: String, CaseIterable, Identifiable {
    case cpu, memory, network, disk, thermal
    var id: String { rawValue }
}

/// 所有窗口和菜单栏都在主线程观察状态，集中写入可避免两处开关互相覆盖。
@MainActor
final class MonitorSettings: ObservableObject {
    private let defaults: UserDefaults
    private let visibilityKey = "menuVisible"
    private let metricsKey = "menuMetrics"

    // 独立保存总开关，暂时隐藏菜单栏时仍能保留原来的逐项选择。
    @Published var menuVisible: Bool {
        didSet { defaults.set(menuVisible, forKey: visibilityKey) }
    }
    @Published private var selected: Set<MenuMetric>
    @Published private(set) var loginEnabled = false
    @Published private(set) var loginNeedsApproval = false
    @Published private(set) var loginBusy = false
    @Published private(set) var loginMessage: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 注册默认值只填补缺失键；空数组表示用户明确选择只显示图标。
        defaults.register(defaults: [
            visibilityKey: true,
            metricsKey: [MenuMetric.cpu.rawValue, MenuMetric.memory.rawValue, MenuMetric.network.rawValue]
        ])
        menuVisible = defaults.bool(forKey: visibilityKey)
        selected = Set((defaults.stringArray(forKey: metricsKey) ?? []).compactMap(MenuMetric.init(rawValue:)))
        refreshLogin()
    }

    func enabled(_ metric: MenuMetric) -> Bool { selected.contains(metric) }

    func setEnabled(_ metric: MenuMetric, _ value: Bool) {
        if value { selected.insert(metric) } else { selected.remove(metric) }
        defaults.set(MenuMetric.allCases.filter(selected.contains).map(\.rawValue), forKey: metricsKey)
    }

    // 系统授权状态才表示下次登录是否会启动；应用自己的偏好不能代替这项结果。
    func refreshLogin() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled
        loginNeedsApproval = status == .requiresApproval
        if status == .notFound {
            loginMessage = "系统未找到应用。请将诺娃监视器放入「应用程序」后重试。"
        } else {
            loginMessage = nil
        }
    }

    func setLogin(_ value: Bool) {
        guard !loginBusy else { return }
        loginBusy = true
        // 系统设置中拒绝的服务已经注册，再次注册会报重复，应直接前往授权页。
        if value && SMAppService.mainApp.status == .requiresApproval {
            refreshLogin()
            loginBusy = false
            openLoginSettings()
            return
        }
        Task { @MainActor in
            defer { loginBusy = false }
            do {
                if value {
                    try SMAppService.mainApp.register()
                } else {
                    try await SMAppService.mainApp.unregister()
                }
                refreshLogin()
            } catch {
                refreshLogin()
                loginMessage = "登录项设置未成功。\(error.localizedDescription)"
            }
        }
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
}
