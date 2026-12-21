// 保留系统状态按钮的点按、键盘和辅助功能，浮层内容与主窗口共用同一份 SwiftUI 视图。
import AppKit
import SwiftUI
// 状态项跟随采样和偏好刷新，关闭详情不会中断后台采样。
import Combine

/// 菜单栏只用到四种字号和字重。带等宽数字特性的系统字体创建开销不小，每秒重绘两次时复用同一批实例。
@MainActor
private enum ReadoutFont {
    private static var cache: [String: NSFont] = [:]

    static func font(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let key = "\(size)-\(weight.rawValue)"
        if let font = cache[key] { return font }
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        cache[key] = font
        return font
    }
}

/// 保留两行显示文本和完整的语音描述，紧凑标签仍可通过悬停与 VoiceOver 读懂。
private struct MenuColumn: Equatable {
    let top: String
    let bottom: String
    let isNetwork: Bool
    let spoken: String
    // 把颜色放进列的比较值，读数没变时修改提醒色也会触发重绘。
    var alertInk: NSColor? = nil
    // 拉丁字母语言的热状态词较长，按该语言最长的等级名放宽这一列，读数不被压扁。
    var minimumWidth: CGFloat = 34

    // 列宽同时决定文字中心和分隔线的位置，首尾收边时仍按完整的列排列。
    var width: CGFloat { isNetwork ? 68 : minimumWidth }
    // 网速靠左，起始箭头前只有少量空隙，末尾则可从单位之后收回更多空间。
    var leadingTrim: CGFloat { isNetwork ? 2 : 4 }
    var trailingTrim: CGFloat { isNetwork ? 11 : 4 }

    // 数值在上便于横向扫读，下方短标签与辅助功能使用的中文名称可分别表达。
    static func metric(_ label: String, value: String, spokenName: String, alertInk: NSColor?,
                       minimumWidth: CGFloat = 34) -> Self {
        let spoken = L10n.format(alertInk == nil ? "status.spoken_metric" : "status.spoken_metric_alert", spokenName, value)
        return Self(top: value, bottom: label, isNetwork: false, spoken: spoken, alertInk: alertInk,
                    minimumWidth: minimumWidth)
    }

    /// 与 StatusReadout 绘制时用相同字体测量；只随语言变化，不随当前读数变化，列宽因此保持稳定。
    /// 结果按标签缓存：标签随语言变化，切换语言后自然重新测量。
    @MainActor private static var thermalWidths: [String: CGFloat] = [:]

