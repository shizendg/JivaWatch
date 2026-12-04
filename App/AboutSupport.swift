// 设置窗口的「关于」与「支持」两个分类，界面与已确认的 HTML 原型 V1.20 一致。
import AppKit
import StoreKit
import SwiftUI

/// 诺娃监视器与 Nova Retro 共用社区，两条地址与 Nova 关于页保持一致，须同步修改。
enum CommunityLinks {
    static let discord = URL(string: "https://discord.gg/mHXajXZzaM")!
    /// QQ 分享链接带签名参数，少一个字符就打不开，整串照抄，不做清理。
    static let qqGroup = URL(string:
        "https://qun.qq.com/universal-share/share?ac=1&authKey=6%2BPt9erE6QOKjvdhF2IysJGiIeNIHPtNWlpvl%2FYlxF8TxuQzWOYYwh7lRRZ2rJoE&busi_data=eyJncm91cENvZGUiOiIxNTMxOTQ1MTAiLCJ0b2tlbiI6Ik9UTzNsUXduSkxaVmtXYUYra0puNm9mYUdxdU1tZnV2VHJmQUxld1FhSHUvbUpLeWtESmdBS3FONUJBYlVTaDgiLCJ1aW4iOiIzODk0NDY1NzUifQ%3D%3D&data=gVOl3qm8cPPq6jT7cQsR0-JFMfYpqKrXxgdB0luqZHevPvbEo7cSP9yVNYvm6LB0P_-CPZ5xA3VpPde9_LmcdQ&svctype=4&tempid=h5_group_info")!
    /// 退款走 Apple 自己的「报告问题」页面。
    static let reportProblem = URL(string: "https://reportaproblem.apple.com")!
}

/// 「支持者」只是一行文字：不分等级、不显示金额，从未支持过时整行不出现。
private struct SupporterRow: View {
    let count: Int

    var body: some View {
        HStack {
            Text(L10n.string("support.supporter")).fontWeight(.semibold)
            Spacer()
            Text(L10n.count("support.supporter_count", count)).foregroundStyle(MonitorPalette.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("support.supporter_a11y", count))
        .accessibilityIdentifier("supporter-row")
    }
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
    @ObservedObject private var language = AppLanguageStore.shared
    @State private var tipCount = SupportCatalog.tipCount()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 62, height: 62)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("app.name")).font(.system(size: 18, weight: .semibold))
                    Text(verbatim: "Nova Monitor").font(.caption).foregroundStyle(MonitorPalette.secondary)
                }
            }
            Text(L10n.string("about.description"))
                .foregroundStyle(MonitorPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                infoRow(L10n.string("about.version"), value: Self.appVersion)
                Divider().overlay(MonitorPalette.rule)
                infoRow(L10n.string("about.data"), value: L10n.string("about.data_value"))
                if tipCount >= 1 {
                    Divider().overlay(MonitorPalette.rule)
                    SupporterRow(count: tipCount).padding(.horizontal, 12).frame(minHeight: 36)
                }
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
        // 每次进入都重读一次，刚在支持页确认过就能看到标记。
        .onAppear { tipCount = SupportCatalog.tipCount() }
        .onReceive(SupportStore.countChanges) { tipCount = SupportCatalog.tipCount() }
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

/// 支持页的语气不是付费墙：不高亮推荐档、不倒计时、不显示支持人数；三条注意事项是付款前必须看到的正文。
@MainActor
struct SupportSettings: View {
    @ObservedObject private var language = AppLanguageStore.shared
    @StateObject private var store = SupportStore()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.isSupporter {
                SupporterRow(count: store.tipCount)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .modifier(CardSurface(fill: MonitorPalette.card))
            }
            Text(L10n.string("support.intro"))
                .foregroundStyle(MonitorPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            phaseSection
                .modifier(CardSurface(fill: MonitorPalette.card))
            VStack(alignment: .leading, spacing: 5) {
                note(L10n.string("support.note_no_unlock"))
                note(L10n.string("support.note_no_restore"))
                Link(destination: CommunityLinks.reportProblem) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(L10n.string("support.note_refund")).underline()
                        Image(systemName: "arrow.up.right").accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("support-refund")
            }
            .font(.caption)
            .foregroundStyle(MonitorPalette.secondary)
        }
        .task { await store.load() }
    }

    private func note(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: "•").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var phaseSection: some View {
        switch store.phase {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.string("support.loading")).foregroundStyle(MonitorPalette.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
        case .ready:
            tierRows(purchasingID: nil)
        case .purchasing(let productID):
            // 购买中只在所点档位显示进度并禁用全部档位，不盖全屏遮罩。
            tierRows(purchasingID: productID)
        case .thanks:
            message(L10n.string("support.thanks"), action: L10n.string("support.back")) { store.backToList() }
        case .awaitingApproval:
            message(L10n.string("support.awaiting_approval"), action: L10n.string("support.back")) { store.backToList() }
        case .failed(.purchaseFailed):
            message(L10n.string("support.failed_purchase"), action: L10n.string("support.back")) { store.backToList() }
        case .failed(.verificationFailed):
            message(L10n.string("support.failed_verification"), action: L10n.string("support.back")) { store.backToList() }
        case .unavailable(.paymentsDisabled):
            message(L10n.string("support.unavailable_payments"), action: nil) {}
        case .unavailable(.storeUnreachable):
            // 拉不到商品时不显示占位价格，也不显示写死的档位名。
            message(L10n.string("support.unavailable_store"), action: L10n.string("support.retry")) {
                Task { await store.load() }
            }
        }
    }

    private func tierRows(purchasingID: String?) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(store.products.enumerated()), id: \.element.id) { index, product in
                if index > 0 { Divider().overlay(MonitorPalette.rule) }
                Button {
                    Task { await store.purchase(product) }
                } label: {
                    HStack {
                        Text(SupportTier(productID: product.id)?.localizedName ?? product.displayName)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.primary)
                        Spacer()
                        if purchasingID == product.id {
                            ProgressView().controlSize(.small)
                        } else {
                            // 金额与货币由商店按当前区域决定，代码里不出现任何价格。
                            Text(product.displayPrice).fontWeight(.semibold).monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(purchasingID != nil)
                .accessibilityIdentifier("support-tier-" + (SupportTier(productID: product.id)?.rawValue ?? product.id))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.string("support.tiers_label"))
    }

    private func message(_ text: String, action: String?, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(text).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("support-message")
            Spacer()
            if let action {
                Button(action, action: perform).controlSize(.small)
                    .accessibilityIdentifier("support-action")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 38)
    }
}
