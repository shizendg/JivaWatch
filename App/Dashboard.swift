// 颜色选择使用不透明的 sRGB，与菜单栏绘制保持一致。
import AppKit
// 两种显示入口使用原生控件，共享系统键盘导航、VoiceOver 语义和同一份读数。
import SwiftUI

// 菜单栏与详情均用同一套单位，避免瞬时速率跨越单位边界时两处读数互相矛盾。
enum MonitorFormat {
    static func speed(_ bytesPerSecond: Double?) -> String {
        let parts = rateComponents(bytesPerSecond)
        return parts.unit.isEmpty ? parts.number : "\(parts.number) \(parts.unit)"
    }

    // 网络采用十进制单位，零流量保留 B/s；未形成有效差分的间隔显示空值。
    static func rateComponents(_ value: Double?) -> (number: String, unit: String) {
        guard let value, value.isFinite, value >= 0 else { return ("—", "") }
        var scaled = value
        let units = ["unit.bps", "unit.kbps", "unit.mbps", "unit.gbps", "unit.tbps"].map(L10n.string)
        var index = 0
        while scaled >= 1000 && index < units.count - 1 {
            scaled /= 1000
            index += 1
        }
        let places = index == 0 || scaled >= 100 ? 0 : (scaled >= 10 ? 1 : 2)
        // 小数点与界面语言一致，例如德语、法语显示 4,2 MB/s。
        return (scaled.formatted(.number.precision(.fractionLength(0...places)).locale(L10n.locale)), units[index])
    }

    // 内存沿用物理页的二进制口径，启动盘与访达一致使用十进制容量。
    fileprivate static func capacityDetail(used: UInt64?, total: UInt64?, memory: Bool) -> String {
        guard let used, let total, total > 0, used <= total else { return L10n.string("metric.unavailable") }
        let divisor = memory ? 1_073_741_824.0 : 1_000_000_000.0
        let unit = L10n.string(memory ? "unit.gib" : "unit.gb")
        let usedText = (Double(used) / divisor).formatted(.number.precision(.fractionLength(1)).locale(L10n.locale))
        let totalText = (Double(total) / divisor).formatted(.number.precision(.fractionLength(0...1)).locale(L10n.locale))
        return L10n.format("capacity.used", usedText, "\(totalText) \(unit)")
    }

    // 剩余量由卡片上已取整的总量和已用量相减，三个数字始终对得上。
    fileprivate static func capacityFree(used: UInt64?, total: UInt64?, memory: Bool) -> String? {
        guard let used, let total, total > 0, used <= total else { return nil }
        let divisor = memory ? 1_073_741_824.0 : 1_000_000_000.0
        let unit = L10n.string(memory ? "unit.gib" : "unit.gb")
        let tenths = (Double(total) / divisor * 10).rounded() - (Double(used) / divisor * 10).rounded()
        return "\((tenths / 10).formatted(.number.precision(.fractionLength(1)).locale(L10n.locale))) \(unit)"
    }
}

// 系统语义色随宿主的有效外观和对比度偏好解析；半透明的分组底色透出所在面板的原生材质。
enum MonitorPalette {
    static let background = Color(nsColor: .controlBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor).opacity(0.60)
    static let network = card
    static let rule = Color(nsColor: .separatorColor)
    static let secondary = Color(nsColor: .secondaryLabelColor)
    static let warning = Color(nsColor: .systemOrange)
    // 连接点表示网卡状态，独立取色，避免误读为上传或下载活动。
    static let connected = adaptive(light: 0x006D60, dark: 0x6BDCCC)
    // 上传橙、下载绿各有明暗两套色值；趋势图同时用实线与虚线区分方向。
    static let upload = adaptive(light: 0xA54800, dark: 0xFFAA52)
    static let download = adaptive(light: 0x137333, dark: 0x65D97D)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

// 分类是设置窗口内部的状态，稳定标识让侧栏在编辑偏好时保持当前选择。
private enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, menu, alerts, updates, about
    var id: Self { self }

    var title: String {
        switch self {
        case .general: return L10n.string("category.general")
        case .menu: return L10n.string("category.menu")
        case .alerts: return L10n.string("category.alerts")
        case .updates: return L10n.string("category.updates")
        case .about: return L10n.string("category.about")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .menu: return "menubar.rectangle"
        case .alerts: return "waveform.path.ecg"
        case .updates: return "arrow.triangle.2.circlepath"
        case .about: return "info.circle"
        }
    }
}

