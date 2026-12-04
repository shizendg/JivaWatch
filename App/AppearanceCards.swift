// SwiftUI 共用偏好绑定，AppKit 的单选按钮保留鼠标、键盘和 VoiceOver 的原生语义。
import AppKit
import SwiftUI

@MainActor
struct AppearanceCards: View {
    @ObservedObject var settings: MonitorSettings
    @ObservedObject private var language = AppLanguageStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.string("appearance.title")).font(.headline)
            AppearanceRadioGroup(selection: $settings.appearance)
                .frame(maxWidth: 340)
                .frame(height: 94)
        }
    }
}

// 两个入口各有一组按钮，共用的 Binding 决定选中项；刷新采样时不用重建焦点或图片。
private struct AppearanceRadioGroup: NSViewRepresentable {
    @Binding var selection: MonitorAppearance

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.spacing = 8
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.radioGroup)
        for mode in [MonitorAppearance.light, .dark, .auto] {
            let button = AppearanceRadioButton(mode: mode)
            button.target = context.coordinator
            button.action = #selector(Coordinator.selectMode(_:))
            row.addArrangedSubview(button)
            button.heightAnchor.constraint(equalTo: row.heightAnchor).isActive = true
        }
        return row
    }

    func updateNSView(_ row: NSStackView, context: Context) {
        context.coordinator.selection = $selection
        // 语言切换时宿主重算，卡片名称和读屏标签换成新语言；按钮本身不重建，焦点保持原位。
        row.setAccessibilityLabel(L10n.string("appearance.title"))
        for case let button as AppearanceRadioButton in row.arrangedSubviews {
            if button.title != button.mode.title {
                button.title = button.mode.title
                button.setAccessibilityLabel(button.mode.title)
                button.needsDisplay = true
            }
            let desired: NSControl.StateValue = button.mode == selection ? .on : .off
            if button.state != desired { button.state = desired }
        }
    }

    // AppKit 的 action 在主线程派发，点图、点字和辅助功能的按下动作都写同一份设置。
    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<MonitorAppearance>
        init(selection: Binding<MonitorAppearance>) { self.selection = selection }

        @objc func selectMode(_ sender: AppearanceRadioButton) {
            selection.wrappedValue = sender.mode
        }
    }
}

// 使用整张卡片作为真正的单选按钮，图形只负责绘制，不额外创建会抢占点击或焦点的子视图。
private final class AppearanceRadioButton: NSButton {
    let mode: MonitorAppearance
    // 系统 radio 单元只跟踪原生圆点与标题，自绘预览需要把整张卡片纳入同一次按下和松开。
    private var trackingCard = false

