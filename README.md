# exp.

Native SwiftUI iPhone app that turns the photos, screenshots and links you save into a map of experiences to try. iPhone only, iOS 27 minimum, no account, no backend.

## Open and run

1. Open `Exp.xcodeproj` in Xcode 27 or later.
2. Signing: select the **Exp** target › Signing & Capabilities and pick your team, then do the same for **ShareExtension**. The project is set to team `HLB952ZK4J`.
3. Bundle IDs are `com.nigeltroy.exp` and `com.nigeltroy.exp.share`, sharing the App Group `group.com.nigeltroy.exp`. If you change them, also change the App Group in both entitlements files (`Config/`) and `Shared/ShareInbox.swift`, and the background task IDs in `Config/Exp-Info.plist` and `Exp/Services/Scanning/BackgroundScan.swift`.
4. Pick the **Exp** scheme and run on a simulator or device.

## Tests

```bash
scripts/check.sh "iPhone 18 Pro"
```

This runs the unit tests (`ExpTests`) and UI tests (`ExpUITests`) one after another on a simulator, then exports the screenshots the UI tests take to `build/check/screenshots`. In Xcode, Product › Test runs the same tests.

Debug builds accept launch arguments for UI tests: `-onboarding.completed YES` skips onboarding, `-uitest.seedExperiences YES` seeds known experiences, `-uitest.seedCategories YES` seeds one of each new category instead, `-uitest.ask available|off|downloading|unavailable` stands in for Apple's on-device model in Search, with `-uitest.seedAsk near|far`, `-uitest.here 43.66,-79.36` and `-uitest.location ask|off|noFix` for the places and location, `-uitest.notificationsGranted YES` or `-uitest.notificationsDenied YES` fakes the notification permission, `-uitest.locationAccess ask|denied|whileUsing|always|approximate` and `-uitest.calendar granted|denied` do the same for location and calendars, `-uitest.photoAccess limited|full|none` fakes the Photos access level, and `-uitest.seedTagging YES` fills photo tagging with the simulator's photos.

CI (`.github/workflows/ci.yml`) runs the tests a pull request can affect, and every test on each push to `main`. The run's summary page lists what ran and why. To see what a change would run:

```bash
python3 scripts/ci/select_tests.py explain Exp/Features/Todo/TodoTab.swift
```

- **Unit tests** run when the code they use changes. Nothing to maintain.
- In shared files such as the theme, only the declarations that changed count: a new colour runs nothing, an edited one runs the tests of the screens that use it.
- **UI tests** run when a page they open changes, or something that page uses. `scripts/ci/ui-test-pages.json` lists the pages each UI test opens: add an entry for each new UI test (until then it runs every time), and add new screens to `pages`.
- Changes to `Exp/App`, project settings, fonts or the CI scripts run everything. Changes that no test covers are only built, and documentation changes skip the build.
- A failed test gets one second try. If that passes, the run passes and names the test in a "Flaky test" warning.
- CI turns off the simulator services exp. doesn't use (widgets, Siri, Health and so on), because setting them up overloads GitHub's Macs. The list is in `scripts/ci/quiet_simulator.py`: if exp. starts to use one, remove it there.
- When GitHub has no Mac free, the run ends as cancelled after about 15 minutes. `.github/workflows/retry-no-runner.yml` queues it again, up to 20 tries.

## Layout

| Folder | What's in it |
| --- | --- |
| `Exp/App` | Entry point, `AppModel`, `Preferences`, root view and tab bar |
| `Exp/DesignSystem` | Colour tokens, type styles, buttons, tiles, chips, app icons |
| `Exp/Features` | Onboarding, Map, To-do, Search, Settings, Experience detail |
| `Exp/Models` | SwiftData models |
| `Exp/Services` | Permissions, photo scanner, extraction, Keychain, notifications (nearby nudges, digests), background tasks |
| `Shared`, `ShareExtension` | The share extension and the App Group queue it writes to |
| `Config` | Info.plists and entitlements |
| `ExpTests`, `ExpUITests` | Unit tests, and UI tests that check layout and take screenshots |

The project uses folder-synchronised groups, so new files in these folders join their target automatically.

More detail, including design decisions and the history of each feedback round, is in [docs/ios-app-notes.md](docs/ios-app-notes.md). The product vision is in [docs/00-Vision-and-Roadmap.md](docs/00-Vision-and-Roadmap.md).