    @MainActor static func thermalWidth(label: String) -> CGFloat {
        if let cached = thermalWidths[label] { return cached }
        let top = ReadoutFont.font(size: 10.5, weight: .semibold)
        let bottom = ReadoutFont.font(size: 7, weight: .medium)
        // 只按四个正式等级定宽；系统未来新增等级时显示的「未知」很少出现，超宽时由绘制逻辑等比缩放。
        let widest = ThermalLevel.allCases.map(\.title)
            .map { ($0 as NSString).size(withAttributes: [.font: top]).width }
            .max() ?? 0
        let labelWidth = (label as NSString).size(withAttributes: [.font: bottom]).width
        let width = max(34, ceil(max(widest, labelWidth)) + 6)
        thermalWidths[label] = width
        return width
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
            .font: ReadoutFont.font(size: size, weight: weight),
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
    // 只在浮层可见时跟踪显示器尺寸，关闭时解除订阅，避免旧宿主继续参与布局。
    private var popoverLayout: AnyCancellable?
    private var escapeMonitor: Any?
    private let metrics: MetricsStore
    private let settings: MonitorSettings
    private let openWindow: () -> Void
    private let openSettings: () -> Void
    private var subscriptions = Set<AnyCancellable>()

    init(metrics: MetricsStore, settings: MonitorSettings,
         openWindow: @escaping () -> Void, openSettings: @escaping () -> Void) {
        self.metrics = metrics
        self.settings = settings
        self.openWindow = openWindow
        self.openSettings = openSettings
        super.init()
        if let button = item.button {
            button.target = self
            // 保留状态按钮自己的键盘激活与 AXPress，只有辅助点按才进入原生菜单跟踪。
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.action = #selector(statusButtonPressed)
            readout.frame = button.bounds
            readout.autoresizingMask = [.width, .height]
            readout.setAccessibilityElement(false)
            button.addSubview(readout)
        }
        applyLanguage()
        refresh()
        // 语言切换后立即重排菜单栏读数并更新读屏说明，不必等下一次采样。
        AppLanguageStore.shared.$language.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.applyLanguage()
            self?.refresh()
        }.store(in: &subscriptions)
        // objectWillChange 先于赋值发出，延后到主队列再读取整组选项可拿到最终状态。
        settings.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.refresh()
        }.store(in: &subscriptions)
        metrics.$snapshot.sink { [weak self] snapshot in
            guard let self, self.item.isVisible else { return }
            self.updateReadout(snapshot)
        }.store(in: &subscriptions)
        // 只改浮层本身，状态按钮和快捷菜单继续继承系统菜单栏的外观。
        settings.$appearance.removeDuplicates().sink { [weak self] choice in
            self?.popover?.appearance = choice.appKitAppearance
        }.store(in: &subscriptions)
    }

    private func applyLanguage() {
        guard let button = item.button else { return }
        button.setAccessibilityHelp(L10n.string("status.help"))
        button.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: L10n.string("status.show_menu"), target: self, selector: #selector(showContextMenu))
        ])
        button.setAccessibilityLabel(L10n.string("app.name"))
    }

    private func refresh() {
        if !settings.menuVisible { closePopover() }
        if item.isVisible != settings.menuVisible { item.isVisible = settings.menuVisible }
        if item.isVisible { updateReadout(metrics.snapshot) }
    }

    private func updateReadout(_ snapshot: MonitorSnapshot) {
        // 把需要逐行读取的网速放在末尾，其他数值横向对齐。设置仍按原有标识保存。
        let displayOrder: [MenuMetric] = [.cpu, .memory, .disk, .thermal, .network]
        let thermalLabel = L10n.string("bar.thermal")
        readout.columns = displayOrder.filter(settings.enabled).map { metric in
            let alertInk = settings.isHigh(metric, snapshot: snapshot) ? settings.color(for: metric) : nil
            switch metric {
            case .cpu:
                return .metric(L10n.string("bar.cpu"), value: MonitorFormat.percent(snapshot.usagePercent(for: metric)),
                               spokenName: L10n.string("metric.cpu"), alertInk: alertInk)
            case .memory:
                return .metric(L10n.string("bar.memory"), value: MonitorFormat.percent(snapshot.usagePercent(for: metric)),
                               spokenName: L10n.string("metric.memory"), alertInk: alertInk)
            case .disk:
                return .metric(L10n.string("bar.disk"), value: MonitorFormat.percent(snapshot.usagePercent(for: metric)),
                               spokenName: L10n.string("metric.disk"), alertInk: alertInk)
            case .thermal:
                return .metric(thermalLabel, value: snapshot.thermal.title, spokenName: L10n.string("metric.thermal"),
                               alertInk: alertInk, minimumWidth: MenuColumn.thermalWidth(label: thermalLabel))
            case .network:
                let up = MonitorFormat.speed(snapshot.upload)
                let down = MonitorFormat.speed(snapshot.download)
                let spoken = L10n.format("status.spoken_network", snapshot.networkState.title, up, down)
                return MenuColumn(top: "↑ \(up)", bottom: "↓ \(down)", isNetwork: true, spoken: spoken)
            }
        }
        if item.length != readout.requiredWidth { item.length = readout.requiredWidth }
        let summary = readout.columns.map(\.spoken).joined(separator: L10n.string("status.separator"))
        // 读数不变时不重设辅助功能值和悬停提示，避免每秒触发一次无效的通知与提示区域更新。
        guard let button = item.button else { return }
        let tip = summary.isEmpty ? L10n.string("app.name") : summary
        if button.accessibilityValue() as? String != summary { button.setAccessibilityValue(summary) }
        if button.toolTip != tip { button.toolTip = tip }
    }

    // 直接使用原生事件类型区分辅助点按，键盘或读屏触发按钮时仍执行默认的速览动作。
    @objc private func statusButtonPressed() {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp ||
            (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    // 临时弹出 NSMenu，让 AppKit 负责键盘选择和菜单关停，下一次左键仍可直接查看读数。
    @discardableResult
    @objc private func showContextMenu() -> Bool {
        guard let button = item.button, button.window != nil else { return false }
        closePopover()
        let menu = NSMenu(title: L10n.string("app.name"))
        let open = menu.addItem(withTitle: L10n.string("status.open"), action: #selector(openMainWindow), keyEquivalent: "")
        open.target = self
        open.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        let preferences = menu.addItem(withTitle: L10n.string("status.settings"), action: #selector(openSettingsWindow), keyEquivalent: "")
        preferences.target = self
        preferences.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: L10n.string("status.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)

        // popUp 采用阅读方向的起始边作为锚点，折算到状态项右下角，在纯图标模式也保持右沿对齐。
        let x = button.bounds.maxX - (button.userInterfaceLayoutDirection == .rightToLeft ? 0 : menu.size.width)
        let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: button)
        return true
    }

    @objc private func openMainWindow() { openWindow() }

    // 从浮层齿轮或快捷菜单进入设置都走同一入口，先释放浮层再把键盘焦点交给独立窗口。
    @objc private func openSettingsWindow() {
        closePopover()
        openSettings()
    }

    // 主页约占菜单栏所在屏幕宽度的三分之一，系统边框、阴影和箭头另留出空间。
    private static func popoverContentSize(visibleSize: NSSize?) -> NSSize {
        let preferred = NSSize(width: 414, height: 460)
        guard let visibleSize else { return preferred }
        let width = min(450, max(280, (visibleSize.width * 0.36).rounded()))
        // visibleFrame 已扣除菜单栏和 Dock，再为浮层的系统边框、阴影与箭头预留间距。
        return NSSize(width: min(width, max(1, visibleSize.width - 28)),
                      height: min(preferred.height, max(1, visibleSize.height - 20)))
    }

    private func togglePopover() {
        guard popover == nil else { closePopover(); return }
        guard let button = item.button, button.window != nil else { return }
        let popover = NSPopover()
        // 系统负责浮层边框、箭头和背景材质，透明宿主让它们作为同一层玻璃绘制。
        popover.appearance = settings.appearance.appKitAppearance
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        self.popover = popover
        // 菜单栏与主窗口读取同一份采样历史，打开浮层只创建展示读数的视图。
        let dashboard = DashboardView(metrics: metrics, settings: settings, isPopover: true) { [weak self] in
            self?.openSettingsWindow()
        }
        let host = NSHostingController(rootView: dashboard)
        popover.contentViewController = host
        // 先按锚点所在屏幕定尺寸，显示器热插拔后再按当前可用空间更新。
        popoverLayout = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .map { _ in () }.prepend(())
            .sink { [weak button, weak host, weak popover] _ in
                let screen = button?.window?.screen ?? NSScreen.main
                let size = Self.popoverContentSize(visibleSize: screen?.visibleFrame.size)
                host?.preferredContentSize = size
                popover?.contentSize = size
            }
        // 只有用户按下状态按钮才接管键盘；进程仍是后台策略，登录启动时不会执行这条路径。
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard popover.isShown else { closePopover(); return }
        if let window = host.view.window {
            window.makeKey()
            // 鼠标展开浮层是为了看读数，把首个控件的选择留给 Tab；键盘或读屏激活仍沿用系统初始焦点。
            if NSApp.currentEvent?.type == .leftMouseUp { window.makeFirstResponder(nil) }
        }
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
