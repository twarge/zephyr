# Developing Zephyr

What used to be Zephyr's README: how it's built, what it is made of and the
rules it keeps. [README.md](../README.md) is now the app's page on
[twarge.com](https://twarge.com/zephyr/).

## About

**Zephyr** is a truly native Apple-platform client for [Zulip](https://zulip.com) —
macOS first, with iOS/iPadOS and visionOS builds from the same target and a
read-only tvOS channel monitor: a calm two-pane window in the
spirit of Apple Messages, with the web app's sidebar concepts (channels, folders,
topics, views) rendered natively. The name honors Zulip's ancestry in MIT's
Zephyr messaging system — and a zephyr is a soft, fast breeze, which is the feel the app
aims for. Zephyr is an independent project, not affiliated with the Zulip organization.

**Status: feature-complete through M4** (minus scheduled messages, deferred
deliberately). Everything in M2's messaging core plus: notifications with
inline reply (DMs + mentions, while running — Zulip has no desktop push), dock badge and
sounds — Zulip's own, louder for DMs and mentions (configurable in Settings ⌘,),
multi-account with switching, a channel
browser with subscribe/unsubscribe and muting, warm launch from a cached snapshot
("stale → live"), topic moves with propagation, read receipts, and an edit-history
viewer. Offline-first: warm launch from the cached snapshot, a per-account SQLite
message store (GRDB) retains full history for offline transcripts, offline
scrollback, and offline full-text search, drafts and the outbox survive
relaunch, sends that never reached the server queue and auto-resend on
reconnect, and reactions/read-state recorded offline replay when the network
returns (see [ARCHITECTURE](ARCHITECTURE.md) §9). Full Zulip-style keyboard navigation on both platforms
(hardware keyboards on iPad/iPhone included): j/k message selection, r reply,
s/S narrowing, n/p unread navigation, +/\* reactions and stars — press ? for
the complete map. A Recent Conversations view (t) mirrors the web app's:
recency-ordered conversations with unread counts and
include-DMs/unread/participated filters. Conversations open at the first
unread with a NEW marker and jump-to-latest; message links (/near/) land on
and highlight their target. Sign-in supports SSO (Google/GitHub/SAML) via
the mobile web-auth flow, plus password and manual API key. Topics can be
muted/followed, polls and to-do lists are interactive, GIFs animate, and a
Format menu (⌘B/⌘I/⌘K) wraps compose selections in markdown. The Xcode target is multiplatform — the same
scheme builds and runs on macOS 27+, iOS/iPadOS 27+ and visionOS 27+; AppKit-specific
behavior (Quick Look, popover search, Settings scene, dock badge) is gated behind
a small `Platform` shim. A separate `ZephyrTV` scheme builds the tvOS 27+ monitor.
Share and widget extensions ship on macOS and iOS. Preferences that describe
the person rather than the device (badge policy, sounds, sidebar order, send
key) sync between devices through iCloud's key-value store
(`Zephyr/SettingsSync.swift`); the App IDs `com.twarge.zephyr` and
`com.twarge.zephyr.tv` need the iCloud capability with key-value storage, and
the tvOS monitor prefills its server and email from the same store. Builds go to App Store Connect
(TestFlight) for iOS and macOS through `.github/workflows/appstore.yml`.

## Building

Open `Zephyr.xcodeproj` and run the `Zephyr` scheme, or from the command line:

```bash
xcodebuild -project Zephyr.xcodeproj -scheme Zephyr build   # the app
make                                                        # tests + every platform build
swift test --package-path Packages/ZulipKit                 # package tests
swift run --package-path Packages/ZulipKit zulip-harness    # headless harness
```

The harness signs in (env vars, or `… zulip-harness login` to fetch a key interactively),
syncs, prints recent messages, and streams live events until ^C.

## Why

There is no native desktop Zulip client today. The official desktop app is an Electron
wrapper around the web app, and the official next-gen mobile client (zulip-flutter) runs on
macOS only as an unsupported dev target. This project fills that gap with a real Mac app:
SwiftUI, system notifications, Keychain, menu-bar/dock integration, and native text
rendering of Zulip's message content.

Summary, at the top of the sidebar, summarizes recent channel topics using Apple's
on-device model on eligible Apple Intelligence devices — on-device AI summaries can be
wrong, so each row opens the real conversation. Red dots identify personal mentions
awaiting a response, blue dots identify unseen messages, and green checks show that you
replied or reacted. It refreshes itself: rows follow live events, edits and moves
re-check within the second, and a failed pass retries on a backoff. Devices without the
model show message previews. See the
[Summary implementation notes](SUMMARY_VIEW_STUDY.md) for response rules and
history limits.

## Documents

- [SPEC.md](SPEC.md) — product specification: vision, the Messages-style
  information architecture, UX spec, and milestones.
- [ARCHITECTURE.md](ARCHITECTURE.md) — technical architecture: module layout,
  sync engine, content-rendering pipeline, concurrency, persistence, recovery, testing.
- [PROTOCOL.md](PROTOCOL.md) — condensed, verified notes on the Zulip server API
  as this client uses it (auth, event system, endpoints, feature-level gates, HTML dialect).

## Ground rules

- Platforms: macOS 27+, iOS/iPadOS 27+, visionOS 27+ (tvOS 27+ for the monitor app), Swift 6.x, SwiftUI-first (AppKit interop only where measured needs demand it).
- Servers: Zulip Server 9.0+ (API feature level 277+), matching zulip-flutter's floor.
- License: [Apache-2.0](../LICENSE) — matching the entire Zulip ecosystem (server, flutter,
  mobile, desktop are all Apache-2.0), so adapting or porting their code is license-clean
  with attribution.
- Sounds: Zephyr/Sounds are the Zulip web app's notification sounds (CC0, Stefan Mertens;
  "Zulip" by Vidsyn), except "Ding" (CC BY 3.0, [InspectorJ](https://freesound.org/s/411089/)).
  `swift Scripts/import-zulip-sounds.swift <zulip>/static/audio/notification_sounds`
  rebuilds them.
- Prior art: architecture consciously adapted from
  [zulip-flutter](https://github.com/zulip/zulip-flutter) (store/event design, content
  parser) and the design docs in
  [zulip-mobile/docs/architecture](https://github.com/zulip/zulip-mobile/tree/main/docs/architecture).

## Screenshots

The screenshots in [screenshots/](screenshots/), which README.md shows, come
from a script, in light and dark, on the iPhone, the iPad and the Mac:

```bash
make screenshots                        # Scripts/screenshots.sh --install
Scripts/screenshots.sh iphone ipad      # just these, into build/screenshots
```

The script launches the app with `-ScreenshotMode YES`
(`Zephyr/ScreenshotMode.swift`). It then signs in to nothing real: the
account is Skylark Weather, an invented weather-station co-op whose server is
the `ZulipDemo` package target, a canned register snapshot and message
history served through ZulipTestSupport's `FakeTransport`. Its people,
channels and messages are in `Packages/ZulipKit/Sources/ZulipDemo`; the
avatars are drawn by `Scripts/screenshots/make-demo-avatars.swift`, not
photos of anyone. Screenshot mode also freezes the clock at 9:41 on Tuesday
17 November 2026 (New York time), hides tips, marks nothing read, and never
touches the Keychain, iCloud, the App Group, notifications or the network.
`-ScreenshotView` picks the screen each shot opens on. The simulator shots
run in simulators of their own ("Zephyr Screenshots (…)"); the Mac shot uses
a copy of the app with its own bundle ID and container, and takes the screen
for a few seconds, after the simulators. The shared kit in
`Scripts/screenshots/` (kit.sh, the bezel and window tools) is the same in
every Twarge app: change it in one and copy it to the others.
