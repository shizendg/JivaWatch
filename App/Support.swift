// 一次性支持（打赏）的商品目录、本地记账与 StoreKit 2 交易处理。结构沿用 Nova 已上线的实现。
import Combine
import Foundation
import StoreKit

/// 三个档位，声明顺序即界面展示顺序。档位名不含价格：金额与货币一律取 StoreKit 的 displayPrice。
enum SupportTier: String, CaseIterable, Sendable {
    case small
    case medium
    case large

    /// 商品 ID 在 App Store Connect 创建后不可修改或复用，后缀取与价格无关的中性词，调价只改价格档。
    var productID: String { SupportCatalog.productIDPrefix + rawValue }

    init?(productID: String) {
        guard let tier = Self.allCases.first(where: { $0.productID == productID }) else { return nil }
        self = tier
    }

    /// 档位名取应用内语言的文案而非 Product.displayName：后者按系统语言返回，切换应用语言后会中英混杂。
    var localizedName: String {
        switch self {
        case .small: return L10n.string("support.tier_small")
        case .medium: return L10n.string("support.tier_medium")
        case .large: return L10n.string("support.tier_large")
        }
    }
}

/// 本机「支持者」状态：累计次数与已记账的交易 ID。全部只在本机，不上传、不同步。
/// 消耗型商品不跨设备恢复，换机后归零是既定行为，界面在付款前说明。
enum SupportCatalog {
    /// 与 Nova 的 cn.nodejq.nova 同用自有域名前缀。在 App Store Connect 建商品前须再次确认。
    static let productIDPrefix = "cn.nodejq.jivawatch.tip."
    static var tiers: [SupportTier] { SupportTier.allCases }

    enum Key {
        static let tipCount = "support.tip_count"
        static let lastTipAt = "support.last_tip_at"
        static let recordedIDs = "support.recorded_ids"
    }

    /// 去重表只增不删，超过上限从头截断；被截掉的都是早已 finish、不会再投递的旧交易。
    static let maxRecordedIDs = 200
    /// 超过上限只可能是数据损坏，按「从未支持」处理，不把荒谬的数字显示给用户。
    static let maxReasonableCount = 1_000_000

    /// 交易监听与用户点击购买是两条并发路径，读计数、判重、加一、写回必须在同一把锁内完成。
    private static let lock = NSLock()

    enum RecordResult: Equatable {
        case recorded
        case duplicate
        case unknownProduct
    }

    /// 记一次成功的支持，对同一 transactionID 幂等：存量扫描与增量投递可能交付同一笔交易。
    @discardableResult
    static func record(productID: String, transactionID: String, at date: Date = Date(),
                       in defaults: UserDefaults = .standard) -> RecordResult {
        guard tiers.contains(where: { $0.productID == productID }) else { return .unknownProduct }
        lock.lock()
        defer { lock.unlock() }
        var ids = defaults.object(forKey: Key.recordedIDs) as? [String] ?? []
        guard !ids.contains(transactionID) else { return .duplicate }
        ids.append(transactionID)
        if ids.count > maxRecordedIDs { ids.removeFirst(ids.count - maxRecordedIDs) }
        defaults.set(readCount(defaults) + 1, forKey: Key.tipCount)
        defaults.set(date.timeIntervalSince1970, forKey: Key.lastTipAt)
        defaults.set(ids, forKey: Key.recordedIDs)
        return .recorded
    }

    static func tipCount(in defaults: UserDefaults = .standard) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return readCount(defaults)
    }

    private static func readCount(_ defaults: UserDefaults) -> Int {
        guard let value = defaults.object(forKey: Key.tipCount) as? Int,
              value >= 0, value <= maxReasonableCount else { return 0 }
        return value
    }
}

enum SupportTransactionOutcome: Equatable {
    case recorded
    case duplicate
    case unverified
    case unknownProduct
}

/// 记账与 finish() 的唯一入口：增量流、存量快照与点击购买三条路径共用，避免在何时 finish 上分叉。
enum SupportTransactionHandler {
    @discardableResult
    static func handle(_ result: VerificationResult<Transaction>,
                       in defaults: UserDefaults = .standard) async -> SupportTransactionOutcome {
        switch result {
        case .verified(let transaction):
            // 先记账再 finish：反过来一旦记账失败，系统不再投递这笔交易，支持就丢了。
            let outcome: SupportTransactionOutcome
            switch SupportCatalog.record(productID: transaction.productID,
                                         transactionID: String(transaction.id), in: defaults) {
            case .recorded: outcome = .recorded
            case .duplicate: outcome = .duplicate
            case .unknownProduct: outcome = .unknownProduct
            }
            await transaction.finish()
            return outcome
        case .unverified(let transaction, _):
            // 验签失败也要 finish，否则每次启动都会重新投递并反复提示失败。
            await transaction.finish()
            return .unverified
        }
    }
}

