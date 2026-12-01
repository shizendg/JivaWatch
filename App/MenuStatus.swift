// 保留系统状态按钮的点按、键盘和辅助功能，浮层内容与主窗口共用同一份 SwiftUI 视图。
import AppKit
import SwiftUI
// 状态项跟随采样和偏好刷新，关闭详情不会中断后台采样。
import Combine

/// 保留两行显示文本和完整的语音描述，紧凑标签仍可通过悬停与 VoiceOver 读懂。
private struct MenuColumn: Equatable {
    let top: String
    let bottom: String
    let isNetwork: Bool
    let spoken: String

    // 百分比按常见两位数预留空间，网速可容纳方向和每秒单位；较长读数在绘制时缩放。
    var width: CGFloat { isNetwork ? 54 : 27 }

    // 数值在上便于横向扫读，下方短标签与辅助功能使用的中文名称可分别表达。
    static func metric(_ label: String, value: String, spokenName: String) -> Self {
        Self(top: value, bottom: label, isNetwork: false, spoken: "\(spokenName) \(value)")
    }
}

/// 只绘制图标和读数，事件与 VoiceOver 入口仍由原生 NSStatusBarButton 统一负责。
@MainActor
private final class StatusReadout: NSView {
    // 系统高亮背景本身带有圆弧端部，文字两端各留 1 pt，避免两端重复留白。
    private let edgeInset: CGFloat = 1
    private let dividerWidth: CGFloat = 1
    var columns: [MenuColumn] = [] {
        didSet { if oldValue != columns { needsDisplay = true } }
    }

    var requiredWidth: CGFloat {
        guard !columns.isEmpty else { return 24 }
        return columns.reduce(2 * edgeInset) { $0 + $1.width } + CGFloat(columns.count - 1) * dividerWidth
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let middle = bounds.midY
        // 沿用系统当前菜单栏的前景色，按住高亮按钮时文字与分隔线一起切换对比度。
        let ink: NSColor = (superview as? NSStatusBarButton)?.isHighlighted == true ? .selectedMenuItemTextColor : .labelColor
        if columns.isEmpty {
            ink.setFill()
            // 指标全关仍需提供可点击的入口，此时用整个状态项居中承载应用的四柱图标。
            for (index, height) in [CGFloat(6), 12, 9, 15].enumerated() {
                let x = bounds.midX - 7.5 + CGFloat(index * 4)
                let frame = NSRect(x: x, y: middle - 7.5, width: 2.7, height: height)
                NSBezierPath(roundedRect: frame, xRadius: 1.2, yRadius: 1.2).fill()
            }
            return
        }
        var x = bounds.minX + edgeInset
        for (index, column) in columns.enumerated() {
            if index > 0 {
                ink.withAlphaComponent(0.45).setFill()
                NSBezierPath(rect: NSRect(x: x, y: middle - 7, width: dividerWidth, height: 14)).fill()
                x += dividerWidth
            }
            let cell = NSRect(x: x, y: bounds.minY, width: column.width, height: bounds.height)
            if column.isNetwork {
                // 两个箭头共用左边界，数值位数变化不会让每行的起点移动。
                let row = cell.insetBy(dx: 1.5, dy: 0)
                drawLine(column.top, in: row, centerY: middle + 4.75, size: 9, weight: .medium, ink: ink)
                drawLine(column.bottom, in: row, centerY: middle - 4.75, size: 9, weight: .medium, ink: ink)
            } else {
                drawLine(column.top, in: cell, centerY: middle + 4.25, size: 10.5, weight: .semibold, ink: ink, centered: true)
                drawLine(column.bottom, in: cell, centerY: middle - 5.25, size: 7, weight: .medium, ink: ink, centered: true)
            }
            x += column.width
        }
    }

    // 系统字体按实际语言和字符回退；极长的网速只缩放本行，完整单位和兄弟列的位置都能保留。
    private func drawLine(_ text: String, in row: NSRect, centerY: CGFloat, size: CGFloat,
                          weight: NSFont.Weight, ink: NSColor, centered: Bool = false) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
            .foregroundColor: ink
        ]
        let string = text as NSString
        let measured = string.size(withAttributes: style)
        let scale = measured.width > row.width ? row.width / measured.width : 1
        let x = centered ? row.midX - measured.width * scale / 2 : row.minX
        // 缩放已测量的字形可以精确容纳长单位；重新选择小字号时，系统的字距也会变化。
        context.saveGState()
        context.translateBy(x: x, y: centerY - measured.height * scale / 2)
        context.scaleBy(x: scale, y: scale)
        string.draw(at: .zero, withAttributes: style)
        context.restoreGState()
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
        // 把需要逐行读取的网速放在末尾，其他数值横向对齐。设置仍按原有标识保存。
        let displayOrder: [MenuMetric] = [.cpu, .memory, .disk, .thermal, .network]
        readout.columns = displayOrder.filter(settings.enabled).map { metric in
            switch metric {
            case .cpu:
                return .metric("CPU", value: MonitorFormat.percent(snapshot.cpu), spokenName: "CPU")
            case .memory:
                let usage = partPercent(snapshot.memoryUsed, of: snapshot.memoryTotal)
                return .metric("MEM", value: MonitorFormat.percent(usage), spokenName: "内存")
            case .disk:
                let free = partPercent(snapshot.diskAvailable, of: snapshot.diskTotal)
                return .metric("DISK", value: MonitorFormat.percent(free.map { 100 - $0 }), spokenName: "磁盘")
            case .thermal:
                return .metric("热状态", value: snapshot.thermal, spokenName: "系统热状态")
            case .network:
                let up = MonitorFormat.speed(snapshot.upload)
                let down = MonitorFormat.speed(snapshot.download)
                let spoken = "\(snapshot.networkState)，上传 \(up)，下载 \(down)"
                // 箭头后用窄空格，给长单位留出位置，辅助功能仍读出完整方向和速率。
                return MenuColumn(top: "↑\u{2009}\(up)", bottom: "↓\u{2009}\(down)", isNetwork: true, spoken: spoken)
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
