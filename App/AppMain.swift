// AppKit 接管菜单栏应用的激活策略，SwiftUI 只在真正打开的窗口或浮层中创建视图。
import AppKit
import SwiftUI
// 以发布的新值同步窗口外观，正在显示的设置页可以保留焦点和滚动位置。
import Combine
// 打开、登录和恢复标记是系统公开的 Apple 事件，无需向其他应用发送自动化请求。
import CoreServices

/// 登录项从后台身份起步，手动打开之前不会短暂拥有 Dock 图标。
@main
@MainActor
enum NovaMonitorApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = MonitorAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        // NSApplication 对代理是弱引用，必须让它覆盖整个事件循环的生命周期。
        withExtendedLifetime(delegate) { app.run() }
    }
}

/// 只把内容放在一层系统材质里，文字、图表和控件仍作为正常的不透明前景绘制。
@MainActor
func windowMaterial(containing content: NSView) -> NSView {
    if #available(macOS 26.0, *) {
        // contentView 由系统玻璃负责布局和合成，保留系统的着色、透明度与辅助功能响应。
        let glass = NSGlassEffectView(frame: content.frame)
        glass.style = .regular
        glass.cornerRadius = 0
        glass.contentView = content
        return glass
    }
    // 早期系统用窗口背景材质混合桌面；自动调整子视图大小，让旧版也能随窗口缩放。
    let material = NSVisualEffectView(frame: content.frame)
    material.material = .windowBackground
    material.blendingMode = .behindWindow
    content.frame = material.bounds
    content.autoresizingMask = [.width, .height]
    material.addSubview(content)
    return material
}

