# Receiver

macOS menu bar remote for Music Assistant (MA). SwiftUI + AppKit, Swift Package, macOS 14+.
Public repo, MIT: https://github.com/WayneBrummer/receiver-for-music-assistant

## Commands

```sh
swift build                                   # debug build
scripts/test.sh                               # all tests (fake MA/HA servers, no network)
scripts/build-app.sh --install                # release .app → /Applications/Receiver.app, relaunch
RENDER_PREVIEWS=previews scripts/test.sh --filter ThemePreview   # PNGs of popover + Settings tabs
swift scripts/readme-images.swift previews docs/images           # rebuild README images
```

Live checks against a real server are opt-in: `LIVE_MA_URL=… LIVE_MA_TOKEN=… LIVE_MA_GATE=… scripts/test.sh --filter Live`.

## Toolchain constraints

- Builds with the Command Line Tools only (no Xcode). SwiftUI's `@State` macro plugin is missing,
  so use `@ViewState` (alias of the `State` property wrapper). Never write `@State`.
- No `#Preview`, `@Entry`, `@Previewable` or other Xcode-only macros. `@Observable` works.
- Swift Testing (`@Test`, `#expect`) works via `scripts/test.sh`, which adds the plugin path.
  In `#expect`, compare against typed values (`CGFloat(655)`), not integer arithmetic.

## Layout

| Path | Role |
|---|---|
| `Sources/Receiver/Store.swift` | App state: connection, players, actions, Mac speaker |
| `Backend.swift`, `MABackend.swift`, `HABackend.swift` | `MusicBackend` protocol; direct MA websocket; Home Assistant fallback |
| `WebSocket.swift` | `Transport` protocol (tests use `FakeTransport`) |
| `NetworkRouter.swift` | Picks Home → Online (public URL) → Home Assistant |
| `Library.swift` | Cached browser lists (stale-while-revalidate) |
| `Optimistic.swift` | Click results shown before the server confirms |
| `ProxyGate.swift` | `X-MA-Gate` header, sent only to the public MA host |
| `LocalPlayer.swift`, `SendspinRelay.swift`, `OutputDeviceWatcher.swift` | "Play on this Mac" via the `sendspin` CLI |
| `Diagnostics.swift` | Counters for Settings → Stats |
| `Localization.swift`, `Resources/de.lproj/` | `L()` lookup, language setting, German strings |
| `Views/Theme.swift`, `Views/HiFi.swift` | Theme tokens; display, knob, LED, keys |
| `Views/PopoverView.swift`, `Views/BrowserView.swift` | Menu bar popover |
| `Views/SettingsView.swift`, `Views/StatsSettings.swift` | Settings window tabs |
| `Tests/ReceiverTests/` | Unit tests; `FakeTransport.swift` scripts fake servers |

## Rules

- **Whitelabel.** No personal hostnames, IPs, Wi-Fi names, emails or tokens in the repo. Use
  `example.com`, `192.168.1.10`/`.20`, `HomeWiFi`. Grep before committing.
- **Commits.** Only when asked. Repo-local email is the GitHub no-reply address. No AI
  attribution trailers. SSH push doesn't work from the agent shell; push once over HTTPS with
  `git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push https://github.com/WayneBrummer/receiver-for-music-assistant.git main`.
- **Files stay in the repo.** Previews and scratch output go in `previews/` (git-ignored), never `/tmp`.
- **No popover resizing on interaction.** The menu bar window jumps when its size changes: keep
  the browser area fixed height, no animations that change layout size, show transient UI as overlays.
- **Theme tokens only.** Views use `HiFi.*` / `Theme.current`, never hard-coded colours. Lit
  amber/accent is for the display and LEDs. New themes go in `Theme.all` and need a preview render.
- **Hover** inside the popover uses `.onTrackedHover` / `.tip(…)` (AppKit tracking areas);
  SwiftUI `.onHover` and `.help` don't fire reliably in the menu bar panel.
- **Tokens** live in `~/Library/Application Support/Receiver/credentials.json` (0600), not the
  Keychain (ad-hoc signed rebuilds re-prompt).
- **MA compatibility: target 2.10.** No `music/favorites/set_item` (use `add_item`/`remove_item`);
  queue items all report `index: 0` (number by position); `current_media.image_url` uses MA's LAN
  address (rebase with `MABackend.reachable`). Check new API calls against the 2.10 source.
- **Mac speaker processes.** The store stops `sendspin` on quit; `LocalPlayer.killStale()` clears
  orphans at launch. After reinstalling, confirm exactly one `sendspin daemon` runs.
- **Localization.** All user-facing text goes through `L("English text")` (format args:
  `L("Playing on %@", name)`); never show a bare literal. Every `*.lproj` in
  `Sources/Receiver/Resources` is a language (discovered at runtime, in the build script and in
  tests); add each new string to every table (German: informal "du", quotes „…“). New language:
  `swift scripts/translations.swift new <code>`; progress: `… status`. `LocalizationTests` fails on
  missing translations, mismatched placeholders or missing permission prompts. Language follows
  macOS unless overridden in Settings → General; switching is live (`Localizer`), so views that
  read translations are re-identified on language change. Check German previews (`de-*.png`) for
  overflow: German words are longer.
- Every behaviour change gets a test; UI changes get a preview render reviewed before shipping.
