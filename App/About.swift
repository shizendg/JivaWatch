// 设置窗口的「关于」分类。
import AppKit
import SwiftUI

/// 机娃监控与 Nova Retro 共用社区，两条地址与 Nova 关于页保持一致，须同步修改。
enum CommunityLinks {
    static let discord = URL(string: "https://discord.gg/mHXajXZzaM")!
    /// QQ 分享链接带签名参数，少一个字符就打不开，整串照抄，不做清理。
    static let qqGroup = URL(string:
        "https://qun.qq.com/universal-share/share?ac=1&authKey=6%2BPt9erE6QOKjvdhF2IysJGiIeNIHPtNWlpvl%2FYlxF8TxuQzWOYYwh7lRRZ2rJoE&busi_data=eyJncm91cENvZGUiOiIxNTMxOTQ1MTAiLCJ0b2tlbiI6Ik9UTzNsUXduSkxaVmtXYUYra0puNm9mYUdxdU1tZnV2VHJmQUxld1FhSHUvbUpLeWtESmdBS3FONUJBYlVTaDgiLCJ1aW4iOiIzODk0NDY1NzUifQ%3D%3D&data=gVOl3qm8cPPq6jT7cQsR0-JFMfYpqKrXxgdB0luqZHevPvbEo7cSP9yVNYvm6LB0P_-CPZ5xA3VpPde9_LmcdQ&svctype=4&tempid=h5_group_info")!
}

/// 外链统一用 Link，系统负责在默认浏览器中打开；行尾箭头说明会离开应用。
private struct ExternalLinkRow: View {
    let title: String
    let url: URL
    let identifier: String

    var body: some View {
        Link(destination: url) {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: "arrow.up.right.square").foregroundStyle(MonitorPalette.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .accessibilityIdentifier(identifier)
    }
}

@MainActor
struct AboutSettings: View {
    private static let releases = URL(string: "https://github.com/shizendg/JivaWatch/releases")!
    @ObservedObject private var language = AppLanguageStore.shared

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
                ExternalLinkRow(title: L10n.string("about.discord"), url: CommunityLinks.discord, identifier: "community-discord")
                Divider().overlay(MonitorPalette.rule)
                ExternalLinkRow(title: L10n.string("about.qq_group"), url: CommunityLinks.qqGroup, identifier: "community-qq")
            }
            .modifier(CardSurface(fill: MonitorPalette.card))
            Text(L10n.string("about.community_footer"))
                .font(.caption)
                .foregroundStyle(MonitorPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
