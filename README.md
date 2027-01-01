<p align="center">
  <img src="assets/icon.png" width="96" alt="" />
</p>

<h1 align="center">Vane</h1>

<p align="center">
  <img src="assets/demo.gif" width="760" alt="Clicking a GitHub link opens Vane's picker with Safari, Work, and Personal. Pressing 2 opens it in Work, and a Zoom link opens Zoom directly." />
</p>

Vane is a macOS browser picker in Swift and AppKit (about 2 MB, no third-party dependencies). When it's your default browser, links clicked in other apps go to Vane first. If a rule matches, the link opens in that browser, profile, or app. Otherwise Vane opens a picker at the cursor, or your chosen primary browser.

It's useful if you keep work and personal accounts in separate browsers or profiles, since macOS only lets you set one default browser.

## Install

Requires macOS 14 or later on Apple Silicon. Intel Macs aren't supported.

```bash
brew install --cask harshit97/tap/vane
xattr -dr com.apple.quarantine /Applications/Vane.app
```

Vane isn't notarized because that needs a paid Apple developer account, so macOS says the downloaded app is damaged until you run `xattr`. [Building from source](#building) skips the warning.

You can also download the `.dmg` from [Releases](https://github.com/harshit97/vane/releases/latest), move Vane to Applications, and run the same `xattr` command.

Then open Vane and set it as your default browser from the menu bar icon.

## Usage

Pick a browser with `1`-`9`, a custom letter, arrow keys and Return, or a click, and press `Esc` to close the picker. Hold `Shift` for a private window, `Ctrl` to open in the background, or `Cmd` to save a rule for that domain. Opening the picker for a web link also copies the cleaned URL to your clipboard and replaces what was there.

Vane detects Chromium (Chrome, Brave, Edge, Vivaldi, Helium, and others), Firefox, and Zen profiles. Extra profiles and private modes are off until you turn them on in Settings > Browsers > Shown browsers. Safari works, though its profiles and private windows aren't supported.

## Rules

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/rules-dark.png" />
    <img src="assets/rules-light.png" width="600" alt="Rules settings: GitHub links from Slack open in Chrome (Work), other GitHub links in Chrome (Personal), and YouTube in Safari." />
  </picture>
</p>

Rules match domain, hostname, URL prefix, text in the URL, or regex, plus optionally the source app. Rules run top to bottom and the first match wins. A rule can also open links in the background or a new window.

Settings > Apps routes links for 26 services (Zoom, Figma, Linear, Notion, Discord, Spotify, Microsoft Teams, and others) to their desktop apps. Only installed apps are shown, and they're off by default.

## URL cleaning

Vane strips 200+ tracking parameters and unwraps redirects from Outlook SafeLinks, Proofpoint, Google, Facebook, Slack, and Reddit locally by default:

```text
in:  https://nam01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fgithub.com%2Facme%2Fcheckout%3Futm_source%3Dmail&data=05
out: https://github.com/acme/checkout
```

Short link expansion for `t.co`, `bit.ly`, and domains you add is off by default and is the only feature that makes network requests.

## CLI and config

The menu bar routing log keeps up to 200 recent links in memory with the matched rule and URL changes. From the terminal, `vane clean <url>` prints the cleaned link, and `vane test <url> [--source <bundle id>]` shows where a link would go and why (output trimmed):

```console
$ vane test "https://github.com/acme/checkout/pull/482?utm_source=slack" --source com.tinyspeck.slackmacgap
Final URL    : https://github.com/acme/checkout/pull/482
Destination  : browser:com.google.Chrome:Profile 1
Matched Rule : GitHub from Slack
```

Homebrew puts `vane` on your `PATH`. Otherwise run `/Applications/Vane.app/Contents/MacOS/vane-cli`. Config is at `~/Library/Application Support/Vane/config.json` and reloads on save.

## Building

Needs Apple's command line tools (`xcode-select --install`). You don't need Xcode.

```bash
git clone https://github.com/harshit97/vane.git
cd vane
make install
```

`make test` runs the tests.

## License

MIT. Inspired by [Velja](https://sindresorhus.com/velja).
