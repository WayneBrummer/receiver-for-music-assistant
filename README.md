<p align="center">
  <img src="Resources/AppIcon-preview.png" width="112" alt="Receiver app icon: a volume knob with an amber LED ring">
</p>

<h1 align="center">Receiver</h1>

<p align="center">
  A menu bar remote for <a href="https://music-assistant.io">Music Assistant</a>, styled like a hi-fi receiver.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-2F2C28?logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Music Assistant 2.10+" src="https://img.shields.io/badge/Music%20Assistant-2.10%2B-18BCF2">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-FFB547"></a>
</p>

<p align="center">
  <img src="docs/images/themes.png" alt="Receiver's popover in four themes: Receiver, Tokyo Night, Classic Amp and Mac">
</p>

---

## Features

**Now playing at a glance.** A glowing display shows the cover, title, artist, a seekable
progress bar, and where the sound is going: a room, a speaker group, or your Mac's headphones.

**One knob for volume.** Drag or scroll the knob; the display shows the level while you turn it.
Pick a speaker, group rooms, and set each room's volume.

**Your library.** Liked songs, playlists such as Discover Weekly, radio stations, search, and the
queue. Like any track, or play it now, next, or at the end of the queue.

**Play on this Mac.** Your Mac becomes a Music Assistant speaker through the official
[Sendspin](https://github.com/Sendspin-Protocol/sendspin) player, and follows whatever output
macOS uses: speakers, AirPlay or Bluetooth.

**Works anywhere.** Connects directly at home, through a public Music Assistant address when
you're out, or via Home Assistant as a fallback, switching by itself when the network changes.

**Feels native.** macOS Now Playing and media keys, global shortcuts, launch at login, and four
themes: Receiver, Mac (follows light and dark mode), Tokyo Night, and Classic Amp. Available in
English and German; follows your Mac's language, or pick one in Settings.

## Install

Requires macOS 14 or later and Music Assistant 2.10 or later. Building needs only the Xcode
Command Line Tools.

```sh
git clone https://github.com/WayneBrummer/receiver-for-music-assistant.git
cd receiver-for-music-assistant
scripts/build-app.sh --install
```

Receiver appears in your menu bar as a small knob. The app is ad-hoc signed, so macOS may ask
you to confirm opening it the first time.

## Set up

Open Receiver, then the gear icon.

| Setting | What to enter |
|---|---|
| **MA URL** | Music Assistant on your home network, e.g. `http://192.168.1.10:8095` |
| **MA token** | Music Assistant → Settings → Profile → Tokens |
| Home Wi-Fi | Optional. Recognises home instantly (asks for Location access to read the Wi-Fi name) |
| MA public URL | Optional. Music Assistant behind a reverse proxy, e.g. `https://ma.example.com` |
| Proxy header secret | Optional. Sent as `X-MA-Gate` to the public URL only |
| HA URL and token | Optional. Fallback through Home Assistant's Music Assistant integration |

<details>
<summary><b>How Receiver picks a connection</b></summary>

<br>

On every network change it uses the first route that works:

1. **Home**: you're on a listed Wi-Fi, or the MA URL answers. Talks to Music Assistant directly.
2. **Online**: the MA public URL answers. Everything works as at home.
3. **Via Home Assistant**: fallback with fewer features (no liking tracks from lists, no
   crossfade, a short queue).

</details>

<details>
<summary><b>Reaching Music Assistant from outside your home</b></summary>

<br>

Don't expose Music Assistant's web server directly. Put it behind a reverse proxy that handles
HTTPS and requires a shared secret header, so requests without it never reach Music Assistant:

1. In Receiver's Settings, click **Generate secret**. It's copied to your clipboard.
2. In your proxy, require the header `X-MA-Gate` with that value and forward to
   `http://<music-assistant-host>:8095` with WebSockets allowed. NetBird's reverse proxy
   ("HTTP Headers" authentication), Traefik and Caddy can all do this.
3. Enter the public address as **MA public URL**.

Receiver only sends the header to that address. Also turn off **Allow User Self-Registration**
in Music Assistant's web server settings.

</details>

<details>
<summary><b>Playing on this Mac</b></summary>

<br>

Install the Sendspin player once:

```sh
brew install uv && uv tool install sendspin
```

Turn on **Play on this Mac** in Settings, then choose your Mac in the speaker menu.

- At home, the player connects straight to Music Assistant's Sendspin server (port 8927).
- Away from home, Receiver runs a small local relay that signs in to Music Assistant's
  authenticated `/sendspin` endpoint with your token, so port 8927 never has to be public.
- When you switch output (AirPods, headphones, speakers), the player restarts on the new device.
  Its log is at `~/Library/Logs/Receiver/sendspin.log`.

</details>

## Themes

<p align="center">
  <img src="docs/images/settings-appearance.png" width="520" alt="Theme picker in Settings with thumbnails of all four themes and a tooltip preview">
</p>

Switch themes in **Settings → Appearance**. Tooltips can use the standard macOS style, a themed
style that matches the popover, or be turned off.

| Theme | Look |
|---|---|
| Receiver | Graphite faceplate with an amber glowing display |
| Mac | System materials and your accent colour; follows light and dark mode |
| Tokyo Night | The Tokyo Night palette from Omarchy, set in CaskaydiaMono |
| Classic Amp | Green LCD on gunmetal, inspired by classic Winamp |

## Keyboard

Global shortcuts work in any app and don't need Accessibility access. You can turn them off in
Settings.

| Shortcut | Action |
|---|---|
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>Space</kbd> | Play or pause |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>→</kbd> / <kbd>←</kbd> | Next / previous |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>↑</kbd> / <kbd>↓</kbd> | Volume up / down |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>L</kbd> | Like or unlike the current track |

Media keys (⏮ ⏯ ⏭) work while Receiver is the macOS Now Playing app.

## Adding a language

Receiver ships in English and German, and any language in `Sources/Receiver/Resources` appears in
Settings automatically, listed by its own name.

```sh
swift scripts/translations.swift new fr     # creates the French files, pre-filled with English
swift scripts/translations.swift status     # what's missing, untranslated or unused
```

1. Run `new` with the [language code](https://en.wikipedia.org/wiki/List_of_ISO_639_language_codes).
2. Translate the values in `Sources/Receiver/Resources/<code>.lproj/Localizable.strings`. Keys are
   the English text; keep placeholders such as `%@` and `%d`.
3. Translate the macOS permission prompts in `Resources/InfoPlist/<code>.lproj/InfoPlist.strings`.
4. Run `scripts/test.sh`. The tests check every language for missing strings and mismatched
   placeholders.

## Privacy

Receiver talks only to the Music Assistant and Home Assistant addresses you enter.

- Preferences live in `defaults read io.github.receiver-ma`.
- Tokens live in `~/Library/Application Support/Receiver/credentials.json`, readable only by
  your user. Receiver doesn't use the Keychain: ad-hoc signed builds change their signature on
  every rebuild, which would make the Keychain ask for access each time.

## Development

```sh
scripts/test.sh                                               # unit tests, no server needed
RENDER_PREVIEWS=previews scripts/test.sh --filter ThemePreview  # render each theme to previews/
swift scripts/readme-images.swift previews docs/images        # rebuild the README images
swift scripts/make-icon.swift Resources                       # regenerate the app icon
```

The backends are tested against scripted fake Music Assistant and Home Assistant servers.
Optional live checks run against a real server:

```sh
LIVE_MA_URL=https://ma.example.com LIVE_MA_TOKEN=... LIVE_MA_GATE=... scripts/test.sh --filter Live
```

Receiver builds without Xcode. SwiftUI's `@State` macro plugin only ships with Xcode, so the
code uses `@ViewState`, an alias for the same property wrapper.

## License

[MIT](LICENSE). Receiver is an independent project and isn't affiliated with Music Assistant.
