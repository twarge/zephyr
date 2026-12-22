# Zephyr

<p style="text-align:center;">
  <a href="https://apps.apple.com/us/app/zephyr-for-zulip/id6799832919?mt=12">
    <img class="appstore-badge" alt="Download Zephyr on the App Store" src="https://twarge.com/img/app-store-badge.svg">
  </a>
</p>

Zephyr is a native [Zulip](https://zulip.com) client for Mac, iPad and iPhone. Zulip groups messages into topics within each channel. In Zephyr, you can read the whole channel or click a topic header to follow one conversation.

You'll need Zulip Server 9.0 or later and macOS 27, iOS 27, iPadOS 27 or visionOS 27. The Apple TV companion app runs on tvOS 27 and shows one channel at a time.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Zephyr-macOS-dark.avif">
  <img src="docs/screenshots/Zephyr-macOS.avif" alt="Zephyr on macOS: the combined feed beside the sidebar's views and channels">
</picture>

## Features

- **Conversations** — Reply in a topic, react, vote in polls and update to-do lists. You can edit, move or star messages, set reminders, mute or follow topics and manage channels.
- **Drafts** — Start a message on one device and finish it on another. Your Zulip server syncs drafts and renders the preview so you can see how the message will look to others.
- **Summary** — At the top of the sidebar, Summary flags mentions awaiting your reply and uses Apple's on-device model to summarize recent topics. Devices without Apple Intelligence show message previews instead.
- **Offline access** — Read and search archived messages offline. Zephyr queues outgoing messages in the outbox and sends them when you reconnect.
- **Multiple servers** — Zephyr stays connected to every server and adds up their unread counts. On Mac and iPad, you can open a separate window for each server.
- **Attachments and sharing** — Preview files with Quick Look, drag them into or out of conversations, or use the share extension.
- **Unread messages** — Check unread counts in widgets or list unread conversations from the Mac menu bar (optional). Zephyr also supports Shortcuts actions.
- **Keyboard navigation** — On Mac or iPad with a hardware keyboard, use Open Quickly to jump to a channel or view. Navigate the sidebar and messages with the arrow keys, then use shortcuts to reply, react, star or search. Missing a shortcut from Zulip's web app? [Open an issue](https://github.com/twarge/zephyr/issues).
- **Notifications** — While Zephyr is running, you can reply to direct messages and mentions right from the notification.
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

Type in the search field to filter channels and topics in the sidebar. Choose a suggested token to narrow your search by channel, topic, person or date using Zulip's search operators.

Press Return to search your full message history. Zephyr highlights matches and keeps recent searches in the sidebar.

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
