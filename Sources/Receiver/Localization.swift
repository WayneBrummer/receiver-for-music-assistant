import Foundation

/// The app's display language: follow macOS, or a fixed language chosen in Settings.
///
/// Languages are discovered from the `*.lproj` folders in `Sources/Receiver/Resources`, so
/// adding one is just adding a folder (see `scripts/translations.swift new <code>`).
struct AppLanguage: Hashable, Identifiable {
    /// A language code such as "de", or "system" to follow macOS.
    let code: String
    var id: String { code }

    static let system = AppLanguage(code: "system")
    static let english = AppLanguage(code: "en")

    /// Every language that ships a translation table, English first.
    static var available: [AppLanguage] {
        let codes = Bundle.module.localizations.filter { $0 != "Base" }
        return codes.sorted { a, b in a == "en" || (b != "en" && nativeName(a) < nativeName(b)) }
            .map(AppLanguage.init(code:))
    }

    /// Options for the Settings picker.
    static var choices: [AppLanguage] { [.system] + available }

    /// Shown in its own language, so it's recognisable whatever the current language is.
    var title: String {
        code == Self.system.code ? L("System (%@)", Self.systemResolved.nativeName) : nativeName
    }

    var nativeName: String { Self.nativeName(code) }

    static func nativeName(_ code: String) -> String {
        let locale = Locale(identifier: code)
        return locale.localizedString(forLanguageCode: code)?.capitalized(with: locale) ?? code
    }

    /// The available language that best matches the Mac's preferred languages.
    static var systemResolved: AppLanguage {
        let codes = available.map(\.code)
        let match = Bundle.preferredLocalizations(from: codes, forPreferences: Locale.preferredLanguages).first
        return AppLanguage(code: match ?? "en")
    }

    var resolved: AppLanguage { code == Self.system.code ? Self.systemResolved : self }
}

/// Runtime translation lookup, so the language can change without relaunching (macOS only
/// picks an app's `.lproj` at launch). Keys are the English text; missing keys fall back to it.
enum Localizer {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var table: [String: String] = [:]
    nonisolated(unsafe) private(set) static var locale = Locale(identifier: "en")

    static func use(_ language: AppLanguage) {
        let code = language.resolved.code
        lock.withLock {
            table = strings(for: code)
            locale = Locale(identifier: code)
        }
    }

    /// The translation table for `code` (empty for English, whose keys are the text).
    static func strings(for code: String) -> [String: String] {
        Bundle.module.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: code)
            .flatMap { NSDictionary(contentsOf: $0) as? [String: String] } ?? [:]
    }

    static func lookup(_ key: String) -> String {
        lock.withLock { table[key] } ?? key
    }
}

/// Localized text for `key` (the English text), formatted with `args` like `String(format:)`.
func L(_ key: String, _ args: CVarArg...) -> String {
    let format = Localizer.lookup(key)
    return args.isEmpty ? format : String(format: format, locale: Localizer.locale, arguments: args)
}
