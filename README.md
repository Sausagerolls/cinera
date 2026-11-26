# Cinera

A native Jellyfin video client for iPhone, iPad and Mac. Pure SwiftUI, no Catalyst.
It follows the same structure as Bolera.

## Layout

```
CineraCore/     Shared Swift package: networking, playback engine, downloads/sync, Pro, stores, shared components
Cinera/         iOS + iPadOS app (tab bar on iPhone, sidebar-adaptable tabs on iPad)
Cinera-mac/     macOS app (split view sidebar, separate player windows, menu commands, Settings window)
project.yml     XcodeGen spec — run `xcodegen generate` after adding/removing files
scripts/        make_icon.swift (placeholder icon generator)
```

## Build

```bash
xcodegen generate
xcodebuild -project Cinera.xcodeproj -scheme Cinera-mac -destination 'platform=macOS' build
xcodebuild -project Cinera.xcodeproj -scheme Cinera -destination 'generic/platform=iOS Simulator' build
```

Targets are iOS 18 and macOS 15. Liquid Glass is used on 26+, with a material fallback below that.
Both apps share bundle id `com.giantmushroom.cinera` for universal purchase.

## Features

- **Libraries**: Films and TV Shows split, per-library browsing, sort, watched filters, genres.
- **Home**: rearrangeable rows. Featured hero, Continue Watching, Next Up, recently added films and episodes, unwatched picks, favourites, On This Device, and optional "Latest in <library>" rows.
- **Playback**: the server picks Direct Play, Direct Stream (remux to HLS fMP4) or Transcode from a DeviceProfile built for this device's hardware (HEVC, AV1, HDR10/HLG/Dolby Vision detection). Separate Wi-Fi and cellular bitrate caps, quality change mid-play, force-transcode, and HDR tone-mapping when the display can't show HDR.
- **Player**: trickplay scrub thumbnails, chapters, skip intro/credits (media segments, Jellyfin 10.10+), Up Next countdown, audio/subtitle switching, burn-in for image subtitles, speed, PiP, AirPlay (iOS), full screen and keyboard shortcuts (Mac).
- **Offline sync**: films, single episodes, entire show, chosen seasons, chosen episodes, all unwatched, or next N unwatched. Original quality or a server-converted MP4 at 20/10/6/3/1.5 Mbps. Uses a background URLSession and also downloads subtitles and artwork. Watch progress made offline is queued and synced on reconnect.
- **Pro (£4.99 one-time)**: Smart Sync (keeps the next episodes downloaded and removes watched ones), hidden libraries, accent colours.
- **iCloud sign-in**: the server and account are stored in iCloud Keychain. A new device offers "Continue as X on Server". It mints its own token through Quick Connect, approved with the synced token, and falls back to the synced token if Quick Connect is off.

- **Player engines**: AVPlayer, plus libmpv (MPVKit, LGPL build) for MKV, AVI, DTS/TrueHD, PGS and styled ASS subtitles with no server conversion. Automatic mode picks per file. Original downloads keep their container when mpv is enabled.
- **Accounts**: multiple servers and users with quick switching (second account is Pro). On iPhone/iPad, a Bolera sign-in can be reused in one tap.
- **Server discovery**: Jellyfin UDP discovery (port 7359) plus common local names.
- **iCloud**: accounts via iCloud Keychain, and settings/home layout via iCloud key-value storage.
- **Library extras**: collections/box sets, playlists (play in order or shuffled), cast and crew pages, and a Watchlist stored as a Jellyfin playlist named "Watchlist".
- **Mac → iPhone/iPad sharing (Pro)**: the Mac serves its downloads on the local network (Bonjour `_cinera-share._tcp`, HTTP with byte ranges). iPhone and iPad find it and stream those titles with no Jellyfin server, even in Offline Mode. A pairing key in iCloud key-value storage limits access to the user's own devices.
- **System**: Spotlight indexing, `cinera://item/<id>` and `cinera://play/<id>` links, App Shortcuts (Continue Watching, Play/Open Title), and SharePlay Watch Together (AVPlayer engine).

- **Playback extras**: Lock Screen / Control Centre / AirPods / media keys, preferred audio language, sleep timer, subtitle and audio delay, iPhone gestures (double-tap to skip, swipe for brightness/volume, swipe down to close).
- **Library**: filters (watched, genre, decade, resolution, age rating), list or grid, A–Z jump, recent searches, trailers, extras and chapters.
- **More free**: approve Quick Connect codes, export a debug log, extra users on the same server.

### Pro

Hidden libraries, Smart Sync (optionally only while charging, as a background task), accent colours, app icons, true-black theme, custom home rows, subtitle styling, audio tools (dialogue boost, night mode), picture tools (brightness/contrast/saturation/gamma, debanding, high-quality scaling), per-show presets, watch stats, sharing downloads from the Mac to iPhone/iPad, additional servers, and a custom download folder on Mac.

## Signing

The full entitlements (shared keychain group, iCloud KVS, SharePlay) need an Apple account signed in to Xcode → Settings → Accounts.
For a quick local Mac build without them:

```bash
xcodebuild -project Cinera.xcodeproj -scheme Cinera-mac -destination 'platform=macOS' \
  CODE_SIGN_ENTITLEMENTS="$PWD/scripts/Local-mac.entitlements" build
```

iOS server discovery needs Apple's multicast entitlement (`com.apple.developer.networking.multicast`). Request it from Apple before shipping; until then iOS only probes common local names.

## Before shipping

- Create the `com.giantmushroom.cinera.pro` IAP in App Store Connect. The local `.storekit` file is wired to both schemes.
- Replace the placeholder icon.

## License

No license is granted. **Source is published for transparency only.**

This project is _source-available, not open-source._ You're welcome to read the code, file issues, suggest improvements and submit pull requests. You are **not** granted permission to redistribute it, fork it into a competing product, or repackage it. All rights reserved by the copyright holder.

## Contributing

Issues and pull requests are welcome. For anything non-trivial, please open an issue first.
