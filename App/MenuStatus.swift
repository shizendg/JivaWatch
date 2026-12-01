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
    // 把颜色放进列的比较值，读数没变时修改提醒色也会触发重绘。
    var alertInk: NSColor? = nil

    // 列宽同时决定文字中心和分隔线的位置，首尾收边时仍按完整的列排列。
    var width: CGFloat { isNetwork ? 68 : 34 }
    // 网速靠左，起始箭头前只有少量空隙，末尾则可从单位之后收回更多空间。
    var leadingTrim: CGFloat { isNetwork ? 2 : 4 }
    var trailingTrim: CGFloat { isNetwork ? 11 : 4 }

    // 数值在上便于横向扫读，下方短标签与辅助功能使用的中文名称可分别表达。
    static func metric(_ label: String, value: String, spokenName: String, alertInk: NSColor?) -> Self {
        let state = alertInk == nil ? "" : "，达到阈值"
        return Self(top: value, bottom: label, isNetwork: false, spoken: "\(spokenName) \(value)\(state)", alertInk: alertInk)
    }
}

/// 只绘制图标和读数，事件与 VoiceOver 入口仍由原生 NSStatusBarButton 统一负责。
@MainActor
private final class StatusReadout: NSView {
    // 短竖线单独占位，使任意两列之间都有一致的间距。
    private let dividerWidth: CGFloat = 1
    var columns: [MenuColumn] = [] {
        didSet { if oldValue != columns { needsDisplay = true } }
    }

