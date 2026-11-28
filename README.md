# Vane

A clean-room, free, open-source, ultra-lightweight native macOS browser picker and link router written in pure **Swift 6 + AppKit** — engineered for speed, macOS polish, and minimal memory usage on **8 GB RAM Apple Silicon Macs**.

## Measured Benchmarks (macOS 27.2.1 · Apple Silicon · 8 GB RAM)

| Metric | Vane |
| :--- | :--- |
| **App Bundle Size** | **1.3 MB** (`846 KB` app + `437 KB` CLI) |
| **Cold Idle Physical Footprint** | **13 MB** (`0.0%` idle CPU) |
| **Post-Settings-Close Footprint** | **37 MB** (Settings window fully deallocated on close; `0` off-screen windows) |
| **Hot-Path Regex Rule Routing** | **~15 µs** (`0.015 ms`) |
| **Dependencies** | Zero third-party packages; builds with Apple Command Line Tools alone (no Xcode IDE required) |

## Features

- **Floating Cursor Prompt:** Translucent native pill right at your pointer with `1`–`9` (or custom `a`–`z`) keyboard selection, arrow/`Ctrl+Tab` cycling, mouse click, `Cmd+Click` instant domain rule creation, `Shift` private window, `Ctrl` background open, `Option` quick actions, `•••` menu (**Copy**, **QR Code**, native **Share** sheet), and right-click private/new-window/always-open options.
- **Ordered Rule Engine:** First-match rules with **Domain**, **Hostname**, **URL Prefix**, **URL Contains**, and pre-compiled **Regular Expression** matchers, **Source Apps** (AND/OR logic), live **Sample URL** tester, *Open in background*, *Force new window*, *AirDrop-only*, *before/after built-in rules* priority, and per-rule **JavaScript URL transforms**.
- **Browser Profiles & Private Browsing:** Auto-discovers Chromium (`Local State`: Chrome, Brave, Edge, Vivaldi, Chromium, Helium, Comet, Thorium, Wavebox) and Firefox/Zen (`profiles.ini`) profiles with avatar/initials badges, plus first-class `<Browser> (Private)` destinations.
- **29 Built-in Web-to-Desktop Apps:** Airtable, Amazon Chime, App Store, Apple Music, Around, Asana, Claude, ClickUp, Discord, Figma *(keeps login/auth in browser)*, Front, Google Meet, Jitsi Meet, Linear, Mastodon, Microsoft Teams, Miro, Notion, Pop, Reddit, Slite, Spotify, TIDAL, Telegram, Trello, X, YouTube, Zeplin, and Zoom — with built-in loop prevention.
- **Offline Link Cleaning & Extras:** Strips **200+ tracking parameters** (global + YouTube/X/Amazon/Spotify/TikTok/Reddit site-specific) on open and copy, unwraps Outlook SafeLinks / Google / Facebook / Slack / LinkedIn / Reddit / Proofpoint redirects offline, optional *Force HTTPS* (excluding localhost/LAN), *mailto:* stripping, Songlink music link conversion, and opt-in short-URL expansion.
- **Power-User Tools:** Lazy `JavaScriptCore` global & per-rule URL transforms (`$.url` API), Carbon global shortcuts (zero Accessibility permission required), macOS Services (*Open URLs with Vane* / *Open URLs with Vane Prompt*), Apple Shortcut rule actions, live Routing Log, optional 100-link History, `vane://` URL scheme, and `vane-cli` dry-run inspector.

## Build, Test & Install

Requires macOS 14+ and Apple Command Line Tools (`xcode-select --install`).

```bash
# Run unit tests (zero Xcode required)
make test

# Build stripped, ad-hoc signed dist/Vane.app (~1.3 MB)
make release

# Install to /Applications/Vane.app
make install
```

Then open **Vane**, click the menu bar icon → **Set Vane as Default Browser…** (or **Settings…** → **General**).

## CLI Inspector

```bash
# Dry-run any URL to see redirect unwrapping, tracker stripping, matched rule, and µs latency
dist/Vane.app/Contents/MacOS/vane-cli test "https://github.com/apple/swift?utm_source=test" --source com.tinyspeck.slackmacgap

# Clean a URL offline
dist/Vane.app/Contents/MacOS/vane-cli clean "https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc"
```

## Configuration

Settings are stored as plain JSON at `~/Library/Application Support/Vane/config.json` and hot-reloaded automatically via `kqueue` (zero polling).

See [`AGENTS.md`](./AGENTS.md) for architecture and engineering invariants.
