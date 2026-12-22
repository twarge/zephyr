# Developing Zephyr

The [readme.md](../readme.md) doubles as the app page on
[twarge.com](https://twarge.com/zephyr/).

## About

**Zephyr** is an independent [Zulip](https://zulip.com) client named after MIT's
Zephyr messaging system. It pairs a two-pane layout inspired by Apple Messages
with Zulip's channels, folders, topics and views. Development started on macOS.

### Status through M4

M4 includes the M2 messaging core. Scheduled messages are deferred.

- **Accounts and channels.** Switch between accounts, browse channels, subscribe,
  unsubscribe and mute channels.
- **Notifications.** While running, Zephyr supports inline replies to DMs and
  mentions. Zulip has no desktop push. Zephyr updates the Dock badge and plays
  Zulip's sounds, louder by default for DMs and mentions. Adjust sounds in Settings (⌘,).
- **Messages.** Topic moves support propagation. Zephyr also shows read receipts
  and edit history.

### Offline storage

Zephyr opens a cached snapshot while it reconnects ("stale → live"). Each account
has a SQLite archive (GRDB) for offline transcripts, scrollback and full-text search.
Drafts and the outbox survive relaunch. On reconnect, Zephyr resends queued messages
that never reached the server and replays reactions and read-state changes.
See [ARCHITECTURE](architecture.md) §9.

### Navigation and composing

On Mac and with a hardware keyboard on iPad or iPhone, use j/k to select messages,
r to reply, s/S to narrow, n/p to navigate unreads and +/\* to react and star.
Press ? for the full keymap.

A Recent Conversations view (t) mirrors the web app's:
recency-ordered conversations with unread counts and
include-DMs/unread/participated filters. Conversations open at the first
unread with a NEW marker and jump-to-latest; message links (/near/) land on
and highlight their target. Sign-in supports SSO (Google/GitHub/SAML) via
the mobile web-auth flow, plus password and manual API key. Topics can be
muted/followed, polls and to-do lists are interactive, GIFs animate, and a
Format menu (⌘B/⌘I/⌘K) wraps compose selections in markdown.

### Targets and signing

The Zephyr scheme builds and runs on macOS 27+, iOS/iPadOS 27+ and visionOS 27+; AppKit-specific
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

The official desktop client wraps the web app in Electron. The official mobile
client (zulip-flutter) supports macOS only as a development target. Zephyr uses
SwiftUI for native text rendering and integrates with Keychain, system notifications,
the menu bar and the Dock.

### Summary

Summary, at the top of the sidebar, summarizes recent channel topics using Apple's
on-device model on eligible Apple Intelligence devices — on-device AI summaries can be
wrong, so each row opens the real conversation. Red dots identify personal mentions
awaiting a response, blue dots identify unseen messages, and green checks show that you
replied or reacted. It refreshes itself: rows follow live events, edits and moves
re-check within the second, and a failed pass retries on a backoff. Devices without the
model show message previews. See the
[Summary implementation notes](summary_view_study.md) for response rules and
history limits.

## Documents

- [spec.md](spec.md) — product specification: vision, the Messages-style
  information architecture, UX spec, and milestones.
- [architecture.md](architecture.md) — technical architecture: module layout,
  sync engine, content-rendering pipeline, concurrency, persistence, recovery, testing.
- [protocol.md](protocol.md) — notes on the Zulip server API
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

The screenshot script generates the README images in [screenshots/](screenshots/)
for iPhone, iPad and Mac in both light and dark mode.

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
