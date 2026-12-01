// 颜色选择使用不透明的 sRGB，与菜单栏绘制和原型色值保持一致。
import AppKit
// 两种显示入口使用原生控件，共享系统键盘导航、VoiceOver 语义和同一份读数。
import SwiftUI

// 菜单栏与详情均用同一套单位，避免瞬时速率跨越单位边界时两处读数互相矛盾。
enum MonitorFormat {
    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite, (0...100).contains(value) else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    static func speed(_ bytesPerSecond: Double?) -> String {
        let parts = rateComponents(bytesPerSecond)
        return parts.unit.isEmpty ? parts.number : "\(parts.number) \(parts.unit)"
    }

    // 网络采用十进制单位，零流量保留 B/s；未形成有效差分的间隔显示空值。
    static func rateComponents(_ value: Double?) -> (number: String, unit: String) {
        guard let value, value.isFinite, value >= 0 else { return ("—", "") }
        var scaled = value
        let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        var index = 0
        while scaled >= 1000 && index < units.count - 1 {
            scaled /= 1000
            index += 1
        }
        let places = index == 0 || scaled >= 100 ? 0 : (scaled >= 10 ? 1 : 2)
        return (scaled.formatted(.number.precision(.fractionLength(0...places))), units[index])
    }

    // 内存沿用物理页的二进制口径，启动盘与访达一致使用十进制容量。
    fileprivate static func memoryDetail(used: UInt64?, total: UInt64?) -> String {
        guard let used, let total, total > 0, used <= total else { return "暂未取得内存读数" }
        let gibibyte = 1_073_741_824.0
        let usedText = (Double(used) / gibibyte).formatted(.number.precision(.fractionLength(1)))
        let totalText = (Double(total) / gibibyte).formatted(.number.precision(.fractionLength(0...1)))
        return "\(usedText) / \(totalText) GiB 已用"
    }

