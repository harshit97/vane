# AGENTS.md — Vane (macOS Browser Picker & Link Router)

## 1. Mission & Outcomes

**Vane** is a clean-room, free, open-source, native macOS browser picker and link router engineered to deliver **full functional parity and native macOS polish** while being dramatically lighter, faster, and more nimble—specifically tuned for an **8 GB RAM Apple Silicon MacBook Air**.

### Empirical Baseline to Beat (Measured on macOS 27.2.1 `arm64`)
Measured against the installed commercial reference (`Velja.app`, black-box observation only):

| Metric | Reference Baseline | **Vane Target** | How Vane Beats It |
| :--- | :--- | :--- | :--- |
| **Cold Idle RAM (RSS)** | ~10.1 MB | **< 10 MB** | Pure AppKit `LSUIElement` startup; zero eager SwiftUI/JSC/history init. |
| **Post-Interaction Idle RAM (after opening & closing Settings + Picker)** | **~55.3 MB** *(SwiftUI `Settings` stays resident off-screen)* | **< 15 MB** *(returns to baseline after close)* | Explicitly tear down & deallocate Settings `NSWindowController` on `windowWillClose`; release backing stores; downscale cached icons to display size. |
| **App Bundle Size** | **18 MB** | **< 2 MB** | Pure Swift 6 + Apple system frameworks only; zero Electron, zero WebViews, zero third-party SDK bloat. |
| **Idle CPU** | 0.0% | **0.0%** | Strictly event-driven (`NSAppleEventManager` + `DispatchSource` config watch); zero polling timers. |
| **Silent Rule Routing** | Fast | **< 2 ms** | Pre-compiled regex cache in memory; zero disk reads on hot path. |
| **Cursor Picker Latency** | Instant | **< 30 ms** | Lightweight reusable borderless `NSPanel` with cached 2x icon thumbnails. |

> **Clean-Room Mandate:** All code, assets, and UI implementations in Vane must be 100% original and follow Apple's macOS Human Interface Guidelines (AppKit / Liquid Glass vibrancy). Never disassemble, decompile, or copy source code or proprietary assets from closed-source apps.

---

## 2. Complete Functional Specification (Feature Parity Inventory)

Every feature below was mapped from public macOS browser-picker capabilities and live black-box UX inspection of all 7 Settings panes and the interactive Prompt.

