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
enum JivaWatchApp {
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

/// 两种窗口共用整窗玻璃和系统标题栏，正文尺寸始终以避开标题栏的布局区域为准。
@MainActor
private class MonitorWindow: NSWindow {
    convenience init<Content: View>(title: String, contentSize: NSSize, minimum: NSSize,
                                    appearance: NSAppearance?, content: Content) {
        let titled: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let fullStyle = titled.union(.fullSizeContentView)
        let frame = NSWindow.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize), styleMask: titled)
        self.init(contentRect: NSWindow.contentRect(forFrameRect: frame, styleMask: fullStyle),
                  styleMask: fullStyle, backing: .buffered, defer: false)
        self.title = title
        self.appearance = appearance
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        isReleasedWhenClosed = false
        isRestorable = false
        isOpaque = false
        backgroundColor = .clear
        minSize = NSWindow.frameRect(forContentRect: NSRect(origin: .zero, size: minimum), styleMask: titled).size

        let surface = NSView(frame: NSRect(origin: .zero, size: frame.size))
        contentView = windowMaterial(containing: surface)
        let host = NSHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(host)
        // 用系统导引排前景，既不遮住交通灯，也不打断标题栏下方的材质。
        let guide = contentLayoutGuide as? NSLayoutGuide ?? surface.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            host.topAnchor.constraint(equalTo: guide.topAnchor),
            host.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])
        center()
    }

    // 复用已存在的窗口，最小化时先恢复，再将正确窗口带到前台。
    func present() {
        if isMiniaturized { deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}

/// 设置是独立窗口，未被文本编辑器或下拉列表消费的 Esc 用来关闭当前设置。
@MainActor
private final class MonitorSettingsWindow: MonitorWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// 一份采样器服务全部入口，关窗时只释放视图和窗口，历史与菜单项继续存活。
@MainActor
private final class MonitorAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let metrics = MetricsStore()
    private let settings = MonitorSettings()
    private let updates = UpdateController()
    private var updateChanges: AnyCancellable?
    private var status: MenuStatus?
    // 两个窗口分别管理，关闭设置不能隐藏仍在使用的监控窗口或结束后台采样。
    private var mainWindow: MonitorWindow?
    private var settingsWindow: MonitorSettingsWindow?
    // 同一个偏好订阅负责已打开的窗口；新建窗口直接取当前值。
    private var appearanceChanges: AnyCancellable?
    // 语言切换只改 AppKit 自有的标题与菜单，窗口内容由 SwiftUI 观察同一语言源自行重算。
    private var languageChanges: AnyCancellable?
    private weak var settingsButton: UpdateSettingsButton?
    private var finishedLaunching = false
    private var pendingOpen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 当前 Apple 事件只在派发时可读；先辨认来源再建立界面，异步回调可能已看不到事件。
        let event = NSAppleEventManager.shared().currentAppleEvent
        let shouldPresent = pendingOpen || Self.isWindowRequest(event)
        // 先确定界面语言，之后创建的菜单、状态项和窗口都直接使用该语言的文案。
        let languages = AppLanguageStore.shared
        installMenu()
        languageChanges = languages.$language.dropFirst().sink { [weak self] _ in self?.applyLanguage() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(systemLocaleChanged), name: NSLocale.currentLocaleDidChangeNotification, object: nil
        )
        appearanceChanges = settings.$appearance.removeDuplicates().sink { [weak self] choice in
            self?.mainWindow?.appearance = choice.appKitAppearance
            self?.settingsWindow?.appearance = choice.appKitAppearance
        }
        // 静默检查只改变齿轮和设置侧栏标记，不弹窗或激活应用。
        updateChanges = updates.$release.map { $0 != nil }.removeDuplicates().sink { [weak self] available in
            self?.settingsButton?.showUpdate(available)
        }
        status = MenuStatus(metrics: metrics, settings: settings, updates: updates,
                            openWindow: { [weak self] in self?.openWindow() },
                            openSettings: { [weak self] in self?.openSettings() })
        // 入睡时暂停，完整唤醒后重新取样；后台维护可让进程运行，不能只依赖定时器停顿检测。
        let workspaceEvents = NSWorkspace.shared.notificationCenter
        workspaceEvents.addObserver(
            self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil
        )
        workspaceEvents.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        metrics.startSampling()
        updates.start()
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

    func applicationDidBecomeActive(_ notification: Notification) {
        settings.refreshLogin()
        AppLanguageStore.shared.refreshSystemLanguage()
    }

    @objc private func systemLocaleChanged(_ notification: Notification) {
        AppLanguageStore.shared.refreshSystemLanguage()
    }

    private func applyLanguage() {
        installMenu()
        mainWindow?.title = L10n.string("app.name")
        settingsWindow?.title = L10n.string("window.settings")
        settingsButton?.showUpdate(updates.release != nil)
    }

    // 两个通知都进入同一个主线程 Store，窗口与菜单栏同步切换采样状态。
    @objc private func willSleep(_ notification: Notification) { metrics.pauseForSleep() }
    @objc private func didWake(_ notification: Notification) { metrics.startSampling() }

    // 只有显式打开监控主窗才切换 Dock 策略，已有窗口继续使用同一份历史。
    @objc private func openWindow() {
        status?.closePopover()
        NSApp.setActivationPolicy(.regular)
        if mainWindow == nil {
            let home = DashboardView(metrics: metrics, settings: settings, updates: updates, isPopover: false) { [weak self] in
                self?.openSettings()
            }
            let window = MonitorWindow(title: L10n.string("app.name"), contentSize: NSSize(width: 590, height: 580),
                                       minimum: NSSize(width: 500, height: 355),
                                       appearance: settings.appearance.appKitAppearance, content: home)
            installSettingsButton(in: window)
            window.delegate = self
            mainWindow = window
        }
        mainWindow?.present()
    }

    // 菜单栏和两个齿轮都复用此窗口；后台调出设置时保留 accessory 身份。
    @objc private func openSettings() {
        status?.closePopover()
        if settingsWindow == nil {
            let window = MonitorSettingsWindow(title: L10n.string("window.settings"), contentSize: NSSize(width: 600, height: 500),
                                               minimum: NSSize(width: 540, height: 285),
                                               appearance: settings.appearance.appKitAppearance,
                                               content: SettingsView(settings: settings, updates: updates))
            window.delegate = self
            settingsWindow = window
        }
        settingsWindow?.present()
    }

    // 把动作放在原生标题栏的右端，窗口拖动、系统按钮和正文安全区域仍由 AppKit 管理。
    private func installSettingsButton(in window: NSWindow) {
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 52, height: 28))
        let button = UpdateSettingsButton(title: "", target: self, action: #selector(openSettings))
        button.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.showUpdate(updates.release != nil)
        settingsButton = button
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
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow {
            settingsWindow = nil
        } else if window === mainWindow {
            status?.closePopover()
            mainWindow = nil
            NSApp.setActivationPolicy(.accessory)
            // 切到后台身份会让 AppKit 交出焦点，待关窗事件结束后再把仍可见的设置窗置前。
            // 用户已最小化或关闭设置时，保留其选择；此处也不能重新拉起监控主窗。
            if let remaining = settingsWindow, remaining.isVisible, !remaining.isMiniaturized {
                DispatchQueue.main.async { [weak self, weak remaining] in
                    guard let self, let remaining, self.mainWindow == nil, self.settingsWindow === remaining,
                          remaining.isVisible, !remaining.isMiniaturized else { return }
                    remaining.present()
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // 纯代码启动没有主菜单资源；切换语言时整组重建，快捷键与动作不变，必须显式安装标准动作以支持窗口键盘操作和正常退出。
    private func installMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        bar.addItem(appItem)
        let appMenu = NSMenu(title: L10n.string("app.name"))
        appMenu.addItem(withTitle: L10n.string("menu.quit_app"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // 阈值和色值都支持键盘编辑；由当前文本框接收标准动作，也能直接粘贴十六进制颜色。
        let editItem = NSMenuItem()
        bar.addItem(editItem)
        let editMenu = NSMenu(title: L10n.string("menu.edit"))
        editMenu.addItem(withTitle: L10n.string("menu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.string("menu.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.string("menu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.string("menu.select_all"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        bar.addItem(windowItem)
        let windowMenu = NSMenu(title: L10n.string("menu.window"))
        windowMenu.addItem(withTitle: L10n.string("menu.open_monitor"), action: #selector(openWindow), keyEquivalent: "0").target = self
        windowMenu.addItem(withTitle: L10n.string("menu.close_window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        NSApp.mainMenu = bar
    }
}