    init(mode: MonitorAppearance) {
        self.mode = mode
        super.init(frame: .zero)
        setButtonType(.radio)
        title = mode.title
        isBordered = false
        focusRingType = .exterior
        setAccessibilityLabel(mode.title)
        setAccessibilityIdentifier("appearance-" + mode.rawValue)
        // 单独改系统强调色也需要重画已选卡的描边，即使窗口明暗外观保持相同。
        NotificationCenter.default.addObserver(self, selector: #selector(refreshInk),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { state == .on }
    override var state: NSControl.StateValue { didSet { needsDisplay = true } }

    @objc private func refreshInk() { needsDisplay = true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        trackingCard = isEnabled && bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        // 按下后拖出再松开遵循系统按钮的取消语义；真正选择时沿用原生 action 和单选状态更新。
        let releasedInside = trackingCard && isEnabled && bounds.contains(convert(event.locationInWindow, from: nil))
        trackingCard = false
        guard releasedInside else { return }
        performClick(nil)
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        // 左右键在本组循环；交给原生按钮执行点击，读屏、焦点和持久化因此与鼠标操作一致。
        guard event.keyCode == 123 || event.keyCode == 124, let row = superview as? NSStackView,
              let index = row.arrangedSubviews.firstIndex(of: self) else {
            super.keyDown(with: event)
            return
        }
        let count = row.arrangedSubviews.count
        let step = event.keyCode == 123 ? -1 : 1
        if let next = row.arrangedSubviews[(index + step + count) % count] as? AppearanceRadioButton {
            next.performClick(nil)
            window?.makeFirstResponder(next)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let artworkWidth = min(bounds.width - 10, (bounds.height - 27) * 1.58)
        guard artworkWidth > 0 else { return }
        let image = NSRect(x: bounds.midX - artworkWidth / 2, y: 4,
                           width: artworkWidth, height: artworkWidth / 1.58)
        let outline = NSBezierPath(roundedRect: image, xRadius: 7, yRadius: 7)
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        drawDesktop(in: image, dark: mode == .dark)
        if mode == .auto {
            // 完整深色图只露出右半幅，中心的窗口、标题栏与折线能逐像素接上浅色图。
            NSBezierPath(rect: NSRect(x: image.midX, y: image.minY, width: image.width / 2, height: image.height)).addClip()
            drawDesktop(in: image, dark: true)
        }
        NSGraphicsContext.restoreGraphicsState()
        let selected = state == .on
        if selected {
            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(roundedRect: image.insetBy(dx: -1.5, dy: -1.5), xRadius: 8.5, yRadius: 8.5)
            ring.lineWidth = 3
            ring.stroke()
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: selected ? .semibold : .regular),
            .foregroundColor: selected ? NSColor.labelColor : NSColor.secondaryLabelColor
        ]
        let label = mode.title as NSString
        let x = bounds.midX - label.size(withAttributes: attributes).width / 2
        label.draw(at: NSPoint(x: x, y: image.maxY + 6), withAttributes: attributes)
    }

    override func drawFocusRingMask() {
        // 整张卡可通过 Tab 获取焦点；系统焦点环覆盖图和名称，便于与选中态的描边区分。
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
    }

    private func drawDesktop(in rect: NSRect, dark: Bool) {
        // 缩略图始终展示指定外观；标题与选中描边才读取实际窗口的语义色。
        let wallpaper = dark ? [0x243751, 0x344e76, 0x182c4d, 0x486794] : [0xcce5f8, 0x8ebedb, 0x6093bd, 0xa1c3e1]
        let gradient = NSGradient(colors: wallpaper.map(thumbnailColor), atLocations: [0.18, 0.52, 0.53, 0.90], colorSpace: .sRGB)
        gradient?.draw(in: rect, angle: 55)

        let panel = NSRect(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.18,
                           width: rect.width * 0.76, height: rect.height * 0.68)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: panel, xRadius: 4, yRadius: 4).addClip()
        thumbnailColor(dark ? 0x202939 : 0xfbfcff).setFill()
        panel.fill()
        thumbnailColor(dark ? 0x364154 : 0xe9eff8).setFill()
        NSRect(x: panel.minX, y: panel.minY, width: panel.width, height: panel.height * 0.28).fill()
        thumbnailColor(dark ? 0x92a2bb : 0xa2b2c6).setFill()
        NSBezierPath(ovalIn: NSRect(x: panel.minX + panel.width * 0.09 - 1.2,
                                     y: panel.minY + panel.height * 0.14 - 1.2, width: 2.4, height: 2.4)).fill()

        // 卡片上的固定折线采用归一化坐标，缩放或裁半时不消耗实时监控的历史样本。
        let line = NSBezierPath()
        for (index, point) in Self.trace.enumerated() {
            let position = NSPoint(x: rect.minX + (0.19 + 0.62 * point.x) * rect.width,
                                   y: rect.minY + (0.45 + 0.29 * point.y) * rect.height)
            if index == 0 { line.move(to: position) } else { line.line(to: position) }
        }
        thumbnailColor(dark ? 0x64dacc : 0x157ba0).setStroke()
        line.lineWidth = max(1, rect.width * 0.022)
        line.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static let trace: [CGPoint] = [
        .init(x: 0, y: 0.68), .init(x: 0.15, y: 0.68), .init(x: 0.25, y: 0.34), .init(x: 0.39, y: 0.64),
        .init(x: 0.49, y: 0.04), .init(x: 0.63, y: 0.64), .init(x: 0.75, y: 0.43), .init(x: 0.85, y: 0.58), .init(x: 1, y: 0.18)
    ]

    // 原型的角色色为 sRGB，按相同色域还原，避免明暗两半依赖外部图片或屏幕色彩配置。
    private func thumbnailColor(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}
