# Android App — Claude Code Context

## Build & Dev
- Kotlin + Jetpack Compose (Material 3).
- Gradle Kotlin DSL — run from `apps/android/` or use pnpm shortcuts:
  - `pnpm android:assemble` — debug build
  - `pnpm android:install` — install to connected device
  - `pnpm android:run` — install and launch
  - `pnpm android:test` — run tests

## Conventions
- `minSdk 31`, `targetSdk 36`.
- `warningsAsErrors = true` — all Kotlin warnings are compile errors.
- Shared assets sourced from `apps/shared/OpenClawKit/Sources/OpenClawKit/Resources`.

## Testing
- JUnit4 + JUnit5/Kotest for unit tests.
- Robolectric for Android-framework-dependent tests.