### A. Interactive Floating Cursor Prompt
Appears right at the mouse cursor (clamped to the active display's `visibleFrame` across multi-monitor setups) whenever Primary Browser = `Prompt`, a rule targets `Prompt`, or the user holds the Alternative Browser modifier key (`Fn` by default) while clicking a link.

- **Visual Layout:**
  - Compact horizontal translucent pill (`NSVisualEffectView` / Liquid Glass vibrancy) with subtle shadow and rounded corners.
  - Each enabled browser/profile/private target renders as an icon tile with its **shortcut label (`1`–`9` or custom `a`–`z`) directly above the icon** and an accent rounded-square selection highlight.
  - Optional browser name below icon, optional URL preview bar (full URL on hover), optional profile avatar/initials badge overlay on icon.
  - Trailing **`•••` (More)** button opening a native menu:
    - **Copy** (copies cleaned URL)
    - **QR Code** (displays crisp `CIFilter.qrCodeGenerator` popover for handoff to phone)
    - **Share** (native `NSSharingServicePicker`: Add to Reading List, AirDrop, Mail, Messages, Notes, Freeform, Journal, Reminders)
- **Keyboard & Pointer Interactions:**
  - **`1`–`9`** (positional) or custom **`a`–`z`** key → open immediately.
  - **`←`/`→`** or **`Ctrl+Tab`/`Ctrl+Shift+Tab`** → cycle selection; **`Return`** or **`Space`** → open.
  - **`Esc`** or click outside → dismiss cleanly without stealing focus back unexpectedly.
  - **`Cmd+C`** or **`Shift`** → quick-copy URL.
  - **`Cmd+Click`** on a browser → create & save a rule to always open this domain in that browser.
  - **`Ctrl+Click` / `Ctrl+Key`** → open in background without activating the target browser.
  - **Right-click / `Ctrl+Click` menu on a browser tile:** *Open in Private Window*, *Open in New Window* (if supported), *Always Open This Domain Here*.
  - **`Option` held while prompt is open:** reveal quick Copy / Share actions.

### B. Menu Bar Menu (`NSStatusItem`)
- Quick-switch **Primary Browser** (all enabled browsers, profiles, private destinations, or `Prompt`).
- **Option-click** a browser (or press **`Option+1`..`Option+9`**) to launch that browser/profile directly without changing Primary Browser.
- **Open URL from Clipboard** (routes clipboard link through rules or prompt).
- **History** (opens recent-links window when enabled) & **Live Routing Log** (under *More* — shows incoming URL, source app, transform results, matched rule, final target).
- **Settings…** (`Cmd+,`) & **Quit**.
- Hideable menu bar icon: if hidden, re-launching `Vane.app` temporarily reveals the menu bar icon for 5 seconds.

### C. Settings Window (7 Clean Native Panes — Deallocated on Close)

1. **General**
   - *Launch at login* (`SMAppService`)
   - *Menu bar icon* style picker + *Show menu bar icon* toggle
   - *Default web browser* status & one-click "Set as Default" button

2. **Browsers**
   - **Primary browser** dropdown (any browser, profile, private destination, or `Prompt`)
   - **Alternative browser** dropdown (triggered when holding **`Fn`** while clicking a link; defaults to `Prompt`)
   - **Shown browsers** (`Choose…` sheet):
     - Checkbox to show/hide each detected browser, profile, and private destination in Prompt & Menu Bar
     - Drag-to-reorder handles (`≡`) controlling positional `1`–`9` order
     - Per-item single-letter **Prompt Shortcut** (`a`–`z`) picker
     - `+` button to manually add custom `.app` / Safari PWA (`~/Applications`) / website wrapper apps (Unite/Coherence)
   - **Browser profiles** discovery & access:
     - Chromium family (`Local State` + `--profile-directory=`): Chrome (+Beta/Canary/Dev), Edge (+Beta/Canary/Dev), Brave (+Beta/Nightly), Brave Origin, Vivaldi (+Snapshot), Chromium, Comet, Helium, Thorium, Wavebox
     - Gecko family (new-style profile groups): Firefox (+Nightly/Developer Edition), Zen
   - **Private browsing** first-class targets (`<Browser> (Private)`):
     - Chrome, Edge, Brave, Brave Origin, Vivaldi, Chromium, Opera (+Beta/Dev/GX), Firefox (+Nightly/Dev), Zen, LibreWolf

3. **Apps (Built-in Web-App → Desktop-App Routing)**
   - One-click destination selector (*Default / Desktop App / Specific Browser or Profile*) for 29 major web services:
     - Airtable, Amazon Chime, App Store, Apple Music, Around, Asana, Claude, ClickUp, Discord, Figma *(keep auth/sign-in URLs in browser)*, Front, Google Meet, Jitsi Meet, Linear, Mastodon, Microsoft Teams, Miro, Notion, Pop, Reddit, Slite, Spotify, TIDAL, Telegram, Trello, X (Twitter), YouTube, Zeplin, Zoom
   - Built-in loop prevention: never route an HTTP(S) link straight back into the sending desktop/PWA app.

4. **Prompt**
   - **Icon size:** `Small` / `Medium` / `Large`
   - **Show browser names** toggle
   - **Show URL** toggle
   - **Show profile badge** toggle (avatar or initials)
   - **Skip prompt when screen is locked** toggle (falls back to Alternative Browser)
   - **Preview Prompt** button (live preview with a sample URL)

5. **Rules**
   - Ordered top-to-bottom rule list (first match wins; drag to reorder, click to edit, swipe/delete, import/export JSON)
   - **Rule Editor:**
     - **Name**
     - **Open in:** Default, Prompt, any Browser, Profile, Private Window, Custom App, or Apple Shortcut
     - **URL Matchers** (logical **OR** across matchers; scheme `https://` and leading `www.` stripped before matching):
       - *Domain* (matches domain + any/no subdomain; supports comma-separated list)
       - *Hostname (Domain and Subdomain)* (exact host)
       - *URL Prefix*
       - *URL Contains*
       - *Regular Expression* (pre-compiled, safe error reporting)
       - Built-in **Sample URL** live-match tester inside the editor
     - **Source Apps** (logical **OR** across apps; logical **AND** with URL Matchers when both are present)
     - **Per-Rule Advanced:**
       - *Open in background*
       - *Force new window* (where supported by browser)
       - *Run only when coming from AirDrop*
       - *Run order:* `before built-in rules` vs `after built-in rules`
       - *Transform URL:* per-rule JavaScript (`$.url` API) + **Edit Script…** & **Run / Test**

6. **Extras**
   - *Remove tracking parameters when opening links* (200+ UTM & click-ID params + site-specific rules for X, Facebook, TikTok, YouTube, etc.)
   - *Remove tracking parameters when copying links*
   - *Remove leading `mailto:` when copying email addresses*
   - *Force opened links to be HTTPS* (for unmatched `http://` links, excluding `localhost` / LAN IPs / `.local`)
   - *Convert copied music links to Songlink* (Apple Music, Spotify, TIDAL, Deezer)

7. **Advanced**
   - **URL Expansion:** *Expand redirect and short URLs* (offline redirector unwrapping for Outlook SafeLinks, Google `/url`, Facebook/Instagram, LinkedIn, Slack, Reddit, YouTube + opt-in HTTP `HEAD` expansion for shorteners with user-configurable domain list)
   - **Global URL Transformation:** *Transform all URLs before matching rules* (runs after redirect unwrapping, expansion & tracking removal, before rules evaluate; lazy `JavaScriptCore` + live log output)
   - **Global Keyboard Shortcuts:**
     - *Toggle menu*
     - *Open URL from clipboard with primary browser*
     - *Open URL from clipboard with alternative browser*
   - **History:** *Store history of the last 100 opened links* (disabled by default for zero RAM/privacy overhead; records URL, source app, matched rule, destination)
   - **Browser Extension:** *Force show prompt when opening from browser extension* (`Option` suppresses prompt)

### D. System & Ecosystem Integrations
- **macOS Services:** *Open URLs with Vane* and *Open URLs with Vane Prompt* (supports multi-URL text selections; `Option` forces prompt, `Shift` opens in background).
- **Apple Shortcuts (`AppIntents`):** *Set Default Browser*, *Open URL with Vane*, *Remove Tracking Parameters from URLs*, *Parse Vane Shortcut Context* (for Shortcut-action rules).
- **Custom URL Scheme & CLI:** `vane://open?url=...` scheme + `vane test <url>` CLI dry-run explainer.
- **Browser Extensions (Optional):** Minimal Chrome/Chromium, Firefox, and Safari extension to hand off the active tab or right-clicked link to Vane.

---

## 3. Architecture & Code Structure

Build with **Swift Package Manager (Swift 6)** so the entire project compiles and tests cleanly with Apple Command Line Tools alone (`swift build -c release`, `swift test`, `Makefile`)—no full Xcode IDE required.

```text
vane/
├── AGENTS.md                 # Authoritative goals, budgets, parity spec & milestones
├── GEMINI.md                 # Quick agent session rules & verification checklist
├── Package.swift             # SwiftPM manifest (VaneCore + Vane + VaneCoreTests)
├── Makefile                  # Build, test, assemble Vane.app, ad-hoc sign, RAM benchmark
├── Resources/
│   └── Info.plist            # LSUIElement=true, CFBundleURLTypes (http/https/vane), NSServices
├── Sources/
│   ├── VaneCore/             # Pure Swift (NO AppKit UI) — 100% unit-testable
│   │   ├── Config/           # Codable JSON config, atomic writer, DispatchSource hot-reload
│   │   ├── Cleaning/         # 200+ tracking param stripper, redirect unwrapper, HTTPS upgrade
│   │   ├── Routing/          # Rule evaluator, compiled regex cache, 29 built-in App handoffs
│   │   ├── Discovery/        # LaunchServices browsers + Chromium Local State + Firefox/Zen profiles
│   │   └── Transform/        # Lazy JavaScriptCore transformer (0 bytes until enabled)
│   └── Vane/                 # Pure AppKit executable (minimal RAM, zero idle overhead)
│       ├── AppDelegate.swift # kAEGetURL interception, sender PID/bundle ID via keyAddressAttr
│       ├── MenuBar/          # NSStatusItem controller (+ Option-click direct launch)
│       ├── Picker/           # Borderless NSPanel cursor pill, hotkeys, More menu, QR popover
│       ├── Launcher/         # NSWorkspace + profile/private/background/new-window launcher
│       ├── Settings/         # 7-pane native Settings window (strictly deallocated on close)
│       └── Logging/          # Ring-buffer routing log + optional 100-item history
└── Tests/
    └── VaneCoreTests/        # Exhaustive tests for matchers, regex, cleaning, profiles, handoffs
```

### Non-Negotiable Performance Invariants
1. **Strict Window Deallocation:** Closing Settings must release its `NSWindowController` and views (`weak` controller + nil out in `windowWillClose`). Re-measure RSS after open→close cycles to prove zero leaks.
2. **Downscaled Icon Cache:** Cache browser icons resized to display dimensions (max `64×64 px` @2x), never full 1024×1024 ICNS representations.
3. **Lazy Subsystems:** Never initialize `JavaScriptCore`, `CoreImage` (`CIFilter`), history storage, or network sessions until the corresponding feature is explicitly enabled/invoked.
4. **Never Drop a Link:** Malformed JSON, invalid regex, or missing browser/profile must gracefully fall back to the picker or default browser and log the issue—never silently drop a click or recursively invoke Vane itself.

---

## 4. Phased Implementation Plan

- **Milestone 1 — Core MVP (Fastest path to daily-driver use):**
  SwiftPM scaffold + `Makefile` producing `Vane.app`; `VaneCore` ordered rule engine (Domain, Hostname, Prefix, Contains, Regex, Source App) + unit tests; `AppDelegate` `kAEGetURL` interception; pure AppKit cursor Prompt pill (`1`–`9` + custom `a`–`z`, mouse click, `Esc`, `Cmd+C`, `•••` Copy/QR/Share); Menu Bar item; minimal Settings (General, Browsers, Prompt, Rules with live Sample URL tester). **Exit gate:** `< 15 MB` post-interaction idle RSS, `< 2 MB` `.app`, `< 2 ms` rule routing.
- **Milestone 2 — Profiles, Private Windows & Picker Polish:**
  Chromium + Firefox/Zen profile discovery & badges; `<Browser> (Private)` destinations + `Shift`/right-click private launch; `Fn` alternative browser; `Cmd+Click` instant rule creation; `Ctrl+Click` background open; Force new window; `Option+1..9` direct launch from menu bar; Prompt size (`Small`/`Medium`/`Large`), URL & name toggles, Preview Prompt, Skip when locked; Launch at Login.
- **Milestone 3 — Link Cleaning, Extras & 29 Built-in Apps:**
  Offline 200+ tracker stripper (open + copy); redirect unwrapper; 29 built-in web-to-desktop Apps pane (with `before/after built-in rules` ordering & loop prevention); Force HTTPS; `mailto:` strip; Songlink music converter; opt-in short-URL expander + custom shortener list.
- **Milestone 4 — Power-User & macOS Ecosystem Parity:**
  Lazy `JavaScriptCore` global & per-rule URL transforms (`$.url` API); Live Routing Log & optional 100-item History; Global keyboard shortcuts (toggle menu, clipboard primary/alt); AirDrop-only rule flag; macOS Services; Apple Shortcuts (`AppIntents`); `vane://` URL scheme + CLI `vane test`; optional browser extension.

---

## 5. Verification Commands

```bash
swift test                                        # Unit tests for VaneCore
make release                                      # Build stripped arm64 Vane.app
du -sh dist/Vane.app                              # Verify < 2 MB bundle budget
ps -o pid,rss,pcpu,comm -p $(pgrep -x Vane)       # Verify < 10 MB cold / < 15 MB post-UI RSS
```
