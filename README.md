<p align="center">
  <img src="docs/icon.png" width="112" alt="Vane app icon" />
</p>

<h1 align="center">Vane</h1>

<p align="center">
  A fast macOS browser picker and link router written in Swift and AppKit.
</p>

<p align="center">
  macOS 14+ &middot; Apple Silicon &middot; ~12 MB idle &middot; MIT
</p>

<p align="center">
  <img src="docs/picker.png" width="680" alt="Vane floating cursor picker" />
</p>

Set Vane as your default browser. When you click a link anywhere on macOS, Vane strips tracking parameters, unwraps common redirects, and either sends the URL straight to the right browser, profile, or desktop app, or pops up a small picker at your cursor.

## What it handles

- **Browser profiles and private windows.** Detects profiles in Chromium browsers (Chrome, Brave, Edge, Vivaldi, Helium, and others) and Firefox/Zen, including private browsing targets.
- **Rules and desktop apps.** Route by domain, hostname, URL prefix, substring, regex, or source app, with optional JavaScript URL transforms and built-in handoff to apps like Discord, Figma, Linear, Notion, Spotify, and Zoom.
- **Offline link cleaning.** Removes common tracking parameters and unwraps Outlook SafeLinks, Google, Facebook, Slack, LinkedIn, and Reddit redirects before the link ever hits a browser.
- **Native macOS ergonomics.** Works in Fullscreen Spaces, supports global hotkeys, macOS Services, triggering Apple Shortcuts, QR codes, and a `vane://` URL scheme.
- **No third-party dependencies.** Pure Swift and AppKit; builds directly with Apple Command Line Tools.

## Picker shortcuts

| Key | Action |
| :--- | :--- |
| `1`–`9` or custom letter | Open in that browser or profile |
| `Shift` + pick | Open in a private window |
| `Ctrl` + pick | Open in the background |
| `Cmd` + click | Always open this domain in that browser |
| `Option` | Reveal quick actions (copy, QR code, share) |
| `Esc` | Dismiss and return focus to the previous app |

## Settings

<p align="center">
  <img src="docs/settings.png" width="680" alt="Vane settings window" />
</p>

Settings live in plain JSON at `~/Library/Application Support/Vane/config.json` and hot-reload automatically when edited.

## Build and install

Requires macOS 14+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/harshit97/vane.git
cd vane
make install
```

Open **Vane**, click its menu bar icon, and choose **Set Vane as Default Browser**. Run `make test` to run the test suite (`VaneCoreTests`).

## CLI

Inspect how a rule matches or clean a URL from the terminal:

```bash
/Applications/Vane.app/Contents/MacOS/vane-cli test "https://github.com/apple/swift?utm_source=test" --source com.tinyspeck.slackmacgap
/Applications/Vane.app/Contents/MacOS/vane-cli clean "https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc"
```

## License

MIT. Inspired by [Velja](https://sindresorhus.com/velja).
