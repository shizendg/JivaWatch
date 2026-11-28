// 保留系统状态按钮的点按、键盘和辅助功能，浮层内容与主窗口共用同一份 SwiftUI 视图。
import AppKit
import SwiftUI
// 状态项跟随采样和偏好刷新，关闭详情不会中断后台采样。
import Combine

/// 每列预留固定宽度，网络数字变化时不会挤动相邻的系统状态项。
private struct MenuColumn: Equatable {
    let text: String
    let secondLine: String?
    let width: CGFloat
    let spoken: String

    init(_ text: String, secondLine: String? = nil, width: CGFloat, spoken: String? = nil) {
        self.text = text
        self.secondLine = secondLine
        self.width = width
        self.spoken = spoken ?? text
    }

    // 四、五项时把名称与值叠为两行；每列预留完整百分比，读数变化不触发状态项重新排位。
    static func metric(_ name: String, value: String, compact: Bool, spokenName: String? = nil) -> Self {
        let spoken = "\(spokenName ?? name) \(value)"
        return compact
            ? Self(name, secondLine: value, width: 30, spoken: spoken)
            : Self("\(name) \(value)", width: name == "热" ? 50 : 59, spoken: spoken)
    }
}

/// 只绘制图标和读数，事件与 VoiceOver 入口仍由原生 NSStatusBarButton 统一负责。
@MainActor
private final class StatusReadout: NSView {
    var columns: [MenuColumn] = [] {
        didSet { if oldValue != columns { needsDisplay = true } }
    }

    var requiredWidth: CGFloat { columns.reduce(24) { $0 + $1.width } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let middle = bounds.midY
        NSColor.labelColor.setFill()
        // 按高度区分四根柱，浅色、深色和高对比度菜单栏都沿用系统文字颜色。
        for (index, height) in [CGFloat(6), 12, 9, 15].enumerated() {
            let frame = NSRect(x: CGFloat(4 + index * 4), y: middle - 7.5, width: 2.7, height: height)
            NSBezierPath(roundedRect: frame, xRadius: 1.2, yRadius: 1.2).fill()
        }
        var x: CGFloat = 23
        for column in columns {
            if let second = column.secondLine {
                drawLine(column.text, x: x, centerY: middle + 4.7, size: 9)
                drawLine(second, x: x, centerY: middle - 4.7, size: 9)
            } else {
                drawLine(column.text, x: x, centerY: middle, size: 11)
            }
            x += column.width
        }
    }

    private func drawLine(_ text: String, x: CGFloat, centerY: CGFloat, size: CGFloat) {
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor.labelColor
        ]
        let string = text as NSString
        string.draw(at: NSPoint(x: x, y: centerY - string.size(withAttributes: style).height / 2),
                    withAttributes: style)
    }
}