    var requiredWidth: CGFloat {
        guard let first = columns.first, let last = columns.last else { return 24 }
        return columns.reduce(0) { $0 + $1.width } + CGFloat(columns.count - 1) * dividerWidth
            - first.leadingTrim - last.trailingTrim
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let middle = bounds.midY
        // 沿用系统当前菜单栏的前景色，按住高亮按钮时文字与分隔线一起切换对比度。
        let ink: NSColor = (superview as? NSStatusBarButton)?.isHighlighted == true ? .selectedMenuItemTextColor : .labelColor
        guard let first = columns.first else {
            ink.setFill()
            // 指标全关仍需提供可点击的入口，此时用整个状态项居中承载应用的四柱图标。
            for (index, height) in [CGFloat(6), 12, 9, 15].enumerated() {
                let x = bounds.midX - 7.5 + CGFloat(index * 4)
                let frame = NSRect(x: x, y: middle - 7.5, width: 2.7, height: height)
                NSBezierPath(roundedRect: frame, xRadius: 1.2, yRadius: 1.2).fill()
            }
            return
        }
        // 把整组读数向左平移，首尾以外的文字、箭头和短线之间仍保持原有距离。
        var x = bounds.minX - first.leadingTrim
        for (index, column) in columns.enumerated() {
            if index > 0 {
                ink.withAlphaComponent(0.45).setFill()
                NSBezierPath(rect: NSRect(x: x, y: middle - 7, width: dividerWidth, height: 14)).fill()
                x += dividerWidth
            }
            let cell = NSRect(x: x, y: bounds.minY, width: column.width, height: bounds.height)
            if column.isNetwork {
                // 两个箭头共用左边界，数值位数变化不会让每行的起点移动。
                let row = cell.insetBy(dx: 3, dy: 0)
                drawLine(column.top, in: row, centerY: middle + 4.75, size: 9, weight: .medium, ink: ink)
                drawLine(column.bottom, in: row, centerY: middle - 4.75, size: 9, weight: .medium, ink: ink)
            } else {
                // 两行共享该指标的状态色，分隔线和相邻项继续随菜单栏外观取色。
                let textColor = column.alertInk ?? ink
                drawLine(column.top, in: cell, centerY: middle + 4.25, size: 10.5, weight: .semibold, ink: textColor, centered: true)
                drawLine(column.bottom, in: cell, centerY: middle - 5.25, size: 7, weight: .medium, ink: textColor, centered: true)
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
        // 首尾的极宽字符串可能超出收紧后的按钮。只在触及外缘时移动或缩放这一行。
        let visible = row.intersection(bounds)
        guard visible.width > 0 else { return }
        let scale = measured.width > visible.width ? visible.width / measured.width : 1
        let textWidth = measured.width * scale
        let alignedX = centered ? row.midX - textWidth / 2 : row.minX
        let x = min(max(alignedX, visible.minX), visible.maxX - textWidth)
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
    // 收起浮层就释放尺寸订阅，上一轮导航不能改变下一次打开时的主页尺寸。
    private var popoverLayout: AnyCancellable?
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
        // 只改浮层本身，两处设置都能即时更新已打开的浮层，状态按钮仍使用菜单栏的外观。
        settings.$appearance.removeDuplicates().sink { [weak self] choice in
            self?.popover?.appearance = choice.appKitAppearance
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
            let alertInk = settings.isHigh(metric, snapshot: snapshot) ? settings.color(for: metric) : nil
            switch metric {
            case .cpu:
                return .metric("CPU", value: MonitorFormat.percent(snapshot.usagePercent(for: metric)), spokenName: "CPU", alertInk: alertInk)
            case .memory:
                return .metric("MEM", value: MonitorFormat.percent(snapshot.usagePercent(for: metric)), spokenName: "内存", alertInk: alertInk)
            case .disk:
                return .metric("DISK", value: MonitorFormat.percent(snapshot.usagePercent(for: metric)), spokenName: "磁盘", alertInk: alertInk)
            case .thermal:
                return .metric("热状态", value: snapshot.thermal, spokenName: "系统热状态", alertInk: alertInk)
            case .network:
                let up = MonitorFormat.speed(snapshot.upload)
                let down = MonitorFormat.speed(snapshot.download)
                let spoken = "\(snapshot.networkState)，上传 \(up)，下载 \(down)"
                return MenuColumn(top: "↑ \(up)", bottom: "↓ \(down)", isNetwork: true, spoken: spoken)
            }
        }
        if item.length != readout.requiredWidth { item.length = readout.requiredWidth }
        let summary = readout.columns.map(\.spoken).joined(separator: "，")
        item.button?.setAccessibilityValue(summary)
        item.button?.toolTip = summary.isEmpty ? "诺娃监视器" : summary
    }

    // 主页约占菜单栏所在屏幕宽度的三分之一，设置页则给分类栏与表格保留原本的操作空间。
    static func popoverContentSize(inSettings: Bool, visibleSize: NSSize?) -> NSSize {
        let preferred = inSettings ? NSSize(width: 470, height: 375) : NSSize(width: 414, height: 460)
        guard let visibleSize else { return preferred }
        let width = inSettings ? preferred.width : min(450, max(280, (visibleSize.width * 0.36).rounded()))
        // visibleFrame 已扣除菜单栏和 Dock，再为浮层的系统边框、阴影与箭头预留间距。
        return NSSize(width: min(width, max(1, visibleSize.width - 28)),
                      height: min(preferred.height, max(1, visibleSize.height - 20)))
    }

    @objc private func togglePopover() {
        guard popover == nil else { closePopover(); return }
        guard let button = item.button, button.window != nil else { return }
        let popover = NSPopover()
        // 系统负责浮层边框、箭头和背景材质，透明宿主让它们作为同一层玻璃绘制。
        popover.appearance = settings.appearance.appKitAppearance
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        self.popover = popover
        // 每次点开菜单栏都创建独立导航，沿用现有的采样器和偏好，从实时读数开始。
        let navigation = DashboardNavigation()
        let dashboard = DashboardView(metrics: metrics, settings: settings, navigation: navigation, isPopover: true) { [weak self] in
            self?.closePopover()
            self?.openWindow()
        }
        let host = NSHostingController(rootView: dashboard)
        popover.contentViewController = host
        // 显示器变更和页面切换都要重新读取锚点所在屏幕，避免外接屏沿用主显示器的尺寸。
        let screenChanges = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .map { _ in () }.prepend(())
        popoverLayout = navigation.$category.map { $0 != nil }.removeDuplicates()
            .combineLatest(screenChanges)
            .sink { [weak button, weak host, weak popover] inSettings, _ in
                let screen = button?.window?.screen ?? NSScreen.main
                let size = Self.popoverContentSize(inSettings: inSettings, visibleSize: screen?.visibleFrame.size)
                host?.preferredContentSize = size
                popover?.contentSize = size
            }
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
        popoverLayout = nil
        popover = nil
    }
}