/// 发布渠道。GitHub 下载版构建时加 DIRECT_DOWNLOAD 条件：App Store 以外不能使用内购，
/// 因此不显示「支持」分类和打赏次数，也不启动交易监听。
enum Distribution {
    #if DIRECT_DOWNLOAD
    static let offersTips = false
    #else
    static let offersTips = true
    #endif
}

/// 交易监听挂在应用委托上，与窗口生命周期无关：关掉设置窗口后，Ask to Buy 的事后批准仍要记账。
enum SupportTransactionObserver {
    private static var task: Task<Void, Never>?

    static func start() {
        task?.cancel()
        task = Task.detached(priority: .background) {
            // 先处理上次运行未及 finish 的存量交易，再接后续的增量交易。
            for await result in Transaction.unfinished {
                await SupportTransactionHandler.handle(result)
                await MainActor.run { SupportStore.notifyCountChanged() }
            }
            for await result in Transaction.updates {
                await SupportTransactionHandler.handle(result)
                await MainActor.run { SupportStore.notifyCountChanged() }
            }
        }
    }
}

/// 支持页的状态机与 StoreKit 适配层，只发布界面需要的阶段、按目录排序的商品和本机次数。
@MainActor
final class SupportStore: ObservableObject {
    /// awaitingApproval（Ask to Buy）既不是成功也不是失败：当成功会给出没发生的感谢，当失败会让人重买。
    enum Phase: Equatable {
        case loading
        case ready
        case purchasing(productID: String)
        case thanks
        case awaitingApproval
        case failed(Failure)
        case unavailable(Unavailable)
    }

    enum Failure: Equatable {
        case purchaseFailed
        case verificationFailed
    }

    enum Unavailable: Equatable {
        case paymentsDisabled
        case storeUnreachable
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var products: [Product] = []
    @Published private(set) var tipCount: Int

    private let defaults: UserDefaults
    private var storefrontTask: Task<Void, Never>?
    private var countChanges: AnyCancellable?
    private static let countChanged = PassthroughSubject<Void, Never>()

    /// 后台监听补记交易后，已打开的支持页与关于页同步刷新次数。
    static func notifyCountChanged() { countChanged.send() }
    static var countChanges: AnyPublisher<Void, Never> { countChanged.eraseToAnyPublisher() }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tipCount = SupportCatalog.tipCount(in: defaults)
        countChanges = Self.countChanged.sink { [weak self] in
            guard let self else { return }
            self.tipCount = SupportCatalog.tipCount(in: self.defaults)
        }
        // 换 Apple ID 或商店国家/地区后重新拉价格，避免继续显示旧区域的货币。
        storefrontTask = Task { [weak self] in
            for await _ in Storefront.updates { await self?.load() }
        }
    }

    deinit { storefrontTask?.cancel() }

    var isSupporter: Bool { tipCount >= 1 }

    func load() async {
        // 设备禁用内购时打开即说明原因，不让用户点了才失败。
        guard AppStore.canMakePayments else {
            phase = .unavailable(.paymentsDisabled)
            return
        }
        phase = .loading
        do {
            let wanted = SupportCatalog.tiers.map(\.productID)
            let fetched = try await Product.products(for: wanted)
            // 拉取成功但结果为空时不显示空白列表，也不显示占位价格。
            guard !fetched.isEmpty else {
                NSLog("[Support] 未取到商品：%@", wanted.joined(separator: ", "))
                phase = .unavailable(.storeUnreachable)
                return
            }
            products = SupportCatalog.tiers.compactMap { tier in fetched.first { $0.id == tier.productID } }
            phase = .ready
        } catch {
            phase = .unavailable(.storeUnreachable)
        }
    }

    func purchase(_ product: Product) async {
        phase = .purchasing(productID: product.id)
        do {
            switch try await product.purchase() {
            case .success(let verification):
                switch await SupportTransactionHandler.handle(verification, in: defaults) {
                case .recorded, .duplicate:
                    // duplicate 也进感谢态：钱确实付了，只是监听器抢先记了账。
                    tipCount = SupportCatalog.tipCount(in: defaults)
                    Self.notifyCountChanged()
                    phase = .thanks
                case .unverified:
                    phase = .failed(.verificationFailed)
                case .unknownProduct:
                    phase = .failed(.purchaseFailed)
                }
            case .pending:
                phase = .awaitingApproval
            case .userCancelled:
                // 用户主动取消不是错误，静默回到可购买态。
                phase = .ready
            @unknown default:
                phase = .failed(.purchaseFailed)
            }
        } catch {
            phase = .failed(.purchaseFailed)
        }
    }

    func backToList() {
        phase = products.isEmpty ? .loading : .ready
    }
}