// 测量中扣除可变的绘图区，只在字体、行数或面板宽度改变实际正文高度时更新。
private struct HomeFixedHeight: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let measured = nextValue() { value = measured }
    }
}

// 浮层成为键窗口时系统可能把焦点交给这个按钮；用 AppKit 单独控制它的焦点环，
// 这样从 macOS 13 起都能显示无边框齿轮，并保留原生键盘和辅助功能操作。
@MainActor
private struct PopoverSettingsButton: NSViewRepresentable {
    @ObservedObject var updates: UpdateController
    let openSettings: () -> Void

    func makeNSView(context: Context) -> Control {
        let button = Control(title: "", target: nil, action: nil)
        button.isBordered = false
        button.focusRingType = .none
        button.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityIdentifier("open-settings")
        button.target = button
        button.action = #selector(Control.activateSettings)
        return button
    }

    func updateNSView(_ button: Control, context: Context) {
        button.openSettings = openSettings
        // 语言切换后由宿主视图重算，提示与读屏标签随之换成新语言。
        button.showUpdate(updates.release != nil)
    }

    final class Control: UpdateSettingsButton {
        var openSettings: (() -> Void)?

        @objc func activateSettings() { openSettings?() }

        // Tab 导航用齿轮本身的强调色提示当前位置，无需在点击区域外围再描一圈。
        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            // 鼠标打开浮层也会触发系统顺序选焦点，只有实际键盘事件才强调图标。
            if accepted, NSApp.currentEvent?.type == .keyDown, let window,
               window.keyViewSelectionDirection != .directSelection {
                contentTintColor = .controlAccentColor
            }
            return accepted
        }

        override func resignFirstResponder() -> Bool {
            let accepted = super.resignFirstResponder()
            if accepted { contentTintColor = .secondaryLabelColor }
            return accepted
        }
    }
}

@MainActor
struct DashboardView: View {
    @ObservedObject var metrics: MetricsStore
    @ObservedObject var settings: MonitorSettings
    @ObservedObject private var language = AppLanguageStore.shared
    let updates: UpdateController
    let isPopover: Bool
    // 齿轮交给窗口控制器处理，让浮层释放后仍能打开同一个设置窗口。
    let openSettings: () -> Void
    // 各面板独立测量，窄浮层里的换行不能改变主窗口的图高。
    @State private var fixedHomeHeight: CGFloat?

    init(metrics: MetricsStore, settings: MonitorSettings, updates: UpdateController, isPopover: Bool, openSettings: @escaping () -> Void) {
        self.metrics = metrics
        self.settings = settings
        self.updates = updates
        self.isPopover = isPopover
        self.openSettings = openSettings
    }

    var body: some View {
        VStack(spacing: 0) {
            home
            if isPopover {
                // 浮层底栏放在滚动区域外，屏幕较矮时仍能看到采样状态并打开设置。
                samplingFooter
                    .padding(.horizontal, 15)
                    .padding(.top, 5)
                    .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.string("home"))
        .accessibilityIdentifier("dashboard-home")
        .environment(\.locale, language.language.locale)
    }

    private var samplingFooter: some View {
        HStack(spacing: 6) {
            if isPopover {
                PopoverSettingsButton(updates: updates, openSettings: openSettings)
                    .frame(width: 30, height: 28)
            }
            Text(L10n.string("sampling.source")).accessibilityIdentifier("sampling-source")
            Spacer(minLength: 4)
            Text(L10n.string(metrics.snapshot.history.isEmpty ? "sampling.waiting" :
                    (metrics.snapshot.networkState == .sampling ? "sampling.baseline" : "sampling.every_second")))
                .accessibilityIdentifier("sampling-status")
        }
        .font(.caption)
        .foregroundStyle(MonitorPalette.secondary)
    }

    // 只有主窗口的页脚随正文滚动，浮层的可用图高已扣除独立底栏的占位。
    private var home: some View {
        GeometryReader { viewport in
            // 标题、三排双列卡片、风扇和页脚取其自然高度，其余空间交给趋势图；到达最小图高后才需滚动。
            let inset: CGFloat = isPopover ? 15 : 18
            let chartHeight = fixedHomeHeight.map { max(48, viewport.size.height - $0) } ?? 72
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    network(chartHeight: chartHeight)
                    metricCards
                    if !isPopover { samplingFooter }
                }
                .padding(.horizontal, inset)
                .padding(.top, isPopover ? 12 : 4)
                .padding(.bottom, isPopover ? 0 : 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    GeometryReader { body in
                        // 只保留正文中固定部分的高度，避免已分给图表的空间在下轮测量时再计入。
                        Color.clear.preference(key: HomeFixedHeight.self, value: body.size.height - chartHeight)
                    }
                }
            }
        }
        .onPreferenceChange(HomeFixedHeight.self) { measured in
            // 实时拖动时忽略半点以内的舍入差，避免同一布局因像素对齐而重复刷新。
            guard let measured, measured.isFinite, measured > 0,
                  abs(measured - (fixedHomeHeight ?? 0)) > 0.5 else { return }
            fixedHomeHeight = measured
        }
    }
}

