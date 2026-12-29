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

Free, open-source macOS browser router written in plain Swift and AppKit (~12 MB idle RAM, zero third-party dependencies). Work links go to one browser, personal stuff to another, and Figma or Zoom links open straight in their apps. Set Vane as your default browser and it routes links automatically or pops up a small picker right under your cursor.

## Install

Requires macOS 14+ on Apple Silicon.

```bash
brew install --cask harshit97/tap/vane
xattr -dr com.apple.quarantine /Applications/Vane.app
```

Vane is ad-hoc signed, so macOS will say it is damaged until you clear quarantine once with the `xattr` line above. You can also grab the `.dmg` from [Releases](https://github.com/harshit97/vane/releases/latest) and drag Vane into Applications.

To build from source instead (requires only `xcode-select --install`, no Xcode):

```bash
git clone https://github.com/harshit97/vane.git
cd vane
make install
```

Open Vane, click its menu bar icon, and set it as your default browser.

## What it does

- Pops up at your cursor. Hit `1`-`9` (or custom letters) to pick a browser, `Shift` for a private window, `Ctrl` to open in the background, or `Cmd+Click` to always open that domain there.
- Finds your Chromium (Chrome, Brave, Edge, Vivaldi, Helium, etc.) and Firefox/Zen profiles automatically.
- Routes links by domain, path, regex, or which app you clicked from, and hands off links to desktop apps like Figma, Linear, Notion, Discord, Spotify, and Zoom.
- Strips tracking parameters and unwraps Outlook SafeLinks, Google, Facebook, Slack, and Reddit redirects offline before the page loads (plus opt-in short-URL expansion for `t.co`, `bit.ly`, and custom domains).
- Includes JavaScript URL transforms, offline QR code handoff to your phone, global clipboard hotkeys, macOS Services, and a live routing log.

```text
in:  https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc&utm_source=share
out: https://www.youtube.com/watch?v=dQw4w9WgXcQ
```

## Settings

<p align="center">
  <img src="assets/settings.png" width="640" alt="Vane settings" />
</p>

Everything lives in `~/Library/Application Support/Vane/config.json` and reloads live when edited. Test rules or clean URLs from the terminal with the bundled CLI (`vane` is linked on your `PATH` by Homebrew, or at `/Applications/Vane.app/Contents/MacOS/vane-cli` for `.dmg`/source installs):

```bash
vane test "https://github.com/apple/swift?utm_source=test"
vane clean "https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc&utm_source=share"
```

Run `make test` to execute the unit test suite (zero Xcode required).

## License

MIT. Inspired by [Velja](https://sindresorhus.com/velja).
