// Translation helper. Run from the repo root:
//   swift scripts/translations.swift new fr     # create French files, pre-filled with English
//   swift scripts/translations.swift status     # missing / untranslated / unused, per language
import Foundation

let resources = URL(fileURLWithPath: "Sources/Receiver/Resources")
let infoPlist = URL(fileURLWithPath: "Resources/InfoPlist")

/// Every literal passed to L("…") in the app's sources.
func sourceKeys() -> Set<String> {
    let files = FileManager.default.enumerator(atPath: "Sources/Receiver")!.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") }
    let pattern = try! NSRegularExpression(pattern: #"\bL\("((?:\\.|[^"\\])*)""#)
    var keys = Set<String>()
    for file in files {
        let text = try! String(contentsOfFile: "Sources/Receiver/\(file)", encoding: .utf8)
        for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            keys.insert(String(text[Range(m.range(at: 1), in: text)!]).replacingOccurrences(of: #"\""#, with: "\""))
        }
    }
    return keys
}

func table(_ code: String) -> [String: String] {
    NSDictionary(contentsOf: resources.appending(path: "\(code).lproj/Localizable.strings")) as? [String: String] ?? [:]
}

func languages() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? [])
        .filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }.filter { $0 != "en" }.sorted()
}

/// All keys a translation should cover: those used in code, plus those the German table
/// (the reference translation) has for text looked up indirectly, e.g. tab names.
func referenceKeys() -> Set<String> { sourceKeys().union(table("de").keys) }

/// Text that is the same in every language.
let sameEverywhere: Set<String> = [
    "…", "MacBook", "One Night Only", "The Struts", "http://192.168.1.10:8095", "https://ma.example.com",
    "https://ha.example.com", "github.com/WayneBrummer/receiver-for-music-assistant",
]

func escape(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }

func create(_ code: String) throws {
    let name = Locale(identifier: "en").localizedString(forLanguageCode: code)
    guard let name, name.lowercased() != code.lowercased() else {
        print("Unknown language code “\(code)”. Use an ISO code such as fr, es, nl, it.")
        exit(1)
    }
    let folder = resources.appending(path: "\(code).lproj")
    guard !FileManager.default.fileExists(atPath: folder.path) else {
        print("\(code).lproj already exists. See: swift scripts/translations.swift status")
        exit(1)
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let keys = referenceKeys().subtracting(sameEverywhere).sorted()
    var lines = ["/* \(name) translations. Keys are the English text; replace each value. */", ""]
    lines += keys.map { "\"\(escape($0))\" = \"\(escape($0))\";" }
    try (lines.joined(separator: "\n") + "\n").write(to: folder.appending(path: "Localizable.strings"), atomically: true, encoding: .utf8)

    let infoFolder = infoPlist.appending(path: "\(code).lproj")
    try FileManager.default.createDirectory(at: infoFolder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: infoPlist.appending(path: "en.lproj/InfoPlist.strings"),
                                     to: infoFolder.appending(path: "InfoPlist.strings"))
    print("""
    Created \(name) (\(code)):
      \(folder.path)/Localizable.strings   (\(keys.count) strings, currently English)
      \(infoFolder.path)/InfoPlist.strings (macOS permission prompts)
    Translate the values (keep %@ and %d), then check progress with:
      swift scripts/translations.swift status
    """)
}

func status() {
    let reference = referenceKeys().subtracting(sameEverywhere)
    let used = sourceKeys()
    for code in languages() {
        let t = table(code)
        let missing = reference.filter { t[$0] == nil }
        let untranslated = reference.filter { t[$0] == $0 }
        let unused = Set(t.keys).subtracting(reference).subtracting(sameEverywhere).filter { !used.contains($0) && code != "de" }
        let done = reference.count - missing.count - untranslated.count
        let name = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
        print("\(name) (\(code)): \(done)/\(reference.count) translated")
        if !missing.isEmpty { print("  missing (\(missing.count)):"); missing.sorted().forEach { print("    \($0)") } }
        if !untranslated.isEmpty {
            print("  same as English (\(untranslated.count)), fine for names like “Playlists”:")
            untranslated.sorted().forEach { print("    \($0)") }
        }
        if !unused.isEmpty { print("  no longer used (\(unused.count)):"); unused.sorted().forEach { print("    \($0)") } }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch (args.first, args.count) {
case ("new", 2): try create(args[1])
case ("status", 1): status()
default:
    print("Usage:\n  swift scripts/translations.swift new <language-code>\n  swift scripts/translations.swift status")
    exit(1)
}
