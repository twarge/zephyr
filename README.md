# Zephyr

<p style="text-align:center;">
  <a href="https://apps.apple.com/us/app/zephyr-for-zulip/id6799832919?mt=12">
    <img class="appstore-badge" alt="Download Zephyr on the App Store" src="https://twarge.com/img/app-store-badge.svg">
  </a>
</p>

Zephyr is a native [Zulip](https://zulip.com) client for Mac, iPad and iPhone. Zulip is a chat system where conversations are organized by topic.

It needs macOS 27, iOS 27 or iPadOS 27, and a server running Zulip 9.0 or later. It also runs on visionOS 27, and a companion app for Apple TV (tvOS 27) follows one channel.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-macOS-dark.avif">
  <img src="docs/screenshots/Zephyr-macOS.avif" alt="Zephyr on macOS: the combined feed beside the sidebar's views and channels">
</picture>

## Features

- **Most of Zulip:** channels and topics, reactions, polls and to-do lists, editing and moving messages, starred messages, reminders, muting and following, and channel administration. Drafts sync through your server to your other devices, and your server renders the compose preview, so it matches what others will see.
- **Summary:** the top of the sidebar summarizes recent topics with Apple's on-device model, and marks mentions that await your reply. Devices without Apple Intelligence show message previews instead.
- **Offline first:** Zephyr reads from a local archive of your messages. Conversations and search work without a network, and messages you send wait in an outbox until the connection returns.
- **Several servers at once:** they all stay connected, unread counts add up across them, and each Mac or iPad window can show a different server.
- **Native touches:** multiple windows on Mac and iPad, Quick Look for attachments, drag and drop in and out, a share extension, unread-count widgets, Shortcuts actions and, on the Mac, an optional menu bar list of unread conversations.
- **Keyboard:** Open Quickly, arrow keys through messages and the sidebar, and keys to reply, react, star and search, on the Mac and with an iPad's hardware keyboard. If a shortcut from Zulip's web app is missing, [open an issue](https://github.com/twarge/zephyr/issues).
- **Notifications:** direct messages and mentions, with inline reply, while Zephyr is running.
- **Apple TV:** pick a channel and follow it as a live feed in large type, with polls shown as tally boards.

<div style="display:flex; flex-wrap:wrap; gap:1em; justify-content:center; margin:1.5em 0;">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-iPad-Combined-dark.avif">
    <img src="docs/screenshots/Zephyr-iPad-Combined.avif" alt="Zephyr on iPad: the combined feed beside the channel sidebar">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-iPad-Channels-dark.avif">
    <img src="docs/screenshots/Zephyr-iPad-Channels.avif" alt="Zephyr on iPad: the All Channels browser, with subscribe buttons">
  </picture>
</div>

## Search

One field filters and searches. Typing narrows the sidebar's channels and topics with each keystroke, and offers Zulip's search operators as tokens: a channel, a topic, a person, a date. Press Return to search your whole history, with matches highlighted; recent searches stay in the sidebar.

<div style="display:flex; flex-wrap:wrap; gap:1em; justify-content:center; margin:1.5em 0;">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-iPad-Search1-dark.avif">
    <img src="docs/screenshots/Zephyr-iPad-Search1.avif" alt="Typing in Zephyr's search field narrows the sidebar's channels and topics, with topics, people and direct messages offered as tokens">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-iPad-Search2-dark.avif">
    <img src="docs/screenshots/Zephyr-iPad-Search2.avif" alt="Zephyr's search results after pressing Return: matching messages across history, with the search kept under Recent Searches">
  </picture>
</div>

## iPhone

The same channels, conversations and search, on iPhone.

<div style="display:flex; flex-wrap:wrap; gap:1em; justify-content:center; margin:1.5em 0;">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-iPhone-Nav-dark.avif">
    <img src="docs/screenshots/Zephyr-iPhone-Nav.avif" alt="Zephyr on iPhone: the sidebar's views and channels">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-iPhone-Combined-dark.avif">
    <img src="docs/screenshots/Zephyr-iPhone-Combined.avif" alt="Zephyr on iPhone: the combined feed">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-iPhone-Channel-dark.avif">
    <img src="docs/screenshots/Zephyr-iPhone-Channel.avif" alt="Zephyr on iPhone: a topic conversation with the compose field">
  </picture>
</div>

## Support

Please discuss and report issues on [GitHub](https://github.com/twarge/zephyr/issues).

To build Zephyr or work on it, see [docs/development.md](https://github.com/twarge/zephyr/blob/main/docs/development.md).
