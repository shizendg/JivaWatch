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
    // 上传和下载使用原型的两组明暗色，曲线与读数共享颜色，线型额外区分方向。
    static let upload = adaptive(light: 0x006D60, dark: 0x6BDCCC)
    static let download = adaptive(light: 0x195AAA, dark: 0x96BEFF)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

// 两个入口各自记住正在浏览的页，读数与配置则由宿主统一持有，关窗不会中断采集。
@MainActor
struct DashboardView: View {
    @ObservedObject var metrics: MetricsStore
    @ObservedObject var settings: MonitorSettings
    let isPopover: Bool
    let openWindow: () -> Void
    @State private var showingFields = false
    // 同时只展开当前指标的调色区域，紧凑浮层内仍能看出改的是哪一项。
    @State private var editingColor: MenuMetric?

    init(metrics: MetricsStore, settings: MonitorSettings, isPopover: Bool, openWindow: @escaping () -> Void) {
        self.metrics = metrics
        self.settings = settings
        self.isPopover = isPopover
        self.openWindow = openWindow
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isPopover { windowPreferences }

            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    navigation
                    if showingFields {
                        fields
                    } else {
                        network
                        metricCards
                        HStack {
                            Text("本机采样")
                            Spacer()
                            Text(metrics.snapshot.history.isEmpty ? "等待首个采样" :
                                 (metrics.snapshot.networkState == "采样中" ? "正在建立采样基线" : "每秒更新"))
                        }
                        .font(.caption)
                        .foregroundStyle(MonitorPalette.secondary)
                    }
                }
                .padding(isPopover ? 15 : 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 根视图保持透明，宿主负责玻璃材质，开关和键盘焦点继承 Mac 的强调色。
        .foregroundStyle(.primary)
    }

    // 登录授权可能在系统设置中变化；开关读取服务状态，错误说明保留在操作入口旁。
    private var windowPreferences: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 18) {
                Spacer(minLength: 0)
                Toggle("登录时自动启动", isOn: Binding(get: { settings.loginEnabled }, set: { settings.setLogin($0) }))
                    .disabled(settings.loginBusy)
                Toggle("在菜单栏显示", isOn: $settings.menuVisible)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 12))
            if settings.loginNeedsApproval || settings.loginMessage != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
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
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(MonitorPalette.network)
        .overlay(alignment: .bottom) { Rectangle().fill(MonitorPalette.rule).frame(height: 1) }
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            Text(showingFields ? (isPopover ? "显示设置" : "菜单栏项目") : "系统概览")
                .font(.system(size: isPopover ? 17 : 19, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if isPopover && !showingFields {
                Button("打开窗口", action: openWindow)
            }
            Button(showingFields ? "返回概览" : (isPopover ? "显示设置" : "菜单栏项目")) {
                editingColor = nil
                showingFields.toggle()
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(minHeight: 25)
    }

    // 选择项始终可编辑，暂时隐藏整个菜单栏时也能为下次显示预先配置。
    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            AppearanceCards(settings: settings)
            if #available(macOS 26.0, *) {
                Text("Liquid Glass 材质由 macOS 管理。")
                    .font(.caption).foregroundStyle(MonitorPalette.secondary)
            }
            Text("选择要常驻菜单栏的指标。")
                .foregroundStyle(MonitorPalette.secondary)
            VStack(spacing: 0) {
                ForEach(MenuMetric.allCases) { metric in
                    if metric != MenuMetric.allCases.first {
                        Divider().overlay(MonitorPalette.rule)
                    }
                    let info = fieldInfo(metric)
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
                    .frame(minHeight: 49)
                }
            }
            .modifier(CardSurface(fill: MonitorPalette.card))
            Text("菜单栏开启时，即使关闭全部指标，也会保留应用图标。")
                .font(.caption)
                .foregroundStyle(MonitorPalette.secondary)
            alertSettings
        }
    }

    // 提醒规则独立于是否常驻菜单栏，关闭某列后仍可配置其详情卡片的提示。
    private var alertSettings: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("高负载提醒").font(.headline).accessibilityAddTraits(.isHeader)
            Text("达到阈值时，菜单栏读数和下方标签一起变为提醒色。")
                .font(.caption).foregroundStyle(MonitorPalette.secondary)
            VStack(spacing: 0) {
                HStack {
                    Text("指标").frame(maxWidth: .infinity, alignment: .leading)
                    Text("阈值").frame(width: 84, alignment: .leading)
                    Text("提醒颜色").frame(width: 60)
                }
                .font(.caption).foregroundStyle(MonitorPalette.secondary)
                .accessibilityHidden(true)
                .padding(.horizontal, 12).padding(.vertical, 6)
                ForEach([MenuMetric.cpu, .memory, .disk, .thermal]) { metric in
                    Divider().overlay(MonitorPalette.rule)
                    AlertRuleRow(settings: settings, metric: metric,
                                 name: metric == .thermal ? "热状态" : fieldInfo(metric).name,
                                 editingColor: $editingColor)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
            }
            .modifier(CardSurface(fill: MonitorPalette.card))
        }
    }

    private func fieldInfo(_ metric: MenuMetric) -> (name: String, detail: String) {
        switch metric {
        case .cpu: return ("CPU", "总使用率")
        case .memory: return ("内存", "已用百分比")
        case .network: return ("网络", "上传与下载速度")
        case .disk: return ("磁盘", "启动卷已用百分比")
        case .thermal: return ("系统热状态", "系统报告的热负载等级")
        }
    }

    private var network: some View {
        let sample = metrics.snapshot
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("网络速度").font(.system(size: 13, weight: .semibold))
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(sample.upload != nil ? MonitorPalette.upload : MonitorPalette.secondary)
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
            TrafficChart(history: sample.history, height: isPopover ? 55 : 66)
        }
        .padding(12)
        .modifier(CardSurface(fill: MonitorPalette.network))
    }

    private func reading(_ title: String, symbol: String, rate: Double?, color: Color) -> some View {
        let parts = MonitorFormat.rateComponents(rate)
        return VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(MonitorPalette.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(parts.number)
                    .font(.system(size: isPopover ? 21 : 24, weight: .semibold, design: .monospaced))
                    .foregroundStyle(color)
                Text(parts.unit).font(.caption).foregroundStyle(MonitorPalette.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(MonitorFormat.speed(rate))
    }

    private var metricCards: some View {
        let sample = metrics.snapshot
        // 磁盘主值显示剩余容量，命中时补上已用百分比，用户能直接核对触发原因。
        let diskUsage = settings.isHigh(.disk, snapshot: sample)
            ? "已用 \(MonitorFormat.percent(sample.usagePercent(for: .disk))) · " : ""
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                metricCard(.cpu, icon: "cpu", value: MonitorFormat.percent(sample.usagePercent(for: .cpu)),
                           detail: "总使用率", gauge: sample.cpu)
                metricCard(.memory, icon: "memorychip", value: MonitorFormat.percent(sample.usagePercent(for: .memory)),
                           detail: MonitorFormat.memoryDetail(used: sample.memoryUsed, total: sample.memoryTotal))
            }
            HStack(spacing: 8) {
                metricCard(.disk, icon: "internaldrive", value: MonitorFormat.diskCapacity(sample.diskAvailable),
                           detail: "可用 · \(diskUsage)总计 \(MonitorFormat.diskCapacity(sample.diskTotal))")
                metricCard(.thermal, icon: "thermometer.medium", value: sample.thermal, detail: thermalDetail(sample.thermal))
            }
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
                Text(fieldInfo(metric).name).font(.system(size: 12, weight: .semibold))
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardSurface(fill: MonitorPalette.card))
        .accessibilityElement(children: .combine)
    }
}

