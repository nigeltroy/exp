# exp.

Native SwiftUI iPhone app that turns the photos, screenshots and links you save into a map of experiences to try. iPhone only, iOS 27 minimum, no account, no backend.

## Open and run

1. Open `Exp.xcodeproj` in Xcode 26 or later.
2. Signing: select the **Exp** target › Signing & Capabilities and pick your team, then do the same for **ShareExtension**. The project is set to team `HLB952ZK4J`.
3. Bundle IDs are `com.nigeltroy.exp` and `com.nigeltroy.exp.share`, sharing the App Group `group.com.nigeltroy.exp`. If you change them, also change the App Group in both entitlements files (`Config/`) and `Shared/ShareInbox.swift`, and the background task IDs in `Config/Exp-Info.plist` and `Exp/Services/Scanning/BackgroundScan.swift`.
4. Pick the **Exp** scheme and run on a simulator or device.

## Tests

```bash
scripts/check.sh "iPhone 18 Pro"
```

This runs the unit tests (`ExpTests`) and UI tests (`ExpUITests`) one after another on a simulator, then exports the screenshots the UI tests take to `build/check/screenshots`. In Xcode, Product › Test runs the same tests.

Debug builds accept launch arguments for UI tests: `-onboarding.completed YES` skips onboarding, `-uitest.onboardingStep N` opens onboarding at step N, `-uitest.seedExperiences YES` seeds known experiences, `-uitest.notificationsGranted YES` fakes notification permission, and `-uitest.photoAccess limited|full|none` fakes the Photos access level.

CI (`.github/workflows/ci.yml`) builds and runs the same tests on every pull request and on every push to `main`.

## Layout

| Folder | What's in it |
| --- | --- |
| `Exp/App` | Entry point, `AppModel`, `Preferences`, root view and tab bar |
| `Exp/DesignSystem` | Colour tokens, type styles, buttons, tiles, chips, app icons |
| `Exp/Features` | Onboarding, Map, To-do, Search, Settings, Experience detail |
| `Exp/Models` | SwiftData models |
| `Exp/Services` | Permissions, photo scanner, extraction, Keychain, digests, nearby monitor, background tasks |
| `Shared`, `ShareExtension` | The share extension and the App Group queue it writes to |
| `Config` | Info.plists and entitlements |
| `ExpTests`, `ExpUITests` | Unit tests, and UI tests that check layout and take screenshots |

The project uses folder-synchronised groups, so new files in these folders join their target automatically.

More detail, including design decisions and the history of each feedback round, is in [docs/ios-app-notes.md](docs/ios-app-notes.md). The product vision is in [docs/00-Vision-and-Roadmap.md](docs/00-Vision-and-Roadmap.md).
