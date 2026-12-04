// 应用内语言选择、持久化与显式资源包解析。语言范围、系统语言映射和缺词回退与 Nova 保持一致。
import Combine
import Foundation

/// 诺娃监视器支持的界面语言；rawValue 同时是持久化值与资源目录名。
///
/// 顺序即设置里的展示顺序，且只追加不重排：rawValue 落在 UserDefaults 里，改动会让已选语言失效。
enum AppLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"
    case japanese = "ja"
    case spanish = "es"
    case brazilianPortuguese = "pt-BR"
    case korean = "ko"
    case french = "fr"
    case german = "de"

    var id: String { rawValue }

    /// 语言选择器固定使用各语言的自称，切换界面语言后用户仍能认出自己的语言。
    var localizedName: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        case .japanese: return "日本語"
        case .spanish: return "Español"
        case .brazilianPortuguese: return "Português (Brasil)"
        case .korean: return "한국어"
        case .french: return "Français"
        case .german: return "Deutsch"
        }
    }

    /// 两种中文与英文缺词时直接落到简体；其余语言先落英文，对非中文用户比简体中文更可读。
    var fallsBackThroughEnglish: Bool {
        switch self {
        case .simplifiedChinese, .traditionalChinese, .english: return false
        default: return true
        }
    }

    /// 将系统首选语言映射到已支持的资源；不支持的语言与裸 zh 均回退英文。
    static func resolveSystemLanguage(_ identifier: String?) -> AppLanguage {
        guard let identifier else { return .english }
        let normalized = identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        func matches(_ prefixes: String...) -> Bool {
            prefixes.contains { normalized == $0 || normalized.hasPrefix($0 + "-") }
        }
        if matches("zh-hant", "zh-tw", "zh-hk", "zh-mo") { return .traditionalChinese }
        if matches("zh-hans", "zh-cn", "zh-sg") { return .simplifiedChinese }
        if matches("en") { return .english }
        if matches("ja") { return .japanese }
        if matches("ko") { return .korean }
        // pt-PT 必须先于裸 pt 判定：只维护巴西葡语，欧洲葡语用户看英文比看用词不同的 pt-BR 更好。
        if matches("pt-pt") { return .english }
        if matches("pt-br") || normalized == "pt" { return .brazilianPortuguese }
        if normalized.hasPrefix("pt-") { return .english }
        // 西、法、德各只维护一份跨地区资源，地区差异只体现在商店元数据。
        if matches("es") { return .spanish }
        if matches("fr") { return .french }
        if matches("de") { return .german }
        return .english
    }

    var locale: Locale { Locale(identifier: rawValue) }
}

/// 全应用唯一的语言选择源；只持久化用户的选择，未选择时由系统首选语言派生并随系统变化。
@MainActor
final class AppLanguageStore: ObservableObject {
    static let shared = AppLanguageStore()
    static let defaultsKey = "app.language"

    /// 当前生效的语言。AppKit 表面订阅它刷新标题，SwiftUI 视图观察本对象后重算正文。
    @Published private(set) var language: AppLanguage

    private let defaults: UserDefaults
    private let preferredLanguages: () -> [String]
    private var isAutomatic: Bool

    init(defaults: UserDefaults = .standard,
         preferredLanguages: @escaping () -> [String] = { Locale.preferredLanguages }) {
        self.defaults = defaults
        self.preferredLanguages = preferredLanguages
        let stored = defaults.string(forKey: Self.defaultsKey)
        let persisted = stored.flatMap(AppLanguage.init(rawValue:))
        isAutomatic = persisted == nil
        language = persisted ?? AppLanguage.resolveSystemLanguage(preferredLanguages().first)
        // 非法值不写回，保持「未选择」，下次仍按系统语言解析。
        if stored != nil && persisted == nil { defaults.removeObject(forKey: Self.defaultsKey) }
        L10n.activate(language)
    }

    /// 自动态下即使点选当前显示语言，也要落盘并从此不再随系统变化。
    func select(_ choice: AppLanguage) {
        guard choice != language || isAutomatic else { return }
        defaults.set(choice.rawValue, forKey: Self.defaultsKey)
        isAutomatic = false
        apply(choice)
    }

    /// 系统首选语言变化时只影响从未手动选择过语言的用户。
    func refreshSystemLanguage() {
        guard isAutomatic else { return }
        let resolved = AppLanguage.resolveSystemLanguage(preferredLanguages().first)
        if resolved != language { apply(resolved) }
    }

    // 先切换解析器再发布，订阅者在回调里读到的就是新语言的文案。
    private func apply(_ next: AppLanguage) {
        L10n.activate(next)
        language = next
    }
}

/// 所有用户可见文案的唯一解析入口：显式选择语言子资源包，按 Nova 的回退链补齐缺词。
enum L10n {
    private static let lock = NSLock()
    private static var activeLanguage = AppLanguage.simplifiedChinese
    private static var bundles: [String: Bundle] = [:]
    private static var reportedMissingKeys = Set<String>()

    static func activate(_ language: AppLanguage) {
        lock.lock()
        activeLanguage = language
        lock.unlock()
    }

    static var language: AppLanguage {
        lock.lock()
        defer { lock.unlock() }
        return activeLanguage
    }

    /// 数字、时间等格式与界面语言一致，不跟随设备的其他区域设置。
    static var locale: Locale { language.locale }

    static func string(_ key: String) -> String { string(key, language: language) }

    /// 用目标语言的 Locale 格式化参数；位置参数 %1$@ 让各语言自行安排语序。
    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        let current = language
        return String(format: string(key, language: current), locale: current.locale, arguments: arguments)
    }

    /// 只有本语言自带单数句式时才使用，避免回退到英文的 "once" 混入其他语言。
    static func count(_ key: String, _ value: Int) -> String {
        let current = language
        if value == 1, let one = lookup(key + "_one", language: current) { return one }
        return String(format: string(key, language: current), locale: current.locale, value)
    }

    /// 回退链：目标 →（英文）→ 简体中文 → key。缺词只记一次日志，调试构建直接断言暴露。
    static func string(_ key: String, language: AppLanguage) -> String {
        if let value = lookup(key, language: language) { return value }
        if language.fallsBackThroughEnglish, let english = lookup(key, language: .english) { return english }
        if language != .simplifiedChinese, let fallback = lookup(key, language: .simplifiedChinese) { return fallback }
        lock.lock()
        let firstReport = reportedMissingKeys.insert(key).inserted
        lock.unlock()
        if firstReport { NSLog("本地化资源缺少 key：%@", key) }
        assert(false, "本地化资源缺少 key：\(key)")
        return key
    }

    private static func lookup(_ key: String, language: AppLanguage) -> String? {
        let code = language.rawValue
        lock.lock()
        var bundle = bundles[code]
        lock.unlock()
        if bundle == nil, let path = Bundle.main.path(forResource: code, ofType: "lproj") {
            bundle = Bundle(path: path)
            lock.lock()
            bundles[code] = bundle
            lock.unlock()
        }
        guard let bundle else { return nil }
        let value = bundle.localizedString(forKey: key, value: nil, table: nil)
        return value == key ? nil : value
    }
}