// 阈值与颜色都引用该行自己的指标，两处设置页可以同时打开并即时反映对方的修改。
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
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(name).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                if metric == .thermal {
                    Picker("热状态提醒阈值", selection: Binding(
                        get: { settings.threshold(for: metric) },
                        set: { settings.setThreshold($0, for: metric) }
                    )) {
                        ForEach(MonitorSettings.thermalLevels.indices, id: \.self) { rank in
                            Text(MonitorSettings.thermalLevels[rank]).tag(rank)
                        }
                    }
                    .labelsHidden().accessibilityLabel("热状态提醒阈值")
                    .accessibilityIdentifier("threshold-thermal")
                    .frame(width: 84)
                } else {
                    HStack(spacing: 3) {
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
                        .frame(width: 53)
                        Text("%").foregroundStyle(MonitorPalette.secondary)
                    }
                    .frame(width: 84, alignment: .leading)
                }
                Button {
                    editingColor = editingColor == metric ? nil : metric
                } label: {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(nsColor: settings.color(for: metric)))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.45), lineWidth: 1))
                        .frame(width: 34, height: 16)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("\(name)提醒颜色")
                .accessibilityValue(String(format: "#%06X", settings.rgb(for: metric)))
                .accessibilityIdentifier("alert-color-\(metric.rawValue)")
                .frame(width: 60)
            }
            .controlSize(.small)
            if let draft, validPercent(draft) == nil {
                Text("请输入 1 至 100 的整数。").font(.caption).foregroundStyle(MonitorPalette.warning)
            }
            if editingColor == metric {
                // 菜单栏浮层在外部窗口成为活动窗口后会关闭，因此调色控件直接放在色块下方。
                AlertColorEditor(settings: settings, metric: metric, name: name)
            }
        }
        .onChange(of: focused) { if !$0 { draft = nil } }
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
    }

    // 限制为六个十六进制数字，避免八位色值意外覆盖不透明度或截断通道。
    private func parseRGB(_ text: String) -> Int? {
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return Int(digits, radix: 16)
    }

    // 每次拖动只替换对应的八位分量；另外两个分量从最新偏好读取，以保留另一入口的编辑。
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
