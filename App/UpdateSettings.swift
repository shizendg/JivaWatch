// 原生按钮保留系统的点击与读屏动作，保存面板只向应用授予用户选中的 ZIP 路径。
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// 标题栏和浮层共用标记，避免自动检查改变窗口或抢走键盘焦点。
@MainActor
class UpdateSettingsButton: NSButton {
    private var available = false

    // 切换语言时即使标记没有变化，也要重新生成提示。
    func showUpdate(_ available: Bool) {
        if self.available != available {
            self.available = available
            needsDisplay = true
        }
        let title = L10n.string("open_settings")
        let label = available ? title + L10n.string("status.separator") + L10n.string("updates.badge") : title
        if toolTip != label {
            toolTip = label
            setAccessibilityLabel(label)
        }
    }

    // 直接绘制角标，保持齿轮本身的点击区域和无障碍层级不变。
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard available else { return }
        let dot = NSBezierPath(ovalIn: NSRect(x: bounds.midX + 4, y: bounds.midY + (isFlipped ? -11 : 4),
                                             width: 7, height: 7))
        NSColor.controlAccentColor.setFill()
        dot.fill()
        NSColor.windowBackgroundColor.setStroke()
        dot.lineWidth = 1
        dot.stroke()
    }
}

private extension UpdateProblem {
    // 每次显示时重新翻译，错误详情不含代理主机、凭据或下载地址。
    var message: String {
        switch self {
        case .interval: return L10n.string("updates.bad_interval")
        case .host: return L10n.string("updates.bad_host")
        case .port: return L10n.string("updates.bad_port")
        case .credentials: return L10n.string("updates.bad_auth")
        case .authentication: return L10n.string("updates.authentication_failed")
        case .network: return L10n.string("updates.network_failed")
        case .timeout: return L10n.string("updates.timeout")
        case .rateLimit: return L10n.string("updates.rate_limit")
        case .server(let code): return L10n.format("updates.server_error", String(code))
        case .invalidRelease: return L10n.string("updates.invalid_release")
        case .integrity: return L10n.string("updates.invalid_zip")
        case .save: return L10n.string("updates.save_failed")
        }
    }
}