/// 一份采样器服务全部入口，关窗时只释放视图和窗口，历史与菜单项继续存活。
@MainActor
private final class MonitorAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let metrics = MetricsStore()
    private let settings = MonitorSettings()
    private var status: MenuStatus?
    private var mainWindow: NSWindowController?
    // 主窗口保留自己的导航，浮层切换分类时只会同步实际偏好。
    private let windowNavigation = DashboardNavigation()
    private var titlebarChanges: AnyCancellable?
    // 独立保留订阅，关窗时仍可从浮层修改偏好，下次开窗直接使用新值。
    private var appearanceChanges: AnyCancellable?
    private var finishedLaunching = false
    private var pendingOpen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 当前 Apple 事件只在派发时可读；先辨认来源再建立界面，异步回调可能已看不到事件。
        let event = NSAppleEventManager.shared().currentAppleEvent
        let shouldPresent = pendingOpen || Self.isWindowRequest(event)
        installMenu()
        appearanceChanges = settings.$appearance.removeDuplicates().sink { [weak self] choice in
            self?.mainWindow?.window?.appearance = choice.appKitAppearance
        }
        status = MenuStatus(metrics: metrics, settings: settings) { [weak self] in self?.openWindow() }
        // 入睡时暂停，完整唤醒后重新取样；后台维护可让进程运行，不能只依赖定时器停顿检测。
        let workspaceEvents = NSWorkspace.shared.notificationCenter
        workspaceEvents.addObserver(
            self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil
        )
        workspaceEvents.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        metrics.startSampling()
        finishedLaunching = true
        if shouldPresent { openWindow() }
    }

    // 明确收到打开应用的请求才开窗；服务启动、登录、恢复或直接拉起的无事件进程均安静驻留。
    private static func isWindowRequest(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication) || event.eventID == AEEventID(kAEReopenApplication)
        else { return false }
        let context = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        for key in [AEKeyword(keyAELaunchedAsLogInItem), AEKeyword(keyAELaunchedAsServiceItem)] {
            // 启动原因常在属性数据中以枚举传递；直接提供同名标记的事件也应保持安静。
            if context == key || isMarked(event.paramDescriptor(forKeyword: key))
                || isMarked(event.attributeDescriptor(forKeyword: key)) { return false }
        }
        return !isMarked(event.paramDescriptor(forKeyword: AEKeyword(keyAERestoreAppState)))
    }

    private static func isMarked(_ value: NSAppleEventDescriptor?) -> Bool {
        guard let value else { return false }
        // 布尔假和枚举“No”均可明确取消标记，其他已经出现的标记保守按后台来源处理。
        switch value.descriptorType {
        case DescType(typeBoolean): return value.booleanValue
        case DescType(typeFalse): return false
        case DescType(typeEnumerated): return value.enumCodeValue != OSType(kAENo)
        default: return true
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        Self.isWindowRequest(NSAppleEventManager.shared().currentAppleEvent)
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        guard Self.isWindowRequest(NSAppleEventManager.shared().currentAppleEvent) else { return false }
        requestWindow()
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // AppKit 已把访达或 Spotlight 的再次打开路由到本方法，即使菜单项隐藏也可找回窗口。
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event == nil || Self.isWindowRequest(event) { requestWindow() }
        return false
    }

    private func requestWindow() {
        if finishedLaunching { openWindow() } else { pendingOpen = true }
    }

    func applicationDidBecomeActive(_ notification: Notification) { settings.refreshLogin() }

    // 两个通知都进入同一个主线程 Store，窗口与菜单栏同步切换采样状态。
    @objc private func willSleep(_ notification: Notification) { metrics.pauseForSleep() }
    @objc private func didWake(_ notification: Notification) { metrics.startSampling() }

    // 共用一个窗口；从浮层、访达或 Dock 打开都能将最小化的窗口恢复到前台。
    @objc private func openWindow() {
        status?.closePopover()
        NSApp.setActivationPolicy(.regular)
        // 从访达、程序坞或浮层显式打开都从主页继续采样，包括已经位于设置页的窗口。
        windowNavigation.category = nil
        if mainWindow == nil {
            let view = DashboardView(metrics: metrics, settings: settings, navigation: windowNavigation, isPopover: false) { [weak self] in
                self?.openWindow()
            }
            // 先由系统把原有正文尺寸换算成整窗尺寸，材质延伸后仍为读数保留相同的首屏空间。
            let titledStyle: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
            let fullStyle = titledStyle.union(.fullSizeContentView)
            let initialFrame = NSWindow.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 590, height: 490),
                                                  styleMask: titledStyle)
            let window = NSWindow(contentRect: NSWindow.contentRect(forFrameRect: initialFrame, styleMask: fullStyle),
                                  styleMask: fullStyle, backing: .buffered, defer: false)
            window.title = "诺娃监视器"
            // 由同一层玻璃绘制标题和正文的底色，标题文字、交通灯和拖动区仍由 AppKit 管理。
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            // 仅覆盖监控窗口的外观；自动模式继承系统变化，状态项继续由菜单栏决定外观。
            window.appearance = settings.appearance.appKitAppearance
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            // 让系统材质取样到窗后内容，固定的窗口底色会挡住玻璃效果。
            window.isOpaque = false
            window.backgroundColor = .clear
            let surface = NSView(frame: NSRect(origin: .zero, size: initialFrame.size))
            window.contentView = windowMaterial(containing: surface)
            // 只将前景限制在未被标题栏遮住的区域。导引会随全屏和缩放更新，避免硬编码顶部间距。
            let guide = window.contentLayoutGuide as? NSLayoutGuide ?? surface.safeAreaLayoutGuide
            let host = NSHostingView(rootView: view)
            host.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
                host.topAnchor.constraint(equalTo: guide.topAnchor),
                host.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
            ])
            // 直接限制原生窗口外框，交互缩放时才能守住 500 × 355 点的正文空间。
            window.minSize = NSWindow.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 500, height: 355),
                                                styleMask: titledStyle).size
            installTitlebarNavigation(in: window)
            window.center()
            window.delegate = self
            mainWindow = NSWindowController(window: window)
        }
        guard let window = mainWindow?.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    // 把动作放在原生标题栏的右端，窗口拖动、系统按钮和正文安全区域仍由 AppKit 管理。
    private func installTitlebarNavigation(in window: NSWindow) {
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 52, height: 28))
        let button = NSButton(title: "", target: self, action: #selector(toggleWindowSettings))
        button.isBordered = false
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setAccessibilityIdentifier("window-navigation")
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            button.heightAnchor.constraint(equalToConstant: 26)
        ])
        accessory.view = container
        window.addTitlebarAccessoryViewController(accessory)
        // 同一按钮在返回后仍能接收键盘焦点；只有进入或离开设置时才更新图标与读屏名称。
        titlebarChanges = windowNavigation.$category.map { $0 != nil }.removeDuplicates().sink { [weak window, weak button, weak container] inSettings in
            guard let window, let button, let container else { return }
            // 在原生标题内标明设置页，读屏可区分页面，同时保持标题栏原有的单行高度。
            window.title = inSettings ? "诺娃监视器 · 设置" : "诺娃监视器"
            button.title = inSettings ? "主页" : ""
            button.image = NSImage(systemSymbolName: inSettings ? "chevron.backward" : "gearshape",
                                   accessibilityDescription: nil)
            button.imagePosition = inSettings ? .imageLeading : .imageOnly
            let actionName = inSettings ? "返回主页" : "打开设置"
            button.setAccessibilityLabel(actionName)
            button.toolTip = actionName
            container.setFrameSize(NSSize(width: inSettings ? 77 : 52, height: container.frame.height))
        }
    }

    @objc private func toggleWindowSettings() {
        windowNavigation.category = windowNavigation.category == nil ? .general : nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow?.window else { return }
        status?.closePopover()
        titlebarChanges = nil
        mainWindow = nil
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // 纯代码启动没有主菜单资源，必须显式安装标准动作以支持窗口键盘操作和正常退出。
    private func installMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        bar.addItem(appItem)
        let appMenu = NSMenu(title: "诺娃监视器")
        appMenu.addItem(withTitle: "退出诺娃监视器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // 阈值和色值都支持键盘编辑；由当前文本框接收标准动作，也能直接粘贴十六进制颜色。
        let editItem = NSMenuItem()
        bar.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        bar.addItem(windowItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "打开监控窗口", action: #selector(openWindow), keyEquivalent: "0").target = self
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        NSApp.mainMenu = bar
    }
}
