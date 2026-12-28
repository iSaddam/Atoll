# Repository Guidelines

Atoll is a macOS SwiftUI/AppKit notch utility. Keep contributions focused, testable, and compatible with macOS 14.6+.

## Project Structure & Module Organization

- `DynamicIsland/` — app target (`Atoll.app`) and domain code: `managers/`, `components/`, `helpers/`, `models/`, `services/`, `extensions/`, and `observers/`. Native bridges and rendering live in `audio/` (Swift, Objective-C++, C++) and `metal/`; assets, animations, and string catalogs are colocated.
- `DynamicIslandTests/` — XCTest unit tests. `DynamicIslandUITests/` — XCUITest smoke tests.
- `tests/` — Python-driven and standalone Swift regression checks; `scripts/` — project-maintenance helpers. `Frameworks/`, `mediaremote-adapter/`, `LottieAnimations/`, `Updates/`, and `docs/` hold supporting assets and documentation.

## Build, Test, and Development Commands

Open `DynamicIsland.xcodeproj`, select the `DynamicIsland` scheme, and run the `Atoll` app. Use Xcode 16 or newer; full feature testing requires a notched MacBook.

```sh
xcodebuild build -project DynamicIsland.xcodeproj -scheme DynamicIsland \
  -destination 'platform=macOS' CODE_SIGN_IDENTITY='-' CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=YES

# Unit tests
xcodebuild test -project DynamicIsland.xcodeproj -scheme DynamicIsland \
  -destination 'platform=macOS' -only-testing:DynamicIslandTests

# CI regression checks
python3 -m unittest tests.test_privacy_configuration tests.test_calendar_access tests.test_memory_footprint
```

`DynamicIslandUITests` requires an interactive GUI session; CI compiles the app instead of running UI automation.

## Coding Style & Naming Conventions

Follow Swift API Design Guidelines and use 4-space indentation. Use `PascalCase` for types, `camelCase` for functions/properties, and name files after their primary type (for example, `MusicManager.swift`). Keep functions focused, document complex/public behavior, and preserve existing GPL/NOTICE headers and third-party attributions. No repository-wide formatter or linter is configured; match surrounding code and avoid unnecessary dependencies.

## Testing Guidelines

Add focused tests for behavioral fixes and features. Unit test files are `<Subject>Tests.swift` in `DynamicIslandTests/`, using `XCTest` and `@testable import Atoll`; test methods start with `test`. Use `tests/` for dependency-free regression checks that can run with Python or `swiftc`. No coverage threshold is enforced.

## Commit & Pull Request Guidelines

Use concise imperative subjects with optional scope, matching history: `fix(music): ...`, `feat(lyrics): ...`, `docs(...): ...`, `chore: ...`. Target the `dev` branch. Every PR to `dev` must add an entry under `[Unreleased]` in `CHANGELOG.md` (`### Added`, `### Changed`, `### Fixed`, etc.). Include motivation, linked issues, test/build results, and screenshots or recordings for UI changes.
