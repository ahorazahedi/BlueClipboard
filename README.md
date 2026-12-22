![BlueClipboard: clipboard history and nine extra clipboards for your Mac](docs/banner.png)

# BlueClipboard

A Mac menu bar app that keeps your clipboard history and gives you nine extra clipboards (slots). Needs macOS 14 or later, and uses
Liquid Glass on macOS 26 and later.

## Install

Download the zip from [Releases](https://github.com/ahorazahedi/BlueClipboard/releases), unzip it and move BlueClipboard
to Applications. The app is not notarized by Apple, so macOS blocks the first launch. Open System Settings >
Privacy & Security and click Open Anyway.

## Build

    ./scripts/build-app.sh
    open build/BlueClipboard.app

Allow BlueClipboard under System Settings > Privacy & Security > Accessibility, so it can press ⌘C and ⌘V for you.
The build is signed ad hoc, so macOS needs this permission again after each rebuild. If the switch is already on but
pasting does not work, remove BlueClipboard from that list and add it again. To avoid this, set `CODESIGN_IDENTITY`
to a code-signing certificate when you build.

## Default hotkeys

All of them can be changed or turned off in Settings > Hotkeys.

| Hotkey | Action |
| --- | --- |
| ⇧⌘V | Open history |
| ⌃⌥1 to ⌃⌥9 | Paste from a slot |
| ⌃⌥⇧1 to ⌃⌥⇧9 | Copy the selection to a slot |

In the history window: type to search, ↑ ↓ to move, ↩ to paste, ⌘P to pin, ⌘⌫ to delete, ⇥ to switch between history and slots.

## Storage

The last 500 items, pinned items and slots are saved in `~/Library/Application Support/BlueClipboard`. They are not
encrypted, but only your user account can open the folder. Copies that apps mark as confidential, such as those from
most password managers, are never saved. Items over 50 MB are skipped. Search covers the first 10,000 characters of an item.

## Release

Releases are built by GitHub Actions, only when started by hand:

    gh workflow run release.yml -f version=1.0.0

This runs the tests, builds for Apple silicon and Intel, and publishes a GitHub release.

## Tests

    swift test

The tests use private pasteboards and never touch your clipboard.
