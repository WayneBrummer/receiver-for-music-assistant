import Foundation
import Testing
@testable import Receiver

/// Checks every translation in `Sources/Receiver/Resources/*.lproj`, so adding a language
/// is covered automatically.
@Suite(.serialized)
struct LocalizationTests {
    /// Repo root, from this file's location.
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let resources = root.appending(path: "Sources/Receiver/Resources")

    /// Language codes with a translation folder, except English (the source language).
    static let translations: [String] = {
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? []
        return folders.filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }.filter { $0 != "en" }.sorted()
    }()

    static func table(_ code: String) -> [String: String] {
        NSDictionary(contentsOf: resources.appending(path: "\(code).lproj/Localizable.strings")) as? [String: String] ?? [:]
    }

    /// Every literal passed to `L("…")` in the app's sources.
    static let usedKeys: Set<String> = {
        let sources = FileManager.default.enumerator(at: root.appending(path: "Sources/Receiver"), includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let pattern = try! NSRegularExpression(pattern: #"\bL\("((?:\\.|[^"\\])*)""#)
        var keys = Set<String>()
        for file in sources {
            let text = try! String(contentsOf: file, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let raw = String(text[Range(match.range(at: 1), in: text)!])
                keys.insert(raw.replacingOccurrences(of: #"\""#, with: "\""))
            }
        }
        return keys
    }()

    /// Literals that are the same in every language (addresses, sample text, symbols).
    static let untranslated: Set<String> = [
        "…", "MacBook", "One Night Only", "The Struts",
        "http://192.168.1.10:8095", "https://ma.example.com", "https://ha.example.com",
        "github.com/WayneBrummer/receiver-for-music-assistant",
    ]

    @Test func atLeastOneTranslationShips() {
        #expect(Self.translations.contains("de"))
        #expect(Set(AppLanguage.available.map(\.code)) == Set(["en"] + Self.translations))
    }

    @Test(arguments: translations)
    func everyStringHasATranslation(_ code: String) {
        let table = Self.table(code)
        let missing = Self.usedKeys.subtracting(Self.untranslated).filter { table[$0] == nil }
        #expect(missing.isEmpty, "\(code): missing translations: \(missing.sorted())")
    }

    @Test(arguments: translations)
    func translationsKeepTheSamePlaceholders(_ code: String) {
        let placeholder = try! NSRegularExpression(pattern: "%[@d]")
        func specs(_ s: String) -> [String] {
            placeholder.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }
        }
        for (key, value) in Self.table(code) {
            #expect(specs(key) == specs(value), "\(code): placeholders differ for “\(key)”")
        }
    }

    @Test(arguments: translations)
    func permissionPromptsAreTranslated(_ code: String) {
        let url = Self.root.appending(path: "Resources/InfoPlist/\(code).lproj/InfoPlist.strings")
        let strings = NSDictionary(contentsOf: url) as? [String: String] ?? [:]
        #expect(strings["NSLocationWhenInUseUsageDescription"] != nil, "\(code): add Resources/InfoPlist/\(code).lproj/InfoPlist.strings")
        #expect(strings["NSLocalNetworkUsageDescription"] != nil)
    }

    @Test func germanLooksUpAndUnknownTextFallsBackToEnglish() {
        Localizer.use(AppLanguage(code: "de"))
        defer { Localizer.use(.english) }
        #expect(L("Nothing playing") == "Gerade läuft nichts")
        #expect(L("Playing on %@", "AirPods") == "Läuft auf AirPods")
        #expect(L("Grouped with %d more", 2) == "Gruppiert mit 2 weiteren")
        #expect(L("Not a real key") == "Not a real key")
    }

    @Test func englishUsesTheKeysAsIs() {
        Localizer.use(.english)
        #expect(L("Nothing playing") == "Nothing playing")
        #expect(L("Filter %d items", 1000) == "Filter 1,000 items")  // locale-aware grouping
    }

    @Test func languagesNameThemselves() {
        #expect(AppLanguage(code: "de").title == "Deutsch")
        #expect(AppLanguage.english.title == "English")
        #expect(AppLanguage.nativeName("fr") == "Français")
        #expect(AppLanguage.available.first == .english)
        #expect(AppLanguage.available.contains(AppLanguage.system.resolved))
    }
}