    fileprivate static func diskCapacity(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        let number = (Double(bytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(0...1)))
        return "\(number) GB"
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
    // 与 HTML 原型共用上传橙、下载绿的明暗色值；趋势图同时用实线与虚线区分方向。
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
    case general, menu, alerts
    var id: Self { self }

    var title: String {
        switch self {
        case .general: return "常规"
        case .menu: return "菜单栏"
        case .alerts: return "自定义"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .menu: return "menubar.rectangle"
        case .alerts: return "waveform.path.ecg"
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
        button.setAccessibilityLabel("打开设置")
        button.setAccessibilityIdentifier("open-settings")
        button.toolTip = "打开设置"
        button.target = button
        button.action = #selector(Control.activateSettings)
        return button
    }

    func updateNSView(_ button: Control, context: Context) { button.openSettings = openSettings }

    final class Control: NSButton {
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
    let isPopover: Bool
    // 齿轮交给窗口控制器处理，让浮层释放后仍能打开同一个设置窗口。
    let openSettings: () -> Void
    // 各面板独立测量，窄浮层里的换行不能改变主窗口的图高。
    @State private var fixedHomeHeight: CGFloat?

    init(metrics: MetricsStore, settings: MonitorSettings, isPopover: Bool, openSettings: @escaping () -> Void) {
        self.metrics = metrics
        self.settings = settings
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
        .accessibilityLabel("主页")
        .accessibilityIdentifier("dashboard-home")
    }

    private var samplingFooter: some View {
        HStack(spacing: 6) {
            if isPopover {
                PopoverSettingsButton(openSettings: openSettings)
                    .frame(width: 30, height: 28)
            }
            Text("本机采样").accessibilityIdentifier("sampling-source")
            Spacer(minLength: 4)
            Text(metrics.snapshot.history.isEmpty ? "等待首个采样" :
                    (metrics.snapshot.networkState == "采样中" ? "正在建立采样基线" : "每秒更新"))
                .accessibilityIdentifier("sampling-status")
        }
        .font(.caption)
        .foregroundStyle(MonitorPalette.secondary)
    }

    // 只有主窗口的页脚随正文滚动，浮层的可用图高已扣除独立底栏的占位。
    private var home: some View {
        GeometryReader { viewport in
            // 标题、两排卡片和页脚取其自然高度，其余空间交给趋势图；到达最小图高后才需滚动。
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

// 设置窗口只观察偏好，每秒变化的监控读数不会重建正在编辑的表单。
@MainActor
struct SettingsView: View {
    @ObservedObject var settings: MonitorSettings
    // 关闭窗口后结束本轮导航和未完成的输入；下次新建窗口时从常规分类开始。
    @State private var category = SettingsCategory.general
    @State private var editingColor: MenuMetric?
    @FocusState private var sidebarFocused: Bool

    init(settings: MonitorSettings) {
        self.settings = settings
    }

    var body: some View {
        HStack(spacing: 0) {
            // 原生列表处理方向键和读屏选择，点空白时保留当前分类。
            List(selection: Binding<SettingsCategory?>(get: { category }, set: {
                if let selected = $0 { category = selected }
            })) {
                ForEach(SettingsCategory.allCases) { item in
                    Label(item.title, systemImage: item.symbol)
                        .lineLimit(1)
                        .tag(item)
                        .accessibilityIdentifier("category-" + item.rawValue)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 31)
            // 侧栏保留固定宽度，右侧提醒表在同一窗口内按一致的列宽布局。
            .frame(width: 132)
            .background(MonitorPalette.card)
            .accessibilityLabel("设置分类")
            .focused($sidebarFocused)
            .onAppear { sidebarFocused = true }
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
                    }
                }
                .padding(17)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(category)
        }
        .foregroundStyle(.primary)
        .onChange(of: category) { _ in editingColor = nil }
    }

    // 系统登录授权可在其他应用中更改，直接显示服务状态并在开关旁提供授权入口。
    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            preferenceToggle("登录时自动启动", isOn: Binding(get: { settings.loginEnabled }, set: { settings.setLogin($0) }))
                .disabled(settings.loginBusy)
            if settings.loginNeedsApproval || settings.loginMessage != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Text(settings.loginMessage ?? "需在系统设置中允许登录启动")
                        .font(.caption)
                        .foregroundStyle(MonitorPalette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    if settings.loginNeedsApproval {
                        Button("打开登录项设置") { settings.openLoginSettings() }
                            .controlSize(.small)
                    }
                }
            }
            AppearanceCards(settings: settings)
            if #available(macOS 26.0, *) {
                Text("Liquid Glass 材质由 macOS 管理。")
                    .font(.caption).foregroundStyle(MonitorPalette.secondary)
            }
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
        VStack(alignment: .leading, spacing: 9) {
            preferenceToggle("在菜单栏显示", isOn: $settings.menuVisible)
            Text("选择要常驻菜单栏的指标。")
                .foregroundStyle(MonitorPalette.secondary)
            VStack(spacing: 0) {
                ForEach(MenuMetric.allCases) { metric in
                    if metric != MenuMetric.allCases.first {
                        Divider().overlay(MonitorPalette.rule)
                    }
                    let info = metric.dashboardInfo
                    Toggle(isOn: Binding(get: { settings.enabled(metric) }, set: { settings.setEnabled(metric, $0) })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(info.name).fontWeight(.semibold)
                            Text(info.detail).font(.caption).foregroundStyle(MonitorPalette.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityLabel(info.name)
                    .accessibilityHint(info.detail)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 39)
                }
            }
            .modifier(CardSurface(fill: MonitorPalette.card))
            Text("菜单栏开启时，即使关闭全部指标，也会保留应用图标。")
                .font(.caption)
                .foregroundStyle(MonitorPalette.secondary)
        }
    }

    // 每行绑定自己的提醒开关，菜单栏是否显示该指标由另一个分类独立控制。
    private var alertSettings: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("启用后可编辑阈值和颜色，达到阈值时读数与标签一起变色。")
                .font(.caption).foregroundStyle(MonitorPalette.secondary)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("指标").frame(maxWidth: .infinity, alignment: .leading)
                    Text("阈值").frame(width: AlertColumns.threshold, alignment: .leading)
                    Text("提醒颜色").frame(width: AlertColumns.color)
                    Text("启用").frame(width: AlertColumns.toggle)
                }
                .font(.caption).foregroundStyle(MonitorPalette.secondary)
                .accessibilityHidden(true)
                .padding(.horizontal, 12).padding(.vertical, 6)
                ForEach([MenuMetric.cpu, .memory, .disk, .thermal]) { metric in
                    Divider().overlay(MonitorPalette.rule)
                    AlertRuleRow(settings: settings, metric: metric,
                                 name: metric == .thermal ? "热状态" : metric.dashboardInfo.name,
                                 editingColor: $editingColor)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
            }
            .modifier(CardSurface(fill: MonitorPalette.card))
        }
    }
}

// 设置列表和主页卡片沿用相同的指标名称，避免同一项在两种视图里出现不同的含义。
private extension MenuMetric {
    var dashboardInfo: (name: String, detail: String) {
        switch self {
        case .cpu: return ("CPU", "总使用率")
        case .memory: return ("内存", "已用百分比")
        case .network: return ("网络", "上传与下载速度")
        case .disk: return ("磁盘", "启动卷已用百分比")
        case .thermal: return ("系统热状态", "系统报告的热负载等级")
        }
    }
}

