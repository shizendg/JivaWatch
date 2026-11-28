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

// 两个面板共用原型的深蓝色层次；速率曲线另有线型和方向标签，色觉不影响辨识。
enum MonitorPalette {
    static let background = Color(red: 0.067, green: 0.118, blue: 0.196)
    static let card = Color(red: 0.078, green: 0.129, blue: 0.212)
    static let network = Color(red: 0.086, green: 0.141, blue: 0.227)
    static let rule = Color(red: 0.200, green: 0.275, blue: 0.388)
    static let secondary = Color(red: 0.655, green: 0.718, blue: 0.816)
    static let upload = Color(red: 0.388, green: 0.855, blue: 0.796)
    static let download = Color(red: 0.608, green: 0.722, blue: 1.000)
    static let warning = Color(red: 0.969, green: 0.780, blue: 0.510)
}

// 两个入口各自记住正在浏览的页，读数与配置则由宿主统一持有，关窗不会中断采集。
@MainActor
struct DashboardView: View {
    @ObservedObject var metrics: MetricsStore
    @ObservedObject var settings: MonitorSettings
    let isPopover: Bool
    let openWindow: () -> Void
    @State private var showingFields = false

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
        .foregroundStyle(Color.white)
        .background(MonitorPalette.background)
        .colorScheme(.dark)
        .tint(MonitorPalette.download)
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
        let memoryPercent: Double? = sample.memoryUsed.flatMap { used in
            sample.memoryTotal.flatMap { total in
                total > 0 && used <= total ? Double(used) / Double(total) * 100 : nil
            }
        }
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                metricCard("CPU", icon: "cpu", value: MonitorFormat.percent(sample.cpu), detail: "总使用率",
                           warning: (sample.cpu ?? 0) >= 85, gauge: sample.cpu)
                metricCard("内存", icon: "memorychip", value: MonitorFormat.percent(memoryPercent),
                           detail: MonitorFormat.memoryDetail(used: sample.memoryUsed, total: sample.memoryTotal))
            }
            HStack(spacing: 8) {
                metricCard("磁盘", icon: "internaldrive", value: MonitorFormat.diskCapacity(sample.diskAvailable),
                           detail: "可用 · 总计 \(MonitorFormat.diskCapacity(sample.diskTotal))")
                metricCard("系统热状态", icon: "thermometer.medium", value: sample.thermal, detail: thermalDetail(sample.thermal),
                           warning: ["严重", "危急"].contains(sample.thermal))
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
    private func metricCard(_ title: String, icon: String, value: String, detail: String,
                            warning: Bool = false, gauge: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MonitorPalette.download)
                    .frame(width: 21, height: 18)
                    .background(MonitorPalette.rule, in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityHidden(true)
            }
            Text(value)
                .font(.system(size: 21, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(warning ? MonitorPalette.warning : Color.white)
            HStack(spacing: 5) {
                if let gauge {
                    ProgressView(value: gauge, total: 100)
                        .progressViewStyle(.linear)
                        // 进度条只占一行说明文字的高度，首次 CPU 差分就绪时两列卡片不会错位。
                        .controlSize(.small)
                        .frame(width: 38, height: 8)
                        .accessibilityHidden(true)
                }
                Text(detail).font(.caption).foregroundStyle(MonitorPalette.secondary)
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

// 网络区和指标卡的边界使用相同圆角，让紧凑浮层和可调整大小的窗口保持一致。
private struct CardSurface: ViewModifier {
    let fill: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return content.background(fill, in: shape).overlay(shape.strokeBorder(MonitorPalette.rule, lineWidth: 1))
    }
}
