# Extension targets

Both app extensions are targets in Zephyr.xcodeproj and share the
`group.com.twarge.zephyr` App Group.

## Share extension (ZephyrShare)

The host app handles all Zulip requests. The extension passes files and text
to it through the App Group container.

1. The extension copies attachments into the inbox (`Shared/ShareInbox.swift`)
   and writes shared text and URLs to a manifest. It shows a brief confirmation
   and exits. On macOS it also opens the app via `zephyr://`.
2. When the app becomes active, its key window checks the inbox. If it finds
   an entry, it presents `SharePickerSheet`, which uses Open Quickly's search.
3. Once the user picks a destination, the app opens the conversation, starts
   the usual attachment uploads, adds shared text to the draft and clears the entry.

## Unreads widget (ZephyrWidgets)

1. The app writes an unread digest (totals, mentions, top conversations
   across all servers) into the group container whenever the badge count
   changes, then reloads the widget timeline (`UnreadMirror`). Each row
   carries an account + conversation key so same-titled conversations on
   different servers stay distinct.
2. The widget (`Extensions/Widgets`) renders small/medium views from
   that digest; the timeline schedule is only a fallback. A digest more
   than a few hours old (app not running to refresh it) dims and shows
   how long ago it was updated.

## Provisioning notes

- Run `xcodebuild -allowProvisioningUpdates` once to create an App ID for each
  extension bundle ID. Subsequent builds can omit the flag.
- Communication-notification styling required enabling the capability on
  the app target once in Xcode; the entitlement lives in the committed
  entitlements files and survives regeneration.