@MainActor
struct UpdateSettings: View {
    @ObservedObject var updates: UpdateController
    @ObservedObject private var language = AppLanguageStore.shared
    private var customProxy: Bool { updates.preferences.proxyMode == .http }
    private var choosingOrSaving: Bool { updates.status == .choosing || updates.status == .saving }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            schedule
            Text(L10n.string("updates.proxy")).font(.caption.weight(.semibold))
                .foregroundStyle(MonitorPalette.secondary)
                .padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
            proxy
            Text(L10n.string("updates.privacy"))
                .font(.caption)
                .foregroundStyle(MonitorPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L10n.string("updates.check")) { updates.checkNow() }
                    .buttonStyle(.borderedProminent)
                    .disabled(updates.busy)
                    .accessibilityIdentifier("check-updates")
                Spacer()
                Button(L10n.string("updates.restore")) { updates.restoreDefaults() }
                    .accessibilityIdentifier("reset-updates")
            }
            .controlSize(.regular)
            result
        }
        .controlSize(.small)
        .toggleStyle(.switch)
        .disabled(choosingOrSaving)
        // 自动检查属于应用。用户离开更新页时只取消还没有打开保存面板的主动下载。
        .onDisappear { if updates.status == .downloading { updates.cancel() } }
    }

    // 输入框和步进器绑定同一个间隔，编辑中的无效数字不参与计时。
    private var schedule: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $updates.preferences.checkAtLaunch) {
                Text(L10n.string("updates.launch")).fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel(L10n.string("updates.launch"))
            .accessibilityIdentifier("update-at-launch")
            .padding(.horizontal, 12).frame(minHeight: 35)
            Divider().overlay(MonitorPalette.rule)
            HStack(spacing: 8) {
                Text(L10n.string("updates.scheduled")).fontWeight(.semibold)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    // 单词保持完整，法语等较长译文由左侧标题换行。
                    Text(L10n.string("updates.every")).fixedSize()
                    TextField("24", text: $updates.preferences.intervalText)
                        .frame(width: 44)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel(L10n.string("updates.hours"))
                        .accessibilityIdentifier("update-interval")
                    Stepper(L10n.string("updates.hours"), value: Binding(
                        get: { updates.preferences.intervalHours ?? 24 },
                        set: { updates.preferences.intervalText = String($0) }
                    ), in: 1...168)
                    .labelsHidden()
                    .accessibilityIdentifier("update-stepper")
                    Text(L10n.string("updates.hours")).fixedSize()
                }
                .disabled(!updates.preferences.scheduled)
                Toggle(L10n.string("updates.scheduled"), isOn: $updates.preferences.scheduled)
                    .labelsHidden()
                    .accessibilityLabel(L10n.string("updates.scheduled"))
                    .accessibilityIdentifier("update-scheduled")
            }
            .padding(.horizontal, 12).frame(minHeight: 35)
        }
        .modifier(CardSurface(fill: MonitorPalette.card))
    }

    // 禁用的代理字段保留布局，只有自定义 HTTP 代理允许输入服务器和认证信息。
    private var proxy: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.string("updates.mode")).fontWeight(.semibold)
                Spacer()
                Picker(L10n.string("updates.mode"), selection: $updates.preferences.proxyMode) {
                    Text(L10n.string("updates.direct")).tag(UpdateProxyMode.direct)
                    Text(L10n.string("updates.system")).tag(UpdateProxyMode.system)
                    Text(L10n.string("updates.http")).tag(UpdateProxyMode.http)
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("proxy-mode")
            }
            .padding(.horizontal, 12).frame(minHeight: 34)
            Divider().overlay(MonitorPalette.rule)
            HStack(spacing: 6) {
                Text(L10n.string("updates.host"))
                TextField("proxy.example", text: $updates.preferences.proxyHost)
                    .disableAutocorrection(true)
                    .accessibilityLabel(L10n.string("updates.host"))
                    .accessibilityIdentifier("proxy-host")
                Text(L10n.string("updates.port")).padding(.leading, 4)
                TextField("8080", text: $updates.preferences.portText)
                    .frame(width: 58)
                    .accessibilityLabel(L10n.string("updates.port"))
                    .accessibilityIdentifier("proxy-port")
            }
            .disabled(!customProxy)
            .padding(.horizontal, 12).frame(minHeight: 34)
            Divider().overlay(MonitorPalette.rule)
            Toggle(isOn: $updates.preferences.proxyAuth) {
                Text(L10n.string("updates.auth")).fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(!customProxy)
            .accessibilityLabel(L10n.string("updates.auth"))
            .accessibilityIdentifier("proxy-auth")
            .padding(.horizontal, 12).frame(minHeight: 34)
            HStack(spacing: 6) {
                Text(L10n.string("updates.username"))
                TextField("", text: $updates.username)
                    .disableAutocorrection(true)
                    .accessibilityLabel(L10n.string("updates.username"))
                    .accessibilityIdentifier("proxy-username")
                Text(L10n.string("updates.password")).padding(.leading, 4)
                SecureField("", text: $updates.password)
                    .accessibilityLabel(L10n.string("updates.password"))
                    .accessibilityIdentifier("proxy-password")
            }
            .disabled(!customProxy || !updates.preferences.proxyAuth)
            .padding(.horizontal, 12).frame(minHeight: 34)
            .padding(.bottom, 3)
        }
        .modifier(CardSurface(fill: MonitorPalette.card))
    }

    // 检查结果与下载动作保持在同一页，下载失败后仍然可以重试或打开对应的发行说明。
    private var result: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if updates.busy { ProgressView().controlSize(.small) }
                Text(message)
                    .foregroundStyle(messageColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("update-result")
                Spacer(minLength: 0)
                if updates.canCancel {
                    Button(L10n.string("updates.cancel")) { updates.cancel() }
                        .accessibilityIdentifier("cancel-update")
                }
            }
            HStack {
                let release = updates.release
                Link(destination: release?.releaseURL ?? URL(string: "https://github.com/shizendg/JivaWatch/releases")!) {
                    HStack(spacing: 4) {
                        Text(verbatim: release.map { "GitHub · v" + $0.version } ?? "GitHub Releases")
                        Image(systemName: "arrow.up.right.square").accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("update-release")
                Spacer()
                if release != nil {
                    Button(L10n.string("updates.save")) { download() }
                        .buttonStyle(.borderedProminent)
                        .disabled(updates.busy)
                        .accessibilityIdentifier("download-update")
                }
            }
            if let last = updates.lastCheck {
                let date = last.formatted(.dateTime.month().day().hour().minute().locale(language.language.locale))
                Text(L10n.format("updates.last", date))
                    .font(.caption).foregroundStyle(MonitorPalette.secondary)
                    .accessibilityIdentifier("update-last-check")
            }
        }
        .font(.callout)
    }

    private var message: String {
        switch updates.status {
        case .idle:
            if let version = updates.release?.version { return L10n.format("updates.available", version) }
            return L10n.format("updates.installed", updates.currentVersion)
        case .checking: return L10n.string("updates.checking")
        case .current: return L10n.format("updates.current", updates.currentVersion)
        case .downloading: return L10n.string("updates.downloading")
        case .choosing: return L10n.string("updates.verified")
        case .saving: return L10n.string("updates.saving")
        case .saved: return L10n.string("updates.saved")
        case .restored: return L10n.string("updates.restored")
        case .failed(let problem): return problem.message
        }
    }

    private var messageColor: Color {
        switch updates.status {
        case .failed: return MonitorPalette.warning
        case .saved, .current: return MonitorPalette.connected
        default: return .primary
        }
    }

    // 在发起下载的设置窗口中选择目标。关窗、取消或切换页面均不写入默认位置。
    private func download() {
        guard let window = NSApp.keyWindow else { return }
        updates.download { [weak window] name in
            guard let window, window.isVisible else { return nil }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.zip]
            panel.allowsOtherFileTypes = false
            panel.isExtensionHidden = false
            panel.nameFieldStringValue = name
            guard await panel.beginSheetModal(for: window) == .OK else { return nil }
            return panel.url
        }
    }
}
