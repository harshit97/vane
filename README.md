<p align="center">
  <img src="assets/icon.png" width="96" alt="" />
</p>

<h1 align="center">Vane</h1>

<p align="center">
  Work links open in your work profile. Everything else doesn't.
</p>

<p align="center">
  <img src="assets/demo.gif" width="760" alt="Clicking a GitHub link in a chat app opens Vane's picker at the cursor. Pressing 2 opens the link in the Work profile. Clicking a Zoom link opens Zoom without asking." />
</p>

Your Mac sends every link to one default browser, usually in whichever profile you used last. Vane takes that spot instead. It sends each link to the right browser, profile, or app, and when it isn't sure, it asks with a small picker at your cursor.

It's free, open source, and a 2 MB native app with no dependencies.

## Install

You need macOS 14 or later on Apple Silicon.

```bash
brew install --cask harshit97/tap/vane
xattr -dr com.apple.quarantine /Applications/Vane.app
```

Then open Vane, click its menu bar icon, and set it as your default browser.

**Why the second command?** Vane isn't notarized, because that needs a paid Apple developer account. Without it, macOS says a downloaded app is damaged. The command tells macOS you trust this one. You can also [build it yourself](#build-from-source), which skips the warning.

Prefer a `.dmg`? Get it from [Releases](https://github.com/harshit97/vane/releases/latest), drag Vane into Applications, and run the same `xattr` command.

## Pick a browser with one key

| Press | To |
| --- | --- |
| `1`-`9`, or a letter you choose | Open in that browser or profile |
| `Shift` + pick | Open in a private window |
| `Ctrl` + pick | Open in the background |
| `Cmd` + pick | Always open this domain there |
| `Esc` | Close without opening |

Chrome, Brave, Edge, Vivaldi, Helium, Firefox, and Zen profiles show up on their own. The picker also copies the link, so it's ready to paste. Local `.html` files work too.

## Stop picking with rules

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/rules-dark.png" />
    <img src="assets/rules-light.png" width="600" alt="Vane's rules: GitHub links from Slack open in Chrome's Work profile, other GitHub links open in the Personal profile, and YouTube opens in Safari" />
  </picture>
</p>

Match links by domain, path, regex, or the app you clicked in. Vane can also hand links straight to desktop apps such as Zoom, Figma, Linear, Notion, Discord, and Spotify. Turn those on under Settings → Apps.

## Cleaner links

Vane removes tracking parameters and unwraps redirects from Outlook SafeLinks, Proofpoint, Google, Facebook, Slack, and Reddit before the page opens.

```text
in:  https://nam01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fgithub.com%2Facme%2Fcheckout%3Futm_source%3Dmail&data=05
out: https://github.com/acme/checkout
```

This all happens on your Mac. Vane only goes online if you turn on short link expansion, which asks services like `t.co` and `bit.ly` where a link leads.

## See why a link opened where it did

The routing log in the menu bar shows what happened to each recent link. You can also test a link from the terminal (output trimmed):

```console
$ vane test "https://github.com/acme/checkout/pull/482?utm_source=slack" --source com.tinyspeck.slackmacgap
Final URL    : https://github.com/acme/checkout/pull/482
Destination  : browser:com.google.Chrome:Profile 1
Matched Rule : GitHub from Slack
Trace:
  • Source app: com.tinyspeck.slackmacgap
  • Stripped tracking params -> https://github.com/acme/checkout/pull/482
  • Matched rule (before built-in): 'GitHub from Slack' -> browser:com.google.Chrome:Profile 1
```

Homebrew adds `vane` to your `PATH`. Otherwise, run `/Applications/Vane.app/Contents/MacOS/vane-cli`.

Your settings are one file, `~/Library/Application Support/Vane/config.json`. Vane picks up edits as soon as you save.

## Build from source

You need Apple's command line tools (`xcode-select --install`), but not Xcode.

```bash
git clone https://github.com/harshit97/vane.git
cd vane
make install
```

`make test` runs the tests.

## License

MIT. Inspired by [Velja](https://sindresorhus.com/velja).
