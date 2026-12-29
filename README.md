<p align="center">
  <img src="assets/icon.png" width="112" alt="Vane" />
</p>

<h1 align="center">Vane</h1>

<p align="center">
  Open every link on your Mac in the right browser.
</p>

<p align="center">
  <img src="assets/picker.png" width="640" alt="Vane floating browser picker" />
</p>

Work links belong in one browser, personal stuff in another, and Figma or Zoom links belong in their apps. Set Vane as your default browser and it sends links straight to the right place, or pops up a small picker under your cursor.

## Install

Requires macOS 14+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/harshit97/vane.git
cd vane
make install
```

Open Vane, click its menu bar icon, and set it as your default browser.

## Why use it

- Pops up right at your cursor. Hit `1`-`9` (or your own keys) to pick a browser, `Shift` for a private window, `Ctrl` to open in the background, or `Cmd+Click` to always open that domain there.
- Finds your Chromium (Chrome, Brave, Edge, Vivaldi, Helium, etc.) and Firefox/Zen profiles automatically.
- Routes links by domain, path, regex, or whichever app you clicked from, and hands off links to desktop apps like Figma, Linear, Notion, Discord, Spotify, and Zoom.
- Strips tracking junk and unwraps Outlook SafeLinks, Google, Facebook, Slack, and Reddit redirects offline before the page loads.
- Written in plain Swift and AppKit with no third-party dependencies (~12 MB idle RAM).

```text
in:  https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc&utm_source=share
out: https://www.youtube.com/watch?v=dQw4w9WgXcQ
```

## Settings

<p align="center">
  <img src="assets/settings.png" width="640" alt="Vane settings" />
</p>

Everything saves to `~/Library/Application Support/Vane/config.json` and reloads live when you edit it. You can also test rules or clean URLs from the terminal:

```bash
/Applications/Vane.app/Contents/MacOS/vane-cli test "https://github.com/apple/swift?utm_source=test"
```

## License

MIT. Inspired by [Velja](https://sindresorhus.com/velja).