// 行高可随系统字体和语言变化。拖动按实际位置命中，避免换行后错移相邻项。
private struct MenuRowBounds: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, current in current }
    }
}

// 设置窗口只观察偏好，每秒变化的监控读数不会重建正在编辑的表单。
@MainActor
struct SettingsView: View {
    @ObservedObject var updates: UpdateController
    @ObservedObject var settings: MonitorSettings
    @ObservedObject private var language = AppLanguageStore.shared
    // 关闭窗口后结束本轮导航和未完成的输入；下次新建窗口时从常规分类开始。
    @State private var category = SettingsCategory.general
    @State private var editingColor: MenuMetric?
    @State private var menuRowBounds: [Int: CGRect] = [:]
    @GestureState private var menuDrag: (from: Int, to: Int?)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var sidebarFocused: Bool

    init(settings: MonitorSettings, updates: UpdateController) {
        self.updates = updates
        self.settings = settings
    }

    var body: some View {
        HStack(spacing: 0) {
            // 原生列表处理方向键和读屏选择，点空白时保留当前分类。
            List(selection: Binding<SettingsCategory?>(get: { category }, set: {
                if let selected = $0 { category = selected }
            })) {
                ForEach(SettingsCategory.allCases) { item in
                    let available = item == .updates && updates.release != nil
                    HStack(spacing: 5) {
                        Label(item.title, systemImage: item.symbol).lineLimit(1)
                        if available {
                            Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                                .accessibilityHidden(true)
                        }
                    }
                    .tag(item)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(item.title)
                    .accessibilityValue(available ? L10n.string("updates.badge") : "")
                    .accessibilityIdentifier("category-" + item.rawValue)
                }
            }
            .listStyle(.sidebar)
            // List 会缓存已绘制的行，换语言时按新语言重建侧栏；所选分类存在外层，不受影响。
            .id(language.language)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 31)
            // 侧栏宽度随语言变化但在同一语言内固定，右侧提醒表按一致的列宽布局。
            .frame(width: sidebarWidth)
            .background(MonitorPalette.card)
            .accessibilityLabel(L10n.string("settings.categories"))
            .focused($sidebarFocused)
            // 开启全键盘控制时，AppKit 会先把初始焦点交给常规页的语言弹出按钮；推迟一轮再聚焦侧栏，
            // 新开的设置窗口仍从分类开始，方向键不会误开语言菜单。
            .onAppear { DispatchQueue.main.async { sidebarFocused = true } }
            Divider()
            // 每个分类从顶部开始；输入框或调色器展开时只滚动右栏，左边仍可切换分类。
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Text(category.title).font(.system(size: 17, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    switch category {
                    case .general: generalSettings
                    case .menu: menuSettings
                    case .alerts: alertSettings
                    case .updates: UpdateSettings(updates: updates)
                    case .about: AboutSettings()
                    }
                }
                .padding(17)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(category)
        }
        .foregroundStyle(.primary)
        .environment(\.locale, language.language.locale)
        .onChange(of: category) { _ in editingColor = nil }
    }

