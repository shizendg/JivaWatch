// 菜单栏和详情要用同一组 sRGB 分量绘制，避免系统外观改变用户指定的警示色。
import AppKit
// 显示偏好只保存在本应用的沙盒里，两处设置界面共享同一个可观察对象。
import Combine
import Foundation
// 登录项交给系统管理，用户可以在应用退出时从系统设置更改授权。
import ServiceManagement

/// 原始值同时作为偏好标识，调整中文显示文字不会丢失用户已选的项目。
enum MenuMetric: String, CaseIterable, Identifiable {
    // menuMetrics 保存原始名称，不随顺序变化。网速和其他指标共用同一个菜单栏入口。
    case cpu, gpu, memory, disk, cpuTemperature, gpuTemperature, fan, network
    var id: String { rawValue }

    static let alertMetrics = allCases.filter { $0 != .network }

    var thresholdRange: ClosedRange<Int>? {
        switch self {
        case .cpu, .gpu, .memory, .disk: return 1...100
        case .cpuTemperature, .gpuTemperature: return 1...130
        case .fan: return 1...20000
        case .network: return nil
        }
    }

    // 单位同时用于告警输入框和读屏，菜单栏紧凑读数可另行省略。
    var unit: String {
        switch self {
        case .cpu, .gpu, .memory, .disk: return "%"
        case .cpuTemperature, .gpuTemperature: return "°C"
        case .fan: return "RPM"
        case .network: return ""
        }
    }

    // 允许用户键入未完成的草稿，但只有范围内的整数会进入偏好。
    func parseThreshold(_ text: String) -> Int? {
        guard text.allSatisfy(\.isNumber), let value = Int(text),
              thresholdRange?.contains(value) == true else { return nil }
        return value
    }

    // 顺序与显隐分别保存。只保留已知项的首次出现，未保存的项按默认顺序追加。
    static func orderedMetrics(from saved: [Any]?) -> [Self] {
        var seen = Set<Self>()
        var order: [Self] = []
        for case let key as String in saved ?? [] {
            guard let metric = Self(rawValue: key), seen.insert(metric).inserted else { continue }
            order.append(metric)
        }
        return order + allCases.filter { !seen.contains($0) }
    }

    // 旧用户的选择只展开旧热状态这一项，保留明确的空数组和其他自选组合。
    static func selection(from saved: [String]?) -> Set<Self> {
        guard let saved else { return Set(allCases) }
        var selection = Set(saved.compactMap(Self.init(rawValue:)))
        if saved.contains("thermal") { selection.formUnion([.cpuTemperature, .gpuTemperature]) }
        return selection
    }
}

/// 自动模式保留系统的动态外观，显式模式只覆盖应用窗口与详情浮层。
enum MonitorAppearance: String, CaseIterable, Identifiable {
    case light, dark, auto
    var id: Self { self }

    var title: String {
        switch self {
        case .light: return L10n.string("appearance.light")
        case .dark: return L10n.string("appearance.dark")
        case .auto: return L10n.string("appearance.auto")
        }
    }

    // 把宿主设回 nil 后，切换系统外观时 AppKit 会继续更新标题栏、材质与子控件。
    var appKitAppearance: NSAppearance? {
        switch self {
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        case .auto: return nil
        }
    }
}

extension MonitorSnapshot {
    // 先相减再求比例，避免已用和可用混淆，或在四舍五入边界上出现误差。
    var diskUsed: UInt64? {
        guard let diskAvailable, let diskTotal, diskTotal > 0, diskAvailable <= diskTotal else { return nil }
        return diskTotal - diskAvailable
    }

    // 主窗口、详情、菜单和告警都使用同一份有效值。转速按有效的最高读数汇总，0 仍为有效值。
    func reading(for metric: MenuMetric) -> Double? {
        switch metric {
        case .cpu, .gpu:
            guard let value = metric == .cpu ? cpu : gpu, (0...100).contains(value) else { return nil }
            return value
        case .memory: return percent(memoryUsed, of: memoryTotal)
        case .disk: return percent(diskUsed, of: diskTotal)
        case .cpuTemperature, .gpuTemperature:
            guard let value = metric == .cpuTemperature ? cpuTemperature : gpuTemperature,
                  (10...130).contains(value) else { return nil }
            return value
        case .fan: return fanRPMs?.compactMap { $0 }.max()
        case .network: return nil
        }
    }

    // 按实际显示的整数触发告警，避免 89.5 显示成 90 却没有达到阈值。
    func roundedReading(for metric: MenuMetric) -> Int? {
        guard let value = reading(for: metric) else { return nil }
        return Int(exactly: value.rounded())
    }

