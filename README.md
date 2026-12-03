# Receiver

A menu bar remote for [Music Assistant](https://music-assistant.io), styled like a hi-fi receiver.

<img src="Resources/AppIcon-preview.png" width="128" alt="Receiver icon: a volume knob with an amber LED ring">

- Now playing in a glowing display: cover, title, artist, seekable progress, and where the sound goes
- Play/pause, next/previous, shuffle, repeat, crossfade, like/unlike the current track
- One rotary volume knob (drag or scroll); speaker picker and grouping with per-speaker volume
- Browse Liked songs, playlists (e.g. Discover Weekly), radio stations, search, and the queue;
  like any track, play now / next / add to queue
- Play on this Mac through the official [Sendspin](https://github.com/Sendspin-Protocol/sendspin) player,
  following the macOS output device (speakers, AirPlay, Bluetooth)
- Switches automatically between home network, a public Music Assistant URL, and Home Assistant
- macOS Now Playing and media keys, global shortcuts, launch at login
- Themes: Receiver, Mac (native, follows light/dark), Tokyo Night

Not affiliated with the Music Assistant project.

## Requirements

- macOS 14 or later
- Music Assistant 2.10 or later
- Xcode Command Line Tools (Swift 6) to build; full Xcode is not required

## Build and install

```sh
scripts/build-app.sh            # -> build/Receiver.app
scripts/build-app.sh --install  # copy to /Applications and launch
```

The app is ad-hoc signed. On first launch, macOS may ask you to confirm opening it.

## Setup

Click the knob icon in the menu bar, then the gear.

| Setting | What to enter |
|---|---|
| MA URL | Music Assistant on your home network, e.g. `http://192.168.1.10:8095` |
| MA token | Music Assistant → Settings → Profile → Tokens |
| Home Wi-Fi SSIDs | Optional. Lets the app recognise home instantly (needs Location permission) |
| MA public URL | Optional. Music Assistant behind your reverse proxy, e.g. `https://ma.example.com` |
| Proxy header secret | Optional. Sent as `X-MA-Gate` to the public URL only (see below) |
| HA URL / token | Optional fallback through Home Assistant's Music Assistant integration |

### How the app connects

On every network change it picks the first route that works:

1. **Home**: on a listed Wi-Fi, or the MA URL answers. Talks to Music Assistant directly.
2. **Online**: the MA public URL answers. Same features as at home.
3. **Via Home Assistant**: fallback with fewer features (no liking tracks from lists, no
   crossfade, short queue).

### Publishing Music Assistant safely

Music Assistant's web server shouldn't be exposed directly. Put it behind a reverse proxy that
terminates TLS and requires a shared secret header, so requests without it never reach
Music Assistant:

1. In Settings, click **Generate secret**; it's copied to the clipboard.
2. In your proxy, require header `X-MA-Gate` with that value (for example NetBird's reverse proxy
   "HTTP Headers" authentication, or a Traefik/Caddy header match), forwarding to
   `http://<ma-host>:8095` with WebSockets allowed.
3. Enter the public URL in Settings.

The app sends the header only to that host. Also turn off **Allow User Self-Registration** in
Music Assistant's web server settings.

### Play on this Mac

```sh
brew install uv && uv tool install sendspin
```

Enable **Play on this Mac** in Settings, then pick the Mac in the speaker menu.

- At home, the player connects straight to Music Assistant's Sendspin server (port 8927).
- Online, the app runs a local relay that signs in to Music Assistant's authenticated
  `/sendspin` endpoint with your token, so port 8927 never needs to be public.
- The player restarts automatically when the macOS output device changes.
  Its log is at `~/Library/Logs/Receiver/sendspin.log`.

## Keyboard

Global shortcuts (any app, no Accessibility permission; can be turned off in Settings):

| Shortcut | Action |
|---|---|
| ⌃⌥ Space | Play / pause |
| ⌃⌥ → / ← | Next / previous |
| ⌃⌥ ↑ / ↓ | Volume up / down |
| ⌃⌥ L | Like / unlike current track |

Media keys work while Receiver is the macOS Now Playing app.

## Where settings live

- Preferences: `defaults read io.github.receiver-ma`
- Tokens: `~/Library/Application Support/Receiver/credentials.json` (mode 600). Not the Keychain:
  ad-hoc signed builds change their signature on every rebuild, which makes the Keychain
  prompt each time.

## Development

```sh
scripts/test.sh                                                       # unit tests (fake MA/HA servers)
RENDER_PREVIEWS=/tmp/previews scripts/test.sh --filter ThemePreview   # popover PNG per theme
swift scripts/make-icon.swift Resources                               # regenerate the app icon
```

Optional live checks against a real server:

```sh
LIVE_MA_URL=https://ma.example.com LIVE_MA_TOKEN=... LIVE_MA_GATE=... scripts/test.sh --filter Live
```

Builds with only the Command Line Tools: SwiftUI's `@State` macro plugin ships with Xcode,
so the code uses `@ViewState` (an alias of the `State` property wrapper) instead.

## License

[MIT](LICENSE)
