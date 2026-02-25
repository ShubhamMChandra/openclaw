# macOS App — Claude Code Context

## Build & Dev
- Pure Swift Package Manager project — no `.xcodeproj`. Build with `swift build`.
- Dev workflow: `pnpm mac:restart` (or `scripts/restart-mac.sh`) to rebuild and relaunch.
- `pnpm mac:open` opens in Xcode via `xed .`
- `pnpm mac:package` creates a signed `.app` bundle.
- Don't rebuild over SSH; use the Mac directly.

## Code Generation
- **`GatewayModels.swift` is auto-generated** by `pnpm protocol:gen:swift` — never edit by hand.

## Conventions
- Swift 6.2, strict concurrency enabled.
- Use `@Observable` (Observation framework), **not** `ObservableObject`/`@Published`.
- MenuBarExtra-based app — no main window.
- Sparkle framework for auto-update.

## Linting & Formatting
- `pnpm lint:swift` — SwiftLint
- `pnpm format:swift` — SwiftFormat
