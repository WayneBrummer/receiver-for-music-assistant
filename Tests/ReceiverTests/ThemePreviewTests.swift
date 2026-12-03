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
                    .frame(width: 340)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 340, height: 640)
                host.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                window.appearance = host.appearance
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(600))  // let the library list load
                // Size to the content (as the menu bar window does), so there's no empty space.
                host.setFrameSize(host.fittingSize)
                window.setContentSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let file = out.appending(path: "\(theme.rawValue)-\(appearance).png")
                try rep.representation(using: .png, properties: [:])?.write(to: file)
                print("preview:", file.path)
            }
        }
        // German: popover and the Connection/General settings tabs.
        let germanStore = Store(startServices: false)
        germanStore.settings.language = AppLanguage(code: "de")  // the setting drives Localizer
        defer { germanStore.settings.language = .system }
        germanStore.settings.themeID = .receiver
        germanStore.attachForPreview(backend, label: "Online · ma.example.com")
        let germanViews: [(String, AnyView)] = [
            ("de-popover", AnyView(PopoverView().frame(width: 340))),
            ("de-settings-general", AnyView(GeneralSettings().frame(width: 520))),
            ("de-settings-connection", AnyView(ConnectionSettings().frame(width: 520))),
            ("de-settings-speaker", AnyView(SpeakerSettings().frame(width: 520))),
        ]
        // Monospaced themes are the widest: check the German tabs there too.
        let ampStore = Store(startServices: false)
        ampStore.settings.themeID = .classicAmp
        ampStore.attachForPreview(backend)
        let ampHost = NSHostingView(rootView: PopoverView().frame(width: 340).environment(ampStore))
        ampHost.frame = NSRect(x: 0, y: 0, width: 340, height: 640)
        let ampWindow = NSWindow(contentRect: ampHost.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        ampWindow.contentView = ampHost
        try await Task.sleep(for: .milliseconds(500))
        ampHost.setFrameSize(ampHost.fittingSize)
        ampHost.layoutSubtreeIfNeeded()
        let ampRep = try #require(ampHost.bitmapImageRepForCachingDisplay(in: ampHost.bounds))
        ampHost.cacheDisplay(in: ampHost.bounds, to: ampRep)
        try ampRep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "de-popover-classicAmp.png"))
        ampStore.settings.themeID = .receiver
        for (name, view) in germanViews {
            let host = NSHostingView(rootView: view.environment(germanStore).environment(\.colorScheme, .dark))
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = NSRect(x: 0, y: 0, width: 340, height: 640)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.appearance = host.appearance
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "\(name).png"))
        }
        germanStore.settings.language = .english

        // Loading state inside a playlist (leading-aligned column, as in the browser).
        let loadingStore = Store(startServices: false)
        let playlist = MediaItem(uri: "spotify://playlist/x", name: "Catchy Song Roulette", subtitle: nil, imageURL: nil,
                                 kind: .playlist, itemId: "x", provider: "spotify", favorite: false)
        let loading = VStack(alignment: .leading, spacing: 6) {
            Text("‹ Catchy Song Roulette").font(HiFi.din(13)).foregroundStyle(HiFi.ivoryMuted)
            ListView(key: .children(playlist)) { _ in }
        }
        .frame(width: 312, height: BrowserView.contentHeight)
        .padding(14)
        .background(Theme.receiver.faceplate)
        .environment(loadingStore)
        let loadingHost = NSHostingView(rootView: loading)
        loadingHost.frame = NSRect(origin: .zero, size: loadingHost.fittingSize)
        let loadingWindow = NSWindow(contentRect: loadingHost.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        loadingWindow.contentView = loadingHost
        loadingHost.layoutSubtreeIfNeeded()
        let loadingRep = try #require(loadingHost.bitmapImageRepForCachingDisplay(in: loadingHost.bounds))
        loadingHost.cacheDisplay(in: loadingHost.bounds, to: loadingRep)
        try loadingRep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "loading.png"))

        // Each Settings tab, as shown in the Settings window.
        let settingsStore = Store(startServices: false)
        settingsStore.attachForPreview(backend, label: "Online · ma.example.com")
        let panes: [(String, AnyView)] = [
            ("general", AnyView(GeneralSettings())), ("connection", AnyView(ConnectionSettings())),
            ("speaker", AnyView(SpeakerSettings())), ("appearance", AnyView(AppearanceSettings())),
            ("stats", AnyView(StatsSettings())),
        ]
        for (name, pane) in panes {
            let host = NSHostingView(rootView: pane.environment(settingsStore).frame(width: 520))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let file = out.appending(path: "settings-\(name).png")
            try rep.representation(using: .png, properties: [:])?.write(to: file)
            print("preview:", file.path)
        }

        // Settings → Appearance: theme cards + styled tooltip preview.
        Theme.current = .classicAmp
        let appearance = VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                ForEach(Theme.all) { ThemeCard(theme: $0, selected: $0.id == .classicAmp) {} }
            }
            TooltipPreview(style: .styled)
        }
        .padding(16)
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: appearance)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "settings-appearance.png"))
        print("preview:", out.appending(path: "settings-appearance.png").path)
        Theme.current = .receiver
    }
}