    // 选中行会加粗，按当前语言最宽的粗体标题和原生侧栏图标、内边距预留空间。
    private var sidebarWidth: CGFloat {
        let font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
        let widest = SettingsCategory.allCases
            .map { ($0.title as NSString).size(withAttributes: [.font: font]).width + ($0 == .updates ? 12 : 0) }
            .max() ?? 0
        return max(132, ceil(widest) + 76)
    }

    // 系统登录授权可在其他应用中更改，直接显示服务状态并在开关旁提供授权入口。
    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            preferenceToggle(L10n.string("general.launch_at_login"), isOn: Binding(get: { settings.loginEnabled }, set: { settings.setLogin($0) }))
                .disabled(settings.loginBusy)
            if settings.loginNeedsApproval || settings.loginMessage != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Text(settings.loginMessage ?? L10n.string("general.login_needs_approval"))
                        .font(.caption)
                        .foregroundStyle(MonitorPalette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    if settings.loginNeedsApproval {
                        Button(L10n.string("general.open_login_items")) { settings.openLoginSettings() }
                            .controlSize(.small)
                    }
                }
            }
            languagePicker
            AppearanceCards(settings: settings)
            if #available(macOS 26.0, *) {
                Text(L10n.string("general.glass"))
                    .font(.caption).foregroundStyle(MonitorPalette.secondary)
            }
        }
    }

    // 与 Nova 一致只列九种语言，没选过时按系统首选语言决定，不另设「跟随系统」项。
    private var languagePicker: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L10n.string("general.language")).fontWeight(.semibold)
                Spacer()
                Picker(L10n.string("general.language"), selection: Binding(
                    get: { language.language }, set: { language.select($0) }
                )) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(verbatim: option.localizedName).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityIdentifier("language-picker")
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .modifier(CardSurface(fill: MonitorPalette.card))
            Text(L10n.string("general.language_footer"))
                .font(.caption).foregroundStyle(MonitorPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // 系统开关同时提供标签与键盘入口，登录项和菜单栏开关共用同一种布局。
    private func preferenceToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .accessibilityLabel(title)
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .modifier(CardSurface(fill: MonitorPalette.card))
    }

    // 总开关与指标选择分别保存，隐藏整个状态项时也可以在窗口预先配置下一次展示。
    private var menuSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            preferenceToggle(L10n.string("menu.show_in_menu_bar"), isOn: $settings.menuVisible)
            HStack(spacing: 8) {
                Text(L10n.string("menu.choose"))
                    .font(.callout).foregroundStyle(MonitorPalette.secondary)
                Spacer(minLength: 0)
                Button(L10n.string("menu.reset_order")) { settings.restoreMenuOrder() }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(settings.menuOrder == MenuMetric.allCases)
                    .accessibilityIdentifier("menu-order-reset")
            }
            VStack(spacing: 0) {
                ForEach(Array(settings.menuOrder.enumerated()), id: \.element) { index, metric in
                    if index > 0 { Divider().overlay(MonitorPalette.rule) }
                    menuMetricRow(metric, at: index)
                }
            }
            .coordinateSpace(name: "menu-order")
            .onPreferenceChange(MenuRowBounds.self) { menuRowBounds = $0 }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: settings.menuOrder)
            .modifier(CardSurface(fill: MonitorPalette.card))
            Text(L10n.string("menu.hint"))
                .font(.caption)
                .foregroundStyle(MonitorPalette.secondary)
        }
    }

    // 拖动手柄和名称都可排序，独立开关与箭头保留键盘和辅助功能入口。
    private func menuMetricRow(_ metric: MenuMetric, at index: Int) -> some View {
        let info = metric.dashboardInfo
        return HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonitorPalette.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.name).fontWeight(.semibold)
                    Text(info.detail).font(.caption).foregroundStyle(MonitorPalette.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(menuOrderGesture(metric, from: index))
            .accessibilityHidden(true)
            HStack(spacing: 4) {
                moveButton(metric, at: index, up: true)
                moveButton(metric, at: index, up: false)
            }
            Toggle(info.name, isOn: Binding(get: { settings.enabled(metric) }, set: { settings.setEnabled(metric, $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(info.name)
                .accessibilityHint(info.detail)
                .accessibilityIdentifier("menu-metric-" + metric.rawValue)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .background {
            GeometryReader { row in
                Color.clear.preference(key: MenuRowBounds.self, value: [index: row.frame(in: .named("menu-order"))])
            }
        }
        .background(menuDrag?.from == index ? Color.accentColor.opacity(0.1) : Color.clear)
        .overlay {
            if let menuDrag, menuDrag.to == index, menuDrag.from != index {
                Capsule().fill(Color.accentColor).frame(height: 2)
                    .padding(.horizontal, 8)
                    .frame(maxHeight: .infinity, alignment: menuDrag.from < index ? .bottom : .top)
                    .allowsHitTesting(false)
            }
        }
    }

    // 只跟踪本视图内的指针。松开前仅显示落点，移出列表、移出窗口或取消手势不会修改偏好。
    private func menuOrderGesture(_ metric: MenuMetric, from index: Int) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("menu-order"))
            .updating($menuDrag) { drag, state, _ in
                state = (index, menuRowBounds.first { $0.value.contains(drag.location) }?.key)
            }
            .onEnded { drag in
                guard let window = NSApp.keyWindow, window.contentLayoutRect.contains(window.mouseLocationOutsideOfEventStream),
                      let target = menuRowBounds.first(where: { $0.value.contains(drag.location) })?.key else { return }
                settings.moveMenuMetric(metric, to: target)
            }
    }

    // 首尾越界的操作同时禁用鼠标、键盘和读屏，提示包含将被移动的指标名。
    private func moveButton(_ metric: MenuMetric, at index: Int, up: Bool) -> some View {
        let destination = index + (up ? -1 : 1)
        let label = L10n.format(up ? "menu.move_up" : "menu.move_down", metric.dashboardInfo.name)
        return Button {
            settings.moveMenuMetric(metric, to: destination)
        } label: {
            Image(systemName: up ? "chevron.up" : "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 12, height: 14)
        }
        .buttonStyle(.bordered)
        .disabled(!settings.menuOrder.indices.contains(destination))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier((up ? "menu-up-" : "menu-down-") + metric.rawValue)
    }

    // 每行绑定自己的提醒开关，菜单栏是否显示该指标由另一个分类独立控制。
    private var alertSettings: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L10n.string("alerts.intro"))
                .font(.caption).foregroundStyle(MonitorPalette.secondary)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(L10n.string("alerts.col_metric")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L10n.string("alerts.col_threshold")).frame(width: AlertColumns.threshold, alignment: .leading)
                    Text(L10n.string("alerts.col_color")).frame(width: AlertColumns.color)
                    Text(L10n.string("alerts.col_enabled")).frame(width: AlertColumns.toggle)
                }
                .font(.caption).foregroundStyle(MonitorPalette.secondary)
                .accessibilityHidden(true)
                .padding(.horizontal, 12).padding(.vertical, 6)
                ForEach(MenuMetric.alertMetrics) { metric in
                    Divider().overlay(MonitorPalette.rule)
                    AlertRuleRow(settings: settings, metric: metric,
                                 name: metric.dashboardInfo.name,
                                 editingColor: $editingColor)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
            }
            .modifier(CardSurface(fill: MonitorPalette.card))
        }
    }
}