    // 独立列按本只风扇的显示值着色，不能把另一只达到阈值的转速带过来。
    func fanSpeed(at index: Int) -> Int? {
        guard let fanRPMs, fanRPMs.indices.contains(index), let rpm = fanRPMs[index] else { return nil }
        return Int(exactly: rpm.rounded())
    }

    // 网速有上下行两个方向，单独格式化；其他七项只有菜单栏使用紧凑单位。
    func readout(for metric: MenuMetric, compact: Bool = false) -> String {
        guard let value = roundedReading(for: metric) else { return "—" }
        switch metric {
        case .cpuTemperature, .gpuTemperature: return compact ? "\(value)°" : "\(value) °C"
        case .fan: return compact ? "\(value)" : "\(value) RPM"
        case .cpu, .gpu, .memory, .disk: return "\(value)%"
        case .network: return "—"
        }
    }

    // 缺少容量、总量为零或分子大于总量时保留缺样语义，避免显示虚假的高负载。
    private func percent(_ part: UInt64?, of total: UInt64?) -> Double? {
        guard let part, let total, total > 0, part <= total else { return nil }
        return Double(part) / Double(total) * 100
    }
}

/// 所有窗口和菜单栏都在主线程观察状态，集中写入可避免两处开关互相覆盖。
@MainActor
final class MonitorSettings: ObservableObject {
    private let defaults: UserDefaults
    private let visibilityKey = "menuVisible"
    private let metricsKey = "menuMetrics"
    private let orderKey = "menuMetricOrder"
    private static let appearanceKey = "appearance"
    // 只保存用户选的模式，不保存当前系统的明暗值、强调色或 Liquid Glass 强度。
    @Published var appearance: MonitorAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Self.appearanceKey) }
    }
    private static let defaultAlertRGB = 0xFF453A
    private let thresholdsKey = "loadThresholds"
    private let colorsKey = "loadColorsRGB"
    // 另存逐项开关，关闭提醒仍能保留上次的阈值、颜色和菜单栏显示选择。
    private let alertSwitchesKey = "loadAlertsEnabled"
    @Published private var alertSwitches: [String: Bool]
    // 单独存储各项的覆盖值，修改颜色或恢复一项默认值时均不影响其他指标。
    @Published private var thresholds: [String: Int]
    @Published private var colors: [String: Int]

    // 独立保存总开关，暂时隐藏菜单栏时仍能保留原来的逐项选择。
    @Published var menuVisible: Bool {
        didSet { defaults.set(menuVisible, forKey: visibilityKey) }
    }
    @Published private var selected: Set<MenuMetric>
    // 包含未显示的项目，重新勾选时回到该项自己的位置。
    @Published private(set) var menuOrder: [MenuMetric] {
        didSet { defaults.set(menuOrder.map(\.rawValue), forKey: orderKey) }
    }
    var visibleMenuMetrics: [MenuMetric] { menuOrder.filter(selected.contains) }

    @Published private(set) var loginEnabled = false
    @Published private(set) var loginNeedsApproval = false
    @Published private(set) var loginBusy = false
    // 记录失败操作的方向，应用回到前台时才能判断用户是否已在系统设置中解决了问题。
    @Published private var failedLoginChange: (enabled: Bool, detail: String)?
    // 提示按读取时的界面语言组装，切换语言后已有的失败提示也随之更新。
    var loginMessage: String? {
        failedLoginChange.map {
            L10n.format($0.enabled ? "general.login_enable_failed" : "general.login_disable_failed", $0.detail)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 初装、升级或字段损坏时都回到自动，不影响该账户原有的指标和登录项。
        appearance = defaults.string(forKey: Self.appearanceKey).flatMap(MonitorAppearance.init(rawValue:)) ?? .auto
        // 缺少菜单栏选择才使用全部八项，不在用户打开应用时重写已有的偏好。
        defaults.register(defaults: [visibilityKey: true])
        menuVisible = defaults.bool(forKey: visibilityKey)
        selected = MenuMetric.selection(from: defaults.stringArray(forKey: metricsKey))
        menuOrder = MenuMetric.orderedMetrics(from: defaults.array(forKey: orderKey))
        thresholds = Self.integerPreferences(defaults.dictionary(forKey: thresholdsKey))
        colors = Self.integerPreferences(defaults.dictionary(forKey: colorsKey))
        // 旧版没有这个字段；损坏的显式开关按关闭处理，数字 1 不能被当作用户授权启用。
        alertSwitches = (defaults.dictionary(forKey: alertSwitchesKey) ?? [:]).mapValues { value in
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
            return number.boolValue
        }
        refreshLogin()
    }

    // 逐项读取，遇到旧格式或损坏的属性只回退该字段；布尔值不能被当作整数 0 或 1。
    private static func integerPreferences(_ values: [String: Any]?) -> [String: Int] {
        (values ?? [:]).compactMapValues { value in
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return value as? Int
        }
    }

    // 老版本仅存实际编辑过的覆盖值，因此缺少开关键时，仅延续有有效阈值或颜色的旧规则。
    func isAlertEnabled(_ metric: MenuMetric) -> Bool {
        guard metric != .network else { return false }
        let key = metric.rawValue
        if let enabled = alertSwitches[key] { return enabled }
        // 仅这三项早于独立开关，旧热状态的等级与颜色都不能沿用到温度。
        guard metric == .cpu || metric == .memory || metric == .disk else { return false }
        if let threshold = thresholds[key], metric.thresholdRange?.contains(threshold) == true { return true }
        return colors[key].map { (0...0xFFFFFF).contains($0) } ?? false
    }

    // 明确保存 false，防止重启时已停用的旧规则被保留下来的阈值或颜色重新开启。
    func setAlertEnabled(_ enabled: Bool, for metric: MenuMetric) {
        guard metric != .network, enabled != isAlertEnabled(metric) else { return }
        alertSwitches[metric.rawValue] = enabled
        defaults.set(alertSwitches, forKey: alertSwitchesKey)
    }

    // 按指标解析已保存的阈值，越界值只回退该指标的默认值。
    func threshold(for metric: MenuMetric) -> Int {
        if let value = thresholds[metric.rawValue], metric.thresholdRange?.contains(value) == true { return value }
        return metric == .fan ? 5000 : 90
    }

    // 两处共享此写入口，另一处刚关掉提醒时，失焦提交也不能再覆盖有效阈值。
    func setThreshold(_ value: Int, for metric: MenuMetric) {
        guard isAlertEnabled(metric), metric.thresholdRange?.contains(value) == true, value != threshold(for: metric) else { return }
        thresholds[metric.rawValue] = value
        defaults.set(thresholds, forKey: thresholdsKey)
    }

    // 每项用不透明的 24 位 sRGB 保存；非法旧值回退为默认的红色。
    func rgb(for metric: MenuMetric) -> Int {
        let stored = colors[metric.rawValue]
        return stored.flatMap { (0...0xFFFFFF).contains($0) ? $0 : nil } ?? Self.defaultAlertRGB
    }

    // 菜单与卡片取同一个 sRGB 值；系统外观切换不会改写用户选定的颜色。
    func color(for metric: MenuMetric) -> NSColor {
        let rgb = rgb(for: metric)
        return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                       green: CGFloat(rgb >> 8 & 0xFF) / 255,
                       blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }

    // 色板可能在开关关闭后才结束编辑，拒绝延迟提交以保留最后一次生效的颜色。
    func setRGB(_ value: Int, for metric: MenuMetric) {
        guard isAlertEnabled(metric), (0...0xFFFFFF).contains(value), value != rgb(for: metric) else { return }
        colors[metric.rawValue] = value
        defaults.set(colors, forKey: colorsKey)
    }

    // 读屏、卡片及状态栏共用判断。缺测或关掉开关时不触发提醒。
    func isHigh(_ metric: MenuMetric, snapshot: MonitorSnapshot) -> Bool {
        isHigh(metric, displayedValue: snapshot.roundedReading(for: metric))
    }

    // 一条风扇规则同时用于最高转速和各只风扇，只有参与判断的读数不同。
    func isHigh(_ metric: MenuMetric, displayedValue: Int?) -> Bool {
        guard isAlertEnabled(metric), let displayedValue else { return false }
        return displayedValue >= threshold(for: metric)
    }

    // 目标下标表示移动后的最终位置。一次性发布完整顺序，避免读屏读到删除中的中间状态。
    func moveMenuMetric(_ metric: MenuMetric, to destination: Int) {
        guard menuOrder.indices.contains(destination), let source = menuOrder.firstIndex(of: metric),
              source != destination else { return }
        var order = menuOrder
        order.remove(at: source)
        order.insert(metric, at: destination)
        menuOrder = order
    }

    // 只重排菜单栏，保持显示选择、总开关和各项告警原样。
    func restoreMenuOrder() {
        guard menuOrder != MenuMetric.allCases else { return }
        menuOrder = MenuMetric.allCases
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
        // 首次查询可能还没有服务记录。被动刷新只更新开关，已有操作错误在目标达成后才清除。
        guard let failure = failedLoginChange else { return }
        switch (status, failure.enabled) {
        case (.enabled, true), (.requiresApproval, true), (.notRegistered, false):
            failedLoginChange = nil
        default:
            break
        }
    }

    func setLogin(_ value: Bool) {
        guard !loginBusy else { return }
        loginBusy = true
        failedLoginChange = nil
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
                failedLoginChange = (value, error.localizedDescription)
                refreshLogin()
            }
        }
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
}
