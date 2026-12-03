import AppKit
import SwiftUI
import Testing
@testable import Receiver

struct ThemeTests {
    @Test func everyThemeIsDistinctAndLookupFallsBack() {
        #expect(Set(Theme.all.map(\.id)) == Set(Theme.ID.allCases))
        #expect(Theme.with(.tokyoNight).id == .tokyoNight)
        #expect(Theme.ID(rawValue: "bogus") == nil)
    }

    @Test func macThemeFollowsSystemAppearanceOthersAreDark() {
        #expect(Theme.mac.colorScheme == nil)
        #expect(Theme.mac.faceplate == nil)  // uses system material
        #expect(Theme.receiver.colorScheme == .dark)
        #expect(Theme.tokyoNight.colorScheme == .dark)
    }
}

/// Renders the real popover for each theme with a scripted MA server:
/// `RENDER_PREVIEWS=/tmp/ma-previews scripts/test.sh --filter ThemePreview`
@MainActor
struct ThemePreviewTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RENDER_PREVIEWS"] != nil))
    func rendersEachTheme() async throws {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RENDER_PREVIEWS"]!)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let t = FakeTransport()
        let tracks: [JSONDict] = [
            ("Gangsta's Paradise", "Dj Zero"), ("They Don't Care About Us", "Beast In Black"),
            ("Upside Down", "Black Gryph0n, Baasik"), ("Always Remember Us This Way", "Indecent Behavior"),
        ].enumerated().map { i, t in
            ["uri": "spotify://track/\(i)", "name": t.0, "media_type": "track", "item_id": "\(i)",
             "provider": "spotify", "favorite": true, "artists": [["name": t.1]]]
        }
        maServer(t, results: [
            "players/all": [[
                "player_id": "mac", "name": "MacBook", "playback_state": "playing", "available": true,
                "volume_level": 23,
                "current_media": ["uri": "spotify://track/x", "title": "One Night Only", "artist": "The Struts",
                                  "duration": 255.0, "elapsed_time": 64.0,
                                  "elapsed_time_last_updated": Date().timeIntervalSince1970] as JSONDict,
            ] as JSONDict],
            "player_queues/all": [["queue_id": "mac", "shuffle_enabled": true, "repeat_mode": "off",
                                   "crossfade_enabled": true, "current_index": 0] as JSONDict],
            "music/tracks/library_items": tracks,
        ])
        let backend = MABackend(baseURL: URL(string: "https://ma.example")!, token: "x", transport: t)
        try await backend.connect()

        for theme in Theme.ID.allCases {
            for appearance in theme == .mac ? ["light", "dark"] : ["dark"] {
                let store = Store(startServices: false)
                store.settings.themeID = theme
                store.attachForPreview(backend)
                let view = PopoverView()
                    .environment(store)
                    .environment(\.colorScheme, appearance == "light" ? .light : .dark)
                    .frame(width: 340, height: 640)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 340, height: 640)
                host.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                window.appearance = host.appearance
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(600))  // let the library list load
                host.layoutSubtreeIfNeeded()
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let file = out.appending(path: "\(theme.rawValue)-\(appearance).png")
                try rep.representation(using: .png, properties: [:])?.write(to: file)
                print("preview:", file.path)
            }
        }
        store_reset: do { Theme.current = .receiver }
    }
}