// 设置列表和主页卡片沿用相同的指标名称，避免同一项在两种视图里出现不同的含义。
extension MenuMetric {
    var dashboardInfo: (name: String, detail: String) {
        let detailKey: String
        switch self {
        case .cpu, .gpu: detailKey = "metric.cpu_detail"
        case .cpuTemperature, .gpuTemperature: detailKey = "metric.temperature_detail"
        case .memory, .disk, .fan, .network: detailKey = "metric." + rawValue + "_detail"
        }
        return (L10n.string("metric." + rawValue), L10n.string(detailKey))
    }
}

extension DashboardView {
    private func network(chartHeight: CGFloat) -> some View {
        let sample = metrics.snapshot
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(L10n.string("network.title")).font(.system(size: 13, weight: .semibold))
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(sample.upload != nil ? MonitorPalette.connected : MonitorPalette.secondary)
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                    Text(sample.networkState.title).font(.caption)
                }
                .foregroundStyle(MonitorPalette.secondary)
            }
            HStack(spacing: isPopover ? 25 : 44) {
                reading(L10n.string("network.upload"), symbol: "arrow.up", rate: sample.upload, color: MonitorPalette.upload)
                reading(L10n.string("network.download"), symbol: "arrow.down", rate: sample.download, color: MonitorPalette.download)
            }
            TrafficChart(history: sample.history, height: chartHeight)
        }
        .padding(12)
        .modifier(CardSurface(fill: MonitorPalette.network))
    }

    private func reading(_ title: String, symbol: String, rate: Double?, color: Color) -> some View {
        let parts = MonitorFormat.rateComponents(rate)
        return VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.caption)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(parts.number)
                    .font(.system(size: isPopover ? 21 : 24, weight: .semibold, design: .monospaced))
                Text(parts.unit).font(.caption)
            }
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(MonitorFormat.speed(rate))
    }

    private var metricCards: some View {
        let sample = metrics.snapshot
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8, alignment: .topLeading), count: 2)
        return VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 8) {
                metricCard(.cpu, icon: "cpu", gauge: sample.reading(for: .cpu))
                metricCard(.gpu, icon: "display", gauge: sample.reading(for: .gpu))
                metricCard(.memory, icon: "memorychip", detail: MonitorFormat.capacityDetail(
                    used: sample.memoryUsed, total: sample.memoryTotal, memory: true),
                    free: MonitorFormat.capacityFree(used: sample.memoryUsed, total: sample.memoryTotal, memory: true))
                metricCard(.disk, icon: "internaldrive", detail: MonitorFormat.capacityDetail(
                    used: sample.diskUsed, total: sample.diskTotal, memory: false),
                    free: MonitorFormat.capacityFree(used: sample.diskUsed, total: sample.diskTotal, memory: false))
                metricCard(.cpuTemperature, icon: "thermometer.medium")
                metricCard(.gpuTemperature, icon: "thermometer.medium")
            }
            fanCard
        }
    }

    // 告警补充文字提示，避免仅依靠颜色传达阈值状态。
    private func metricHeading(_ metric: MenuMetric, icon: String, warning: Bool) -> some View {
        HStack(spacing: 5) {
            Text(metric.dashboardInfo.name).font(.system(size: 12, weight: .semibold))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if warning {
                Text(L10n.string(metric.unit == "%" ? "card.high_load" : "card.threshold_reached"))
                    .font(.caption2).foregroundStyle(MonitorPalette.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(MonitorPalette.secondary)
                .frame(width: 21, height: 18)
                .background(MonitorPalette.rule, in: RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
        }
    }

    // 同一指标的名称、数值与单位合并为一个朗读元素，装饰图标不会打断读数。
    private func metricCard(_ metric: MenuMetric, icon: String, detail: String? = nil, free: String? = nil, gauge: Double? = nil) -> some View {
        let sample = metrics.snapshot
        let warning = settings.isHigh(metric, snapshot: sample)
        let highlight = Color(nsColor: settings.color(for: metric))
        let subtitle = sample.reading(for: metric) == nil ? L10n.string("metric.unavailable") : (detail ?? metric.dashboardInfo.detail)
        return VStack(alignment: .leading, spacing: 3) {
            metricHeading(metric, icon: icon, warning: warning)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sample.readout(for: metric))
                    .font(.system(size: 21, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(warning ? highlight : Color.primary)
                    .fixedSize()
                // 剩余容量与百分比同一行靠右，卡片高度不变。
                if let free {
                    Spacer(minLength: 0)
                    (Text(L10n.string("capacity.free") + " ").foregroundColor(MonitorPalette.secondary)
                        + Text(free).fontWeight(.semibold).foregroundColor(.primary))
                        .font(.system(size: 11)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            HStack(spacing: 5) {
                if let gauge {
                    ProgressView(value: gauge, total: 100)
                        .progressViewStyle(.linear)
                        .tint(warning ? highlight : Color.accentColor)
                        .controlSize(.small)
                        .frame(width: 38, height: 8)
                        .accessibilityHidden(true)
                }
                Text(subtitle).font(.caption).foregroundStyle(MonitorPalette.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .modifier(CardSurface(fill: MonitorPalette.card))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dashboard-card-" + metric.rawValue)
    }

    // 整张卡占满一行，每个物理位置保留自己的读数。缺测时不借用相邻风扇的颜色和转速。
    private var fanCard: some View {
        let sample = metrics.snapshot
        let warning = settings.isHigh(.fan, snapshot: sample)
        let highlight = Color(nsColor: settings.color(for: .fan))
        return VStack(alignment: .leading, spacing: 4) {
            metricHeading(.fan, icon: "fanblades", warning: warning)
            if let fans = sample.fanRPMs, !fans.isEmpty {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: min(fans.count, 2))
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(fans.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.format("fan.name", index + 1))
                                .font(.caption).foregroundStyle(MonitorPalette.secondary)
                            if let rpm = sample.fanSpeed(at: index) {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(verbatim: String(rpm))
                                        .font(.system(size: 21, weight: .semibold)).monospacedDigit()
                                    Text(verbatim: "RPM").font(.caption)
                                }
                                .foregroundStyle(settings.isHigh(.fan, displayedValue: rpm) ? highlight : Color.primary)
                            } else {
                                Text(verbatim: "—").font(.system(size: 21, weight: .semibold))
                                    .foregroundStyle(MonitorPalette.secondary)
                                    .accessibilityLabel(L10n.string("metric.unavailable"))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("fan-" + String(index + 1))
                    }
                }
            } else {
                Text(L10n.string(sample.fanRPMs == nil ? "metric.unavailable" : "fan.none"))
                    .font(.caption).foregroundStyle(MonitorPalette.secondary)
                Text(verbatim: "—").font(.system(size: 21, weight: .semibold)).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .modifier(CardSurface(fill: MonitorPalette.card))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard-card-fan")
    }
}

// 表头与各行使用相同列宽，为五位转速和完整单位留出空间。
private enum AlertColumns {
    static let threshold: CGFloat = 96
    static let color: CGFloat = 50
    static let toggle: CGFloat = 32
}

// 阈值与颜色都引用该行自己的指标，编辑时只有该指标的提醒规则会更新。
@MainActor
private struct AlertRuleRow: View {
    @ObservedObject var settings: MonitorSettings
    @ObservedObject private var language = AppLanguageStore.shared
    let metric: MenuMetric
    let name: String
    @Binding var editingColor: MenuMetric?
    // 编辑草稿只留在当前输入框，半截数字和颜色不会中断其他界面正在使用的提醒。
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        let enabled = settings.isAlertEnabled(metric)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(name).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    TextField(L10n.format("alerts.threshold_placeholder", name), text: Binding(get: {
                        draft ?? String(settings.threshold(for: metric))
                    }, set: { text in
                        draft = text
                        if let value = metric.parseThreshold(text) { settings.setThreshold(value, for: metric) }
                    }))
                    .focused($focused)
                    .onSubmit { draft = nil }
                    .accessibilityLabel(L10n.format("alerts.threshold_a11y", name, metric.unit))
                    .accessibilityIdentifier("threshold-\(metric.rawValue)")
                    .disabled(!enabled)
                    Text(verbatim: metric.unit).foregroundStyle(MonitorPalette.secondary)
                        .frame(width: 30, alignment: .leading).accessibilityHidden(true)
                }
                .frame(width: AlertColumns.threshold)
                Button {
                    editingColor = editingColor == metric ? nil : metric
                } label: {
                    RoundedRectangle(cornerRadius: 3)
                        // 色块使用显式 sRGB，系统不会自动将它变淡；降低不透明度以显示此行尚不可编辑。
                        .fill(Color(nsColor: settings.color(for: metric)).opacity(enabled ? 1 : 0.55))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.45), lineWidth: 1))
                        .frame(width: 34, height: 16)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(L10n.format("alerts.color_a11y", name))
                .accessibilityValue(String(format: "#%06X", settings.rgb(for: metric)))
                .accessibilityIdentifier("alert-color-\(metric.rawValue)")
                .frame(width: AlertColumns.color)
                .disabled(!enabled)
                Toggle(L10n.format("alerts.enable", name), isOn: Binding(
                    get: { settings.isAlertEnabled(metric) },
                    set: { settings.setAlertEnabled($0, for: metric) }
                ))
                .labelsHidden().toggleStyle(.switch)
                .accessibilityLabel(L10n.format("alerts.enable", name))
                .accessibilityIdentifier("alert-enabled-\(metric.rawValue)")
                .frame(width: AlertColumns.toggle)
            }
            .controlSize(.small)
            if enabled, let draft, metric.parseThreshold(draft) == nil, let range = metric.thresholdRange {
                Text(L10n.format("alerts.invalid_threshold", String(range.upperBound)))
                    .font(.caption).foregroundStyle(MonitorPalette.warning)
            }
            if enabled && editingColor == metric {
                // 调色控件在该行下方展开，让用户挑选颜色时仍能看见对应的指标与阈值。
                AlertColorEditor(settings: settings, metric: metric, name: name)
            }
        }
        .onChange(of: focused) { if !$0 { draft = nil } }
        .onChange(of: enabled) { isOn in
            // 另一面板关闭提醒时也应丢弃未提交的草稿；下次开启直接使用最后有效的值。
            if !isOn {
                draft = nil
                focused = false
                if editingColor == metric { editingColor = nil }
            }
        }
        .onChange(of: settings.threshold(for: metric)) { value in
            // 已有设置变化时显示最新数字；自己正在键入同一个数值时保留光标位置。
            if let draft, metric.parseThreshold(draft) != value { self.draft = nil }
        }
    }
}

// 用十六进制可准确复用指定颜色，三个 sRGB 滑杆则支持直接挑选并预览。
@MainActor
private struct AlertColorEditor: View {
    @ObservedObject var settings: MonitorSettings
    @ObservedObject private var language = AppLanguageStore.shared
    let metric: MenuMetric
    let name: String
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L10n.string("color.hex")).foregroundStyle(MonitorPalette.secondary)
                TextField("#RRGGBB", text: Binding(get: {
                    draft ?? String(format: "#%06X", settings.rgb(for: metric))
                }, set: { text in
                    draft = text
                    if let color = parseRGB(text) { settings.setRGB(color, for: metric) }
                }))
                .font(.system(.caption, design: .monospaced))
                .frame(width: 85)
                .focused($focused)
                .onSubmit { draft = nil }
                .accessibilityLabel(L10n.format("color.hex_a11y", name))
                .accessibilityIdentifier("alert-hex-\(metric.rawValue)")
            }
            if let draft, parseRGB(draft) == nil {
                Text(L10n.string("color.invalid_hex"))
                    .foregroundStyle(MonitorPalette.warning)
            }
            channel(L10n.string("color.red"), shift: 16, tint: .red)
            channel(L10n.string("color.green"), shift: 8, tint: .green)
            channel(L10n.string("color.blue"), shift: 0, tint: .blue)
        }
        .font(.caption)
        .controlSize(.small)
        .padding(8)
        .background(MonitorPalette.background, in: RoundedRectangle(cornerRadius: 5))
        .onChange(of: focused) { if !$0 { draft = nil } }
        .onChange(of: settings.rgb(for: metric)) { value in
            // 通过滑杆写入颜色后应替换已过期的十六进制草稿。
            if let draft, parseRGB(draft) != value { self.draft = nil }
        }
    }

    // 限制为六个十六进制数字，避免八位色值意外覆盖不透明度或截断通道。
    private func parseRGB(_ text: String) -> Int? {
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return Int(digits, radix: 16)
    }

    // 每次拖动只替换对应的八位分量；另外两个分量从最新偏好读取，以保留此前对其他分量的编辑。
    private func channel(_ label: String, shift: Int, tint: Color) -> some View {
        let value = (settings.rgb(for: metric) >> shift) & 0xff
        return HStack(spacing: 8) {
            Text(label)
            Slider(value: Binding(get: {
                Double((settings.rgb(for: metric) >> shift) & 0xff)
            }, set: { component in
                draft = nil
                let otherChannels = settings.rgb(for: metric) & ~(0xff << shift)
                settings.setRGB(otherChannels | (Int(component.rounded()) << shift), for: metric)
            }), in: 0...255, step: 1)
            .tint(tint)
            .accessibilityLabel(L10n.format("color.channel_a11y", name, label))
            .accessibilityValue(String(value))
            Text(String(value)).monospacedDigit().frame(width: 26, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

// 网络区和指标卡的边界使用相同圆角，让紧凑浮层和可调整大小的窗口保持一致。
struct CardSurface: ViewModifier {
    let fill: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return content.background(fill, in: shape).overlay(shape.strokeBorder(MonitorPalette.rule, lineWidth: 1))
    }
}