extension DashboardView {
    private func network(chartHeight: CGFloat) -> some View {
        let sample = metrics.snapshot
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("网络速度").font(.system(size: 13, weight: .semibold))
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(sample.upload != nil ? MonitorPalette.connected : MonitorPalette.secondary)
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                    Text(sample.networkState).font(.caption)
                }
                .foregroundStyle(MonitorPalette.secondary)
            }
            HStack(spacing: isPopover ? 25 : 44) {
                reading("上传", symbol: "arrow.up", rate: sample.upload, color: MonitorPalette.upload)
                reading("下载", symbol: "arrow.down", rate: sample.download, color: MonitorPalette.download)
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
        // 磁盘主值显示剩余容量，命中时补上已用百分比，用户能直接核对触发原因。
        let diskUsage = settings.isHigh(.disk, snapshot: sample)
            ? "已用 \(MonitorFormat.percent(sample.usagePercent(for: .disk))) · " : ""
        // 两行共用等宽的弹性列，长容量说明可以折行，不能把同列的另一张卡片挤窄。
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8, alignment: .topLeading), count: 2)
        return LazyVGrid(columns: columns, spacing: 8) {
            metricCard(.cpu, icon: "cpu", value: MonitorFormat.percent(sample.usagePercent(for: .cpu)),
                       detail: "总使用率", gauge: sample.cpu)
            metricCard(.memory, icon: "memorychip", value: MonitorFormat.percent(sample.usagePercent(for: .memory)),
                       detail: MonitorFormat.memoryDetail(used: sample.memoryUsed, total: sample.memoryTotal))
            metricCard(.disk, icon: "internaldrive", value: MonitorFormat.diskCapacity(sample.diskAvailable),
                       detail: "可用 · \(diskUsage)总计 \(MonitorFormat.diskCapacity(sample.diskTotal))")
            metricCard(.thermal, icon: "thermometer.medium", value: sample.thermal, detail: thermalDetail(sample.thermal))
        }
    }

    private func thermalDetail(_ state: String) -> String {
        switch state {
        case "正常": return "系统热负载处于正常水平"
        case "升高": return "系统热负载有所升高"
        case "严重": return "系统热负载较高"
        case "危急": return "系统热负载已达危急等级"
        default: return "系统尚未提供可识别的等级"
        }
    }

    // 同一指标的名称、数值与单位合并为一个朗读元素，装饰图标不会打断读数。
    private func metricCard(_ metric: MenuMetric, icon: String, value: String, detail: String,
                            gauge: Double? = nil) -> some View {
        let warning = settings.isHigh(metric, snapshot: metrics.snapshot)
        let highlight = Color(nsColor: settings.color(for: metric))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(metric.dashboardInfo.name).font(.system(size: 12, weight: .semibold))
                if warning {
                    Text(metric == .thermal ? "达到阈值" : "高负载")
                        .font(.caption2).foregroundStyle(MonitorPalette.secondary)
                }
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MonitorPalette.secondary)
                    .frame(width: 21, height: 18)
                    .background(MonitorPalette.rule, in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityHidden(true)
            }
            Text(value)
                .font(.system(size: 21, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(warning ? highlight : Color.primary)
            HStack(spacing: 5) {
                if let gauge {
                    ProgressView(value: gauge, total: 100)
                        .progressViewStyle(.linear)
                        .tint(warning ? highlight : Color.accentColor)
                        // 进度条只占一行说明文字的高度，首次 CPU 差分就绪时两列卡片不会错位。
                        .controlSize(.small)
                        .frame(width: 38, height: 8)
                        .accessibilityHidden(true)
                }
                Text(detail).font(.caption).foregroundStyle(MonitorPalette.secondary)
                    .lineLimit(2)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .modifier(CardSurface(fill: MonitorPalette.card))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dashboard-card-" + metric.rawValue)
    }
}

// 表头与行共用列宽，窗口收窄时只收缩指标名的空白，不会错开数字框、热状态菜单或末列开关。
private enum AlertColumns {
    static let threshold: CGFloat = 80
    static let color: CGFloat = 50
    static let toggle: CGFloat = 32
}

// 原生弹出按钮接受整列宽度，短等级名称也能拥有与百分比输入框对齐的可见边界和点击区。
private struct ThermalThresholdMenu: NSViewRepresentable {
    @Binding var selection: Int

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        button.addItems(withTitles: MonitorSettings.thermalLevels)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setAccessibilityLabel("热状态提醒阈值")
        button.setAccessibilityIdentifier("threshold-thermal")
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        return button
    }

    // 宽度服从表格单元格，高度沿用系统小型控件，避免仅给文字外层留白而按钮本身仍缩窄。
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? AlertColumns.threshold, height: nsView.intrinsicContentSize.height)
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.selection = $selection
        button.isEnabled = context.environment.isEnabled
        if button.indexOfSelectedItem != selection { button.selectItem(at: selection) }
    }

    // 保留系统菜单的键盘与 VoiceOver 行为，用户选择后直接更新状态项与主页共用的阈值。
    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<Int>
        init(selection: Binding<Int>) { self.selection = selection }

        @objc func choose(_ sender: NSPopUpButton) {
            guard sender.isEnabled, sender.indexOfSelectedItem >= 0 else { return }
            selection.wrappedValue = sender.indexOfSelectedItem
        }
    }
}

