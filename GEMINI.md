# GEMINI.md — Working on Vane

Read [`AGENTS.md`](./AGENTS.md) first — it is the single source of truth for Vane's empirical performance targets, complete 7-pane feature parity spec, architecture, and milestones.

## Non-Negotiable Session Rules

1. **Beat the Empirical 8 GB RAM Baseline:**
   - Reference baseline measured on this Mac: **~10.1 MB cold / ~55.3 MB after opening & closing Settings**, **18 MB** bundle.
   - **Vane budgets:** `< 10 MB` cold RSS, **`< 15 MB` post-Settings-close RSS**, `< 2 MB` `.app` bundle, `0.0%` idle CPU, `< 2 ms` silent routing.
   - Always tear down and deallocate Settings window controllers on close, downscale cached browser icons, and lazy-load `JavaScriptCore` / `CoreImage` / History.

2. **Clean-Room Only:**
   - Write 100% original Swift/AppKit code and original macOS HIG UI.
   - Never decompile, inspect binaries of, or copy code/assets from proprietary apps.

3. **Keep `VaneCore` Pure & Exhaustively Tested:**
   - All matching (Domain, Hostname, Prefix, Contains, Regex, Source App), URL cleaning, redirect unwrapping, profile discovery, built-in app handoff, and config I/O live in `Sources/VaneCore/` with zero AppKit UI coupling.
   - Every behavior change in `VaneCore` gets unit tests in `Tests/VaneCoreTests/` and must pass `swift test`.

4. **Zero-Xcode Buildability:**
   - Everything must build, test, and package into `dist/Vane.app` via SwiftPM (`swift build -c release`, `swift test`) and `Makefile` using only Apple Command Line Tools.

5. **Never Drop a Clicked Link:**
   - Bad config JSON, invalid regex, or missing browser/profile must gracefully fall back to the picker or default browser and log the reason. Never recursively route back to Vane.