/// 隐藏状态项只收起入口；偏好、计数器与网络历史仍由应用持有。
@MainActor
final class MenuStatus: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: 24)
    private let readout = StatusReadout(frame: .zero)
    private var popover: NSPopover?
    private var escapeMonitor: Any?
    private let metrics: MetricsStore
    private let settings: MonitorSettings
    private let openWindow: () -> Void
    private var subscriptions = Set<AnyCancellable>()

    init(metrics: MetricsStore, settings: MonitorSettings, openWindow: @escaping () -> Void) {
        self.metrics = metrics
        self.settings = settings
        self.openWindow = openWindow
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityLabel("诺娃监视器")
            readout.frame = button.bounds
            readout.autoresizingMask = [.width, .height]
            readout.setAccessibilityElement(false)
            button.addSubview(readout)
        }
        refresh()
        // objectWillChange 先于赋值发出，延后到主队列再读取整组选项可拿到最终状态。
        settings.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.refresh()
        }.store(in: &subscriptions)
        metrics.$snapshot.sink { [weak self] snapshot in
            guard let self, self.item.isVisible else { return }
            self.updateReadout(snapshot)
        }.store(in: &subscriptions)
    }

    private func refresh() {
        if !settings.menuVisible { closePopover() }
        if item.isVisible != settings.menuVisible { item.isVisible = settings.menuVisible }
        if item.isVisible { updateReadout(metrics.snapshot) }
    }

    private func updateReadout(_ snapshot: MonitorSnapshot) {
        // 快捷读数采用与详情相同的单位，只在顶部将磁盘换算为已用比例。
        let selected = MenuMetric.allCases.filter(settings.enabled)
        let compact = selected.count >= 4
        readout.columns = selected.map { metric in
            switch metric {
            case .cpu:
                return .metric("CPU", value: MonitorFormat.percent(snapshot.cpu), compact: compact)
            case .memory:
                let usage = partPercent(snapshot.memoryUsed, of: snapshot.memoryTotal)
                return .metric("内存", value: MonitorFormat.percent(usage), compact: compact)
            case .disk:
                let free = partPercent(snapshot.diskAvailable, of: snapshot.diskTotal)
                return .metric("磁盘", value: MonitorFormat.percent(free.map { 100 - $0 }), compact: compact)
            case .thermal:
                return .metric("热", value: snapshot.thermal, compact: compact, spokenName: "系统热状态")
            case .network:
                let up = MonitorFormat.speed(snapshot.upload)
                let down = MonitorFormat.speed(snapshot.download)
                let spoken = "\(snapshot.networkState)，上传 \(up)，下载 \(down)"
                if compact {
                    // 箭头指示每秒速率，紧凑模式省略重复的 /s；悬停和 VoiceOver 保留完整单位。
                    let shortUp = up.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "/s", with: "")
                    let shortDown = down.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "/s", with: "")
                    return MenuColumn("↑\(shortUp)", secondLine: "↓\(shortDown)", width: 48, spoken: spoken)
                }
                return MenuColumn("↑ \(up)", secondLine: "↓ \(down)", width: 66, spoken: spoken)
            }
        }
        if item.length != readout.requiredWidth { item.length = readout.requiredWidth }
        let summary = readout.columns.map(\.spoken).joined(separator: "，")
        item.button?.setAccessibilityValue(summary)
        item.button?.toolTip = summary.isEmpty ? "诺娃监视器" : summary
    }

    private func partPercent(_ part: UInt64?, of total: UInt64?) -> Double? {
        guard let part, let total, total > 0, part <= total else { return nil }
        return Double(part) / Double(total) * 100
    }

    @objc private func togglePopover() {
        guard popover == nil else { closePopover(); return }
        guard let button = item.button, button.window != nil else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        self.popover = popover
        let dashboard = DashboardView(metrics: metrics, settings: settings, isPopover: true) { [weak self] in
            self?.closePopover()
            self?.openWindow()
        }
        let host = NSHostingController(rootView: dashboard)
        let size = NSSize(width: 414, height: 460)
        host.preferredContentSize = size
        popover.contentViewController = host
        popover.contentSize = size
        // 只有用户按下状态按钮才接管键盘；进程仍是后台策略，登录启动时不会执行这条路径。
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard popover.isShown else { closePopover(); return }
        host.view.window?.makeKey()
        // 在浮层窗口内拦截 Escape，避免开关或按钮占有焦点时漏掉 SwiftUI 的退出命令。
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak host] event in
            guard event.keyCode == 53, let window = host?.view.window, event.window === window else { return event }
            self?.closePopover()
            return nil
        }
    }

    func closePopover() {
        guard let popover else { return }
        releasePopover(popover)
        popover.close()
    }

    func popoverDidClose(_ notification: Notification) {
        if let closed = notification.object as? NSPopover { releasePopover(closed) }
    }

    private func releasePopover(_ closed: NSPopover) {
        // 系统点击外部也会关闭浮层；旧关闭通知只能释放对应实例，避免影响重新显示后的新浮层。
        guard popover === closed else { return }
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        popover = nil
    }
}