// 阈值与颜色都引用该行自己的指标，编辑时只有该指标的提醒规则会更新。
@MainActor
private struct AlertRuleRow: View {
    @ObservedObject var settings: MonitorSettings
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
                if metric == .thermal {
                    ThermalThresholdMenu(selection: Binding(
                        get: { settings.threshold(for: metric) },
                        set: { settings.setThreshold($0, for: metric) }
                    ))
                    .frame(width: AlertColumns.threshold)
                    .disabled(!enabled)
                } else {
                    TextField("\(name)阈值", text: Binding(get: {
                        draft ?? String(settings.threshold(for: metric))
                    }, set: { text in
                        draft = text
                        if let percent = validPercent(text) { settings.setThreshold(percent, for: metric) }
                    }))
                    .focused($focused)
                    .onSubmit { draft = nil }
                    .accessibilityLabel("\(name)阈值（百分比）")
                    .accessibilityIdentifier("threshold-\(metric.rawValue)")
                    .frame(width: AlertColumns.threshold)
                    // 有效百分比最多三位，后缀放在框内可和等级选择框对齐，长草稿编辑时让出文字空间。
                    .overlay(alignment: .trailing) {
                        if (draft?.count ?? 0) <= 3 {
                            Text("%").foregroundStyle(MonitorPalette.secondary).padding(.trailing, 6)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .disabled(!enabled)
                }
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
                .accessibilityLabel("\(name)提醒颜色")
                .accessibilityValue(String(format: "#%06X", settings.rgb(for: metric)))
                .accessibilityIdentifier("alert-color-\(metric.rawValue)")
                .frame(width: AlertColumns.color)
                .disabled(!enabled)
                Toggle("启用\(name)提醒", isOn: Binding(
                    get: { settings.isAlertEnabled(metric) },
                    set: { settings.setAlertEnabled($0, for: metric) }
                ))
                .labelsHidden().toggleStyle(.switch)
                .accessibilityLabel("启用\(name)提醒")
                .accessibilityIdentifier("alert-enabled-\(metric.rawValue)")
                .frame(width: AlertColumns.toggle)
            }
            .controlSize(.small)
            if enabled, let draft, validPercent(draft) == nil {
                Text("请输入 1 至 100 的整数。").font(.caption).foregroundStyle(MonitorPalette.warning)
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
            if let draft, validPercent(draft) != value { self.draft = nil }
        }
    }

    // 百分比只接收整数，越界或尚未输入完整时保留此前有效设置。
    private func validPercent(_ text: String) -> Int? {
        guard !text.isEmpty, text.allSatisfy(\.isNumber), let value = Int(text),
              (1...100).contains(value) else { return nil }
        return value
    }
}

// 用十六进制可准确复用指定颜色，三个 sRGB 滑杆则支持直接挑选并预览。
@MainActor
private struct AlertColorEditor: View {
    @ObservedObject var settings: MonitorSettings
    let metric: MenuMetric
    let name: String
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("十六进制").foregroundStyle(MonitorPalette.secondary)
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
                .accessibilityLabel("\(name)十六进制颜色")
                .accessibilityIdentifier("alert-hex-\(metric.rawValue)")
            }
            if let draft, parseRGB(draft) == nil {
                Text("请输入六位十六进制色值，例如 #FF453A。")
                    .foregroundStyle(MonitorPalette.warning)
            }
            channel("红", shift: 16, tint: .red)
            channel("绿", shift: 8, tint: .green)
            channel("蓝", shift: 0, tint: .blue)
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
            .accessibilityLabel("\(name)提醒颜色，\(label)色分量")
            .accessibilityValue(String(value))
            Text(String(value)).monospacedDigit().frame(width: 26, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

// 网络区和指标卡的边界使用相同圆角，让紧凑浮层和可调整大小的窗口保持一致。
private struct CardSurface: ViewModifier {
    let fill: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return content.background(fill, in: shape).overlay(shape.strokeBorder(MonitorPalette.rule, lineWidth: 1))
    }
}
