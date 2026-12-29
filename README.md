# Vane

A small macOS browser picker and link router written in Swift and AppKit, inspired by [Velja](https://sindresorhus.com/velja).

Set Vane as your default browser and it intercepts clicked links, strips tracking parameters, unwraps common redirect URLs, and either routes the link automatically or opens a picker at your cursor.

## What it does

- Floating picker at the cursor with keyboard shortcuts (`1`-`9` or custom keys), private window (`Shift`), background open (`Ctrl`), copy, QR code, and Share sheet.
- Rule-based routing by domain, hostname, URL prefix, substring, regex, or source app, with optional JavaScript URL transforms.
- Detects profiles for Chromium browsers (Chrome, Brave, Edge, Vivaldi, Helium, etc.) and Firefox/Zen, including private windows.
- Built-in routing for common desktop apps (Discord, Figma, Linear, Notion, Spotify, Zoom, and others).
- Strips common tracking parameters and unwraps redirect links (Outlook SafeLinks, Google, Facebook, Slack, LinkedIn, Reddit) offline before opening.
- Global shortcuts, macOS Services, Apple Shortcuts actions, and a `vane://` URL scheme.

No third-party dependencies; the release bundle is ~1.3 MB.

## Build and install

Requires macOS 14+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
make test     # run unit tests
make release  # build dist/Vane.app
make install  # copy to /Applications/Vane.app
```

Open Vane, then click its menu bar icon and choose **Set Vane as Default Browser**.

## CLI

`vane-cli` lets you test rules and URL cleaning from the terminal:

```bash
dist/Vane.app/Contents/MacOS/vane-cli test "https://github.com/apple/swift?utm_source=test" --source com.tinyspeck.slackmacgap
dist/Vane.app/Contents/MacOS/vane-cli clean "https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc"
```

## Config

Settings live in `~/Library/Application Support/Vane/config.json` and reload automatically when edited.

## License

MIT
