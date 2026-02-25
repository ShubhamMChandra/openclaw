# iOS App — Claude Code Context

## Build & Dev
- **xcodegen** workflow — no committed `.xcodeproj`. Generate with `pnpm ios:open`.
- Signing config via `Signing.xcconfig` (git-ignored). Copy `LocalSigning.xcconfig.example` to get started.
- Super-alpha / internal only — deploy via Xcode to a connected device.
- Includes a watchOS 11 companion target.

## Conventions
- Swift 6.0, iOS 18+, watchOS 11+.
- SwiftUI with `@Observable` (Observation framework), **not** `ObservableObject`/`@Published`.

## Testing
- XCTest — run via the Xcode test scheme.

## Linting & Formatting
- SwiftLint + SwiftFormat run as Xcode build phases.
- Requires `brew install swiftformat swiftlint`.

## CI / Release
- Fastlane handles CI and release builds (`fastlane/`).
