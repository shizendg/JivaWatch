// 设置窗口的「关于」分类。
import AppKit
import SwiftUI

@MainActor
struct AboutSettings: View {
    private static let releases = URL(string: "https://github.com/shizendg/JivaWatch/releases")!
    private static let discord = URL(string: "https://discord.gg/mHXajXZzaM")!
    private static let qqGroup = "1001778967"
    @ObservedObject private var language = AppLanguageStore.shared
    @State private var copyResult: (id: UUID, succeeded: Bool)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 62, height: 62)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("app.name")).font(.system(size: 18, weight: .semibold))
                    Text(verbatim: "JivaWatch").font(.caption).foregroundStyle(MonitorPalette.secondary)
                }
            }
            Text(L10n.string("about.description"))
                .foregroundStyle(MonitorPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                infoRow(L10n.string("about.version"), value: Self.appVersion)
                Divider().overlay(MonitorPalette.rule)
                infoRow(L10n.string("about.data"), value: L10n.string("about.data_value"))
                Divider().overlay(MonitorPalette.rule)
                HStack {
                    Text(L10n.string("about.distribution"))
                    Spacer()
                    Link(destination: Self.releases) {
                        HStack(spacing: 4) {
                            Text(verbatim: "GitHub Releases")
                            Image(systemName: "arrow.up.right.square").accessibilityHidden(true)
                        }
                    }
                    .accessibilityIdentifier("github-releases")
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
            }
            .modifier(CardSurface(fill: MonitorPalette.card))
            Text(L10n.string("about.feedback"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(MonitorPalette.secondary)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                Link(destination: Self.discord) {
                    HStack {
                        Text(L10n.string("about.discord")).foregroundStyle(Color.primary)
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundStyle(MonitorPalette.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("community-discord")
                Divider().overlay(MonitorPalette.rule)
                qqGroupButton
            }
            .buttonStyle(.plain)
            .modifier(CardSurface(fill: MonitorPalette.card))
            Text(L10n.string("about.community_footer"))
                .font(.caption)
                .foregroundStyle(MonitorPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // 文案和剪贴板共用同一群号。只有主动点按才写入，剪贴板只含数字。
    private var qqGroupButton: some View {
        let title = L10n.format("about.qq_group", Self.qqGroup)
        let feedback = copyResult.map { L10n.string($0.succeeded ? "about.qq_copied" : "about.qq_copy_failed") }
        return Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            copyResult = (UUID(), pasteboard.setString(Self.qqGroup, forType: .string))
        } label: {
            HStack {
                Text(title).monospacedDigit()
                Spacer()
                if let feedback, let copyResult {
                    Text(feedback).font(.caption)
                        .foregroundStyle(copyResult.succeeded ? MonitorPalette.connected : MonitorPalette.warning)
                }
                Image(systemName: copyResult?.succeeded == true ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(copyResult?.succeeded == true ? MonitorPalette.connected : MonitorPalette.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("community-qq")
        .accessibilityLabel(title)
        .accessibilityHint(L10n.string("about.qq_copy"))
        .accessibilityValue(feedback ?? "")
        .help(L10n.string("about.qq_copy"))
        .task(id: copyResult?.id) {
            guard let current = copyResult else { return }
            // 重复点按或离开关于页会取消计时，旧反馈不能覆盖新的结果。
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if copyResult?.id == current.id { copyResult = nil }
        }
    }

    private func infoRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(MonitorPalette.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
