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
    private let popover = NSPopover()
    private let metrics: MetricsStore
    private let settings: MonitorSettings
    private let openWindow: () -> Void
    private var subscriptions = Set<AnyCancellable>()

    init(metrics: MetricsStore, settings: MonitorSettings, openWindow: @escaping () -> Void) {
        self.metrics = metrics
        self.settings = settings
        self.openWindow = openWindow
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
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
        readout.columns = MenuMetric.allCases.filter(settings.enabled).map { metric in
            switch metric {
            case .cpu:
                return MenuColumn("CPU \(MonitorFormat.percent(snapshot.cpu))", width: 59)
            case .memory:
                let usage = partPercent(snapshot.memoryUsed, of: snapshot.memoryTotal)
                return MenuColumn("内存 \(MonitorFormat.percent(usage))", width: 59)
            case .disk:
                let free = partPercent(snapshot.diskAvailable, of: snapshot.diskTotal)
                return MenuColumn("磁盘 \(MonitorFormat.percent(free.map { 100 - $0 }))", width: 59)
            case .thermal:
                return MenuColumn("热 \(snapshot.thermal)", width: 50, spoken: "系统热状态 \(snapshot.thermal)")
            case .network:
                let up = MonitorFormat.speed(snapshot.upload)
                let down = MonitorFormat.speed(snapshot.download)
                return MenuColumn("↑ \(up)", secondLine: "↓ \(down)", width: 66,
                                  spoken: "\(snapshot.networkState)，上传 \(up)，下载 \(down)")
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
        guard !popover.isShown else { closePopover(); return }
        guard let button = item.button, button.window != nil else { return }
        let dashboard = DashboardView(metrics: metrics, settings: settings, isPopover: true, openWindow: openWindow)
            .onExitCommand { [weak self] in self?.closePopover() }
        let host = NSHostingController(rootView: dashboard)
        let size = NSSize(width: 414, height: 460)
        host.preferredContentSize = size
        popover.contentViewController = host
        popover.contentSize = size
        // 只有用户按下状态按钮才接管键盘；进程仍是后台策略，登录启动时不会执行这条路径。
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
    }

    func closePopover() { if popover.isShown { popover.close() } }

    func popoverDidClose(_ notification: Notification) {
        // 关闭时释放 SwiftUI 对快照的观察，后台只更新仍可见的菜单栏读数。
        popover.contentViewController = nil
    }
}
