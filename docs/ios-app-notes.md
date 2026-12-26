# exp. for iOS

Native SwiftUI app built from the `exp-design` package (onboarding, tabs, Settings, FAQ) and its implementation spec. iPhone only, iOS 27 minimum, no account, no backend.

## Open and run

1. Open `Exp.xcodeproj` in Xcode 27 or later.
2. Select the **Exp** target › Signing & Capabilities and pick your team. Do the same for **ShareExtension**.
3. The bundle IDs are `com.nigeltroy.exp` and `com.nigeltroy.exp.share`, sharing the App Group `group.com.nigeltroy.exp`. If you change them, change the App Group in both entitlements files (`Config/`) and in `Shared/ShareInbox.swift`, and the background task IDs in `Config/Exp-Info.plist` and `Exp/Services/Scanning/BackgroundScan.swift`.
4. Run on a device with Apple Intelligence turned on to see on-device extraction. In the Simulator the flow, permissions and UI all work, but Apple's on-device model may be unavailable; the Map card then says so, and adding a provider key in Settings works instead.
5. Tests: Product › Test (Swift Testing, `ExpTests`).

The project uses Xcode's folder-synchronised groups, so new files dropped into `Exp/`, `Shared/`, `ShareExtension/` or `ExpTests/` join their target automatically.

## Layout

| Folder | What's in it |
| --- | --- |
| `Exp/App` | `ExpApp` (entry point), `AppModel` (services and orchestration), `Preferences`, `RootView` + tab bar, preview support |
| `Exp/DesignSystem` | Colour tokens, type styles (Space Grotesk + Inter with Dynamic Type), buttons, tiles, chips, progress bar, empty state |
| `Exp/Features/Onboarding` | Welcome and steps 1 to 6, header, cobalt scaffold and white sheet |
| `Exp/Features/Map`, `Todo`, `Search`, `Settings`, `Experience` | The four tabs, FAQ, provider picker, API keys, experience row and detail |
| `Exp/Models` | SwiftData models: `Experience`, `ScannedPhoto` (scan checkpoint) |
| `Exp/Services` | Permissions, photo scanner, Vision + Foundation Models extraction, Claude / Gemini / OpenAI extractors, Keychain, digest scheduler, nearby monitor, background tasks |
| `Exp/Resources` | Asset catalogue (app icon, accent colour, illustration SVGs) and the five bundled TTFs |
| `Shared` | `ShareInbox`, the App Group queue used by the app and the share extension |
| `ShareExtension` | "Share › exp." from Photos, Instagram, Safari and other apps |
| `Config` | Info.plists (usage strings, fonts, background modes) and entitlements |

## How it maps to the spec

- **Onboarding** runs once and ends on the Map tab. Every step has a back button, every permission step has "Not now", and each permission is asked only on its own step or from Settings, never at launch. The mock alerts are the real iOS prompts.
- **Photos**: `PHPhotoLibrary.requestAuthorization(for: .readWrite)`. Full access scans the last 12 months newest first, images only (no videos). Selected photos scans only the selection. No access scans nothing; the share extension still works. Each photo read is recorded, so the scan resumes across launches and in a `BGProcessingTask`. New photos and changes to the selection are picked up through `PHPhotoLibraryChangeObserver`.
- **Extraction**: Vision reads text and scene labels on device and filters out photos that clearly aren't an experience. Apple Foundation Models then fills a `@Generable` struct (name, what it is, category, address, hours, event date). MapKit search turns the name into a location, biased to where the photo was taken. With a Claude, Gemini or OpenAI key and that provider chosen in Settings › Read photos with, the photo is sent to that provider instead, using structured JSON output. Keys live in the Keychain (this device only). If a provider call fails, exp. falls back to on-device reading.
- **Model IDs** are in `Exp/Services/Extraction/RemoteExtractors.swift` (`ProviderModels`): `claude-opus-5-5`, `gemini-3.6-flash`, `gpt-6-luna`. Change them there.
- **Calendar**: EventKit full access, asked when the Calendar card or toggle is turned on. Used for "You're free after 5" in the morning digest.
- **Notifications**: the morning digest (7 to 10 AM) and weekly digest (Fri, Sat, Sun or Mon, at the morning time) are planned as dated notifications for the week ahead, so each one can name what's on. They're re-planned when experiences or settings change and by a daily refresh task. A day with nothing on gets no morning digest.
- **Nearby nudges**: When In Use on step 5. `CLMonitor` watches 150 m circles around the 20 closest open experiences. The first time a nudge is due with only When In Use, exp. asks for Always.
- **Tabs**: native `TabView` with the iOS 27 Liquid Glass bar. Search uses the search tab role, so it sits as the round button on the right with the field at the bottom. The Map uses glass for the wordmark pill and locate button.
- **Settings**: every permission from onboarding, digest time and day pickers (tap the row title), provider and keys, Privacy and FAQ, version footer.

## Decisions and open items

- **To-do semantics** were open in the spec. The build uses two lists, "To try" (closest first when location is known) and "Done". Swipe right to tick one off; the detail view can also tick off, get directions or delete.
- **Light mode only.** The design defines a light palette, so `UIUserInterfaceStyle` is set to Light. A dark palette needs design first.
- **Share extension** only queues what was shared (image, link, caption) in the App Group. The app reads it the next time it opens and shows "Reading what you shared" on the Map. This keeps the extension within its memory limit and means nothing is sent from the extension.
- **Built and run in Xcode 27.2** (iOS 27.2 Simulator, 19 Dec 2026). Two fixes were needed: `Permissions.swift` now imports `PhotosUI` (for `presentLimitedLibraryPicker`), and `NearbyMonitor` uses `CLLocationManager` region monitoring instead of `CLMonitor`, whose initialiser hit an internal CoreLocation assertion and crashed the app at launch. Unit tests pass.
- **Follow-up fixes (19 Dec 2026).** Permission steps (3, 4, 5) move on by themselves once the iOS prompt is answered, and "Not now" goes away once the choice is made (Continue stays for when you come back). Tapping the Photos card asks too but stays on step 3 so Calendar can still be picked. With no location fix, the map opens on the city of the device's time zone (or the region setting's country) instead of an empty grid, and the locate button asks for location or opens iOS Settings if it's off. Search uses `TabRole.prominent` on iOS 27 to get the separate round button (`.search` on iOS 26). The project's team is set to HLB952ZK4J.
- **Feedback round (19 Dec 2026).** The app icon is re-rendered from Space Grotesk Bold with the "exp" x-height centred (the old one sat high because the p's descender was counted). On step 3 and in Settings, Photos can be turned off and on again after access is granted (`Preferences.photosEnabled`; the scanner stops when it's off). Calendar is now two sources, Apple Calendar and Google Calendar. Google Calendar is read through EventKit from the Google account added in iOS Settings › Apps › Calendar › Calendar Accounts (`CalendarSources.isGoogle`); there's no separate Google sign-in. The digests only read the calendars of the sources that are on.
- **Second feedback round (19 Dec 2026).** Google accounts can't be told apart by name in EventKit (people rename them, e.g. "Work"), so turning Google Calendar on opens a picker of the iPhone's CalDAV accounts with likely Google ones ticked (an email-named calendar, a "Holidays in …" calendar, or "gmail"/"google" in the name); the picked `EKSource` IDs are saved in `Preferences.googleAccountIDs`. Google's "G" (`GoogleG.svg`, vector) marks the Google source. `Wordmark` centres "exp." optically (ink horizontally, x-height vertically) in the map pill and app badges. To-do, Search and Settings use `.toolbarTitleDisplayMode(.inlineLarge)`. Digest time and day are dropdowns under their rows, shown only when the digest is on. Debug builds have Settings › Developer › Reset app, which deletes experiences, scan progress, API keys, scheduled notifications and preferences and returns to onboarding (iOS permissions can't be reset by an app).

### Testing loop (before every install)

Run `scripts/check.sh` (optionally pass a simulator name). It runs the unit tests (`ExpTests`), then the UI tests (`ExpUITests`), and exports the screenshots the UI tests take to `build/check/screenshots` for a person to look over. A change is installed on a phone only after this passes and the screenshots of the screens it touched have been checked.

UI tests check layout, not just that things exist:
- `testResetConfirmationIsAnchoredToResetButton`: the reset confirmation's popover must sit within 24 pt of the Reset app button. With the dialog attached to the List (the earlier bug) it was 490 pt away and the test fails.
- `testDigestSubRowsAreCompact`: Time/Day dropdowns are at most 30 pt tall, their label is smaller than the row title and lines up with it, nothing overlaps, and the menu changes the value.
- `testSettingsScreenshots`: top and bottom of Settings.

UI tests skip onboarding with the launch argument `-onboarding.completed YES`. When adding a popup, menu or sheet, add a test that opens it and checks where it appears.

### Round 4 fixes (Dec 19)
- The reset confirmation is attached to the Reset app button, so its popover points at the button.
- Digest Time/Day sub-rows are smaller (13 pt muted label, compact cobalt pill menu, tighter row), following Mobbin references (Yazio, Tiimo, ABY Journal reminders settings). The Google Accounts sub-row uses the same size.

### Round 5 fixes (Dec 19)
- **Access is asked every time.** Turning Photos on (Settings, or the onboarding card) opens an Off / Selected photos / Full access sheet once iOS has been answered; the first time it's iOS's own prompt, which offers the same three. iOS doesn't let an app lower, raise or reset its own permission, so when a choice needs iOS to change, the sheet says what to set and opens iOS Settings. Turning Photos, the calendars or Nearby nudges off offers to remove the iOS permission too. Reset app now starts every source off, so onboarding asks again instead of silently reusing old answers. Only deleting the app makes iOS forget its answers.
- **App icons:** Photos, Calendar (today's date) and Instagram look-alikes drawn in SwiftUI (`DesignSystem/AppIcons.swift`), in onboarding and Settings. Check Apple's and Meta's brand guidelines before an App Store release.
- **Tab titles:** To-do and Settings titles sit at 90 pt from the top, halfway between the toolbar row (62 pt) and iOS's large-title spot (119 pt), using `tabTitleDrop` (18 pt padding outside the NavigationStack). `TabTitleUITests` checks this.
- **Photo locations:** a photo without a location borrows one from the geotagged photo taken closest in time, within 6 hours (`PhotoLocationIndex`). Library photos never use the phone's current location. With no location, a place is looked up from the text only when the text includes an address. Unit tests: `PhotoLocationTests`.
- **Camera location tip** on onboarding step 3 once Photos is on. It shows the iOS Settings path and how many of your last 100 photos have no location.
- `scripts/check.sh` now runs UI tests on the simulator itself (no parallel clones), because iOS prompts didn't behave reliably in clones. Debug builds accept `-uitest.notificationsGranted YES` so UI tests don't depend on the notification prompt.
- **Onboarding has no Skip** (Dec 19): every step is shown; the UI test checks step 1 has no Skip button.
- **Settings › Help has only FAQ** (Dec 19): the Privacy row went to the same FAQ, which already answers "Is my data private?". The FAQ gained answers on changing photo access and on why a place could be in the wrong city.
- **Home location** (Dec 19): Settings › Photos › Home. You set it by searching for a city or by "Use where I am now" (a one-off reading that stays put when you travel). When a photo has no location and none can be borrowed, exp. searches around Home (within 50 km) before trying the text alone. `testHomeLocationCanBeSetAndRemoved` covers it.

### Round 6 (Dec 19)
- **Home in onboarding:** step 3 has a "Where's home?" card (it opens the same picker as Settings › Photos › Home). Setting Home re-places saved experiences that have no coordinates.
- **Wording:** the detail button says "I've been here" when there's a place and "I've explored this" when there isn't (a brand, an online shop). "Tick off" is gone everywhere.
- **General categories:** "What it is" and list rows show a broad category: one of the 18 in `ExperienceCategory` (see "Categories" below). The specific summary ("Sticky date puddings") is kept and still searchable. Older "food" and "drink" map to Restaurant and Café.
- **Dates:** only concerts, events, markets and exhibitions keep an event date. Models are told never to use a post's date or the screenshot clock, and dates from other kinds are ignored, including on older saves. Midnight dates show without a time.
- **Past filter:** a "Past" chip in To-do (off by default) shows concerts and events whose day has gone by. Map and Search follow the same setting (`Preferences.showPastEvents`).
- **Full-screen photo:** tap the photo in a detail to open it full screen, with pinch or double-tap zoom and swipe-down or ✕ to close. Library photos load the original; shared items only have the saved 360 px thumbnail.
- Debug builds accept `-uitest.seedExperiences YES`, which seeds four known experiences for `ExperienceUITests`.

### Round 7 (Dec 20): onboarding transitions
Patterned on Nike's and Pillow's onboarding flows on Mobbin, where the chrome stays still and only the content changes:
- `OnboardingFlow` draws the blue background, the back button with "N of 6" (the number rolls) and one white sheet. Steps no longer draw their own copies (`OnboardingMotion.isShared`).
- Each step reports where its sheet starts (`OnboardingSheetTopKey`), and the shared sheet glides to that height. On Welcome and "You're set" it drops off screen, so it rises when you tap Get started.
- The old step fades out in place in 0.12 s. The new title, then the sheet content, slide 36 pt in from the direction of travel (`.onboardingEntrance`). With Reduce Motion on, they only fade.
- The steps have explicit zIndex values. Without them, SwiftUI drew the leaving step behind the background, so it vanished instead of fading.
- Fix (Dec 20): the shared sheet now moves with `.offset`, not `.padding`. Padding it off screen on Welcome and "You're set" made the stack taller than the screen and pushed the bottom button under the home indicator on steps 1 and 6. `OnboardingLayoutUITests` checks that the button ends above the home indicator. Debug builds accept `-uitest.onboardingStep N` to open onboarding at a given step.

### iOS 27 minimum and on-device image reading (Dec 22)
- The deployment target is iOS 27.0 (app and share extension), so the `#available(iOS 27, *)` branch for the search tab role is gone.
- `AppleExtractor` now passes the photo to Apple's on-device model as an `Attachment` (Foundation Models multimodal prompting), alongside the Vision text and labels, with greedy sampling. Errors use the iOS 27 types (`AppleFailure`): context too long, guardrail, refusal, unsupported language, capability or content retry once on the text alone, then skip the photo. Rate limits and timeouts are rethrown, and the scanner treats them as an outage (see below). `SystemLanguageModel.Error.assetsUnavailable` becomes `ExtractionError.modelUnavailable`, which pauses the scan and keeps shared items queued.
- The shared extraction instructions ask every model to look at the photo itself (storefronts, signs, logos, menus, posters), not only the text read from it.

### Scan batches and retry limit (Dec 22)
- `PhotoScanner` keeps the library as a lazy `PHFetchResult` and works through it in batches of 50: only that batch's `PHAsset`s and `ScannedPhoto` rows are in memory (`SwiftDataScanStore`), instead of every asset and every checkpoint ID. It yields between batches. `PhotoLocationIndex` keeps only dates and coordinates of geotagged photos.
- The per-photo rules live in `ScanPass` (`Services/Scanning/ScanRetry.swift`), apart from PhotoKit, so they're unit-tested over several simulated runs. `ScannedPhoto` stores its `PhotoRecord`: `isFinished`, `failedAttempts`, `interruptions`, `lastError` (defaults keep earlier rows as read).
- A photo that fails counts one try and is retried on a later scan at least an hour later (`ScanRetryPolicy.retryDelay`), up to `maxAttempts` (3). After that it's skipped until `PhotoScanner.retryFailed()` is called; `failedCount` counts those photos. The retry UI follows design review.
- Failures that aren't the photo's fault (`ScanFailure`): cancelling records nothing, and a read that finished as the scan was cancelled is still recorded. No internet for the provider stops the run without recording anything. An iCloud-only photo that can't download (any network error from PhotoKit, `ScanFailure.imageLoad`) is skipped for this run while local photos are still read; the run then ends paused rather than finished, and those photos stay out of the progress count. A provider 401/403, or Gemini's 400 `API_KEY_INVALID` (`keyRejected`), stops the scan like "model unavailable"; a message for a rejected key needs design. Rate limits, timeouts and provider 408/429/5xx stop the run and give that photo an interruption; three counted failures in a row (`FailureStreak`) are treated as an outage the same way. A photo that has stopped `maxInterruptions` (3) runs counts a try instead, so the scan moves past it.
- After a pause the scanner resumes by itself after the rate limit's reset time, or after 5, 15, then 60 minutes while passes keep reading nothing (`pauseDelay(afterFruitlessPasses:)`), back to 5 once a photo is read. A retry asked for during a run that then pauses goes ahead at once. Any `start()` before then (foreground, background task, new photos) resumes it at once, except that automatic starts wait out a rate limit's reset time (`ScanResumePolicy`); `retryFailed()` never waits.
- `retryFailed()` during a scan queues another pass, so photos the run already passed are read too.
- Progress starts from the photos settled on earlier runs and is set exactly when the scan finishes.

## Shared items survive outages

- `AppModel.importSharedItems` used to delete a shared item on any error, so a share made offline, during a provider
  outage or with a rejected key was lost. It now runs `ShareImportLoop` with `ShareImportPolicy`:
  - Offline, iCloud, a rejected key and a cancel keep the item without using a try, however often, and stop the pass.
  - A transient error (timeout, rate limit, provider down) stops the pass too, but the third stop on one item uses a
    try and the pass moves on, so one item can't hold up the queue.
  - Anything else uses a try. Tries are at least an hour apart (`ScanRetryPolicy.retryDelay`); an item tried less
    than an hour ago is skipped and the rest are still read.
  - A share is never deleted on failure: the inbox copy may be the only one. After the third try it stays in the inbox
    but isn't tried automatically; the retry UI will list these to retry or delete.
  - Items not due now are left out before counting, so the Map's "importing" card doesn't show for them.
  - `ShareRecord` (tries, stops, last try) is kept in UserDefaults and cleared once the item is read.

### Duplicates and stricter place matching (Dec 22)
- **Names** (`NameMatch`): compared by their distinctive words, after dropping case, accents, punctuation, "&"/"and", filler ("Co.", "Inc."), function words ("of", "at") and kind words ("Café", "Furniture", "Market", "Gallery", "Lounge", …). Long words may differ by a letter (two for 9+ letters); short words must be exact. Names whose kind words both exist and share none are different. "Hay" = "HAY Furniture" and "Corduroy" = "Corduroy Lounge", but "Pizza" ≠ "Pizza Nova", "Art Gallery of Ontario" ≠ "Art Gallery of Hamilton", "Summer Night Market" ≠ "Summer Light Market", "Hollow Oak Café" ≠ "Hollow Oak Furniture".
- **Place matching** (`PlaceResolver`): a MapKit point of interest counts only if its name carries every word that was read, kind words included (it may add more, "… – Queen St W"), or is the same name; an exact name is preferred among the results (`NameMatch.bestResult`). Order: by name around the photo's location, then around Home; then, only when an address was read, the venue (the address up to the first comma, e.g. "Massey Hall", and only a result with that same name) around those, by name anywhere, the venue anywhere, then the street address alone. Only a place found by the experience's own name saves MapKit's identifier (`Experience.placeID`).
- **Duplicates** (`DuplicateRules`, `DuplicateFinder`): dated events on different days are always separate. Two finds with place IDs are the same only if the IDs are equal. Otherwise the names must match, and then: both placed → within 500 m; not both placed → the same category (or `other`; restaurant, café and bakery count as one), or photos whose Vision feature prints are within 0.35. A duplicate isn't saved again; the saved one gets any address, coordinates, place ID, hours, event date, thumbnail or link it was missing, and nothing is overwritten. The feature print is stored as `Experience.featurePrint`.
- The "Already on your map" share state and the rejected-key card are designed (TMapMerged, TMapKeyRejected) and come in a later PR after design review.
- Thresholds are a first cut, to be tuned on a tagged set of real photos with the pre-filter work.



### Several experiences per photo, missing photos, merged sources (Dec 22)
Design: canvas version 1797921980-a362, handoff `exp-design/handoffs/scanning-A-C-handoff.md` (boards XDetailMulti, XPhotoViewerMulti, XDetailMissingPhoto, XDetailTwoPhotos, TMapMerged).
- **Extraction** returns a list: `{"experiences": [...]}` for Claude, Gemini and OpenAI, `GeneratedExperienceList` (`.maximumCount(5)`) on device. `ExtractedExperience.usable` keeps usable finds, each name once, at most 5. The pipeline saves each as its own `Experience` with the same `sourceAssetID`, and `Outcome.finds` says which were new and which merged.
- **Detail**: "Also in this photo" lists the other experiences first found in the same photo (rows push their detail; in the Map sheet they push inside the sheet). The Found row reads "From a photo · N found", or "From N photos" for a merged experience.
- **Photo viewer** pages through all of an experience's photos. With 2 or more experiences in the photo on screen, a bottom panel lists them ("Viewing" for the current one; the others open their detail). It hides while zoomed in.
- **Missing photo**: when the asset is gone and there's no saved thumbnail, `MissingPhotoPlaceholder` shows the `photo.missing` template SVG on #E9EBF3 (36 pt with "Photo no longer in your library" in detail, 20 pt in To-do and Search rows). `PhotoLibraryImages` checks and caches whether an asset still exists.
- **Merged sources**: `Experience.moreSourceAssetIDs` keeps later photos of the same experience; the detail photo pages between them with 7 pt dots.
- **Already on your map**: a share that only matched saved experiences shows `AppModel.mergeNotice` on the Map card for 4 s, naming what was filled in (`MergedField.sentence`), with View. Merges during a scan are silent.

### Several experiences per photo: review fixes

- Finds from one shared picture share `Experience.sharedImageID` ("share-<inbox id>"); `firstPictureID` groups
  "Also in this photo" and the viewer's panel for shared and library pictures alike.
- A shared picture stays the first page: a library photo merged in later goes to `moreSourceAssetIDs`
  (`hasSharedPicture`), so detail, viewer and "From 2 photos" agree.
- "Photo no longer in your library" only when access is full and the asset isn't found (`PhotoLibraryImages.isGone`).
  Nothing fetches assets while access is undecided, so no screen can bring up the iOS prompt.
- One photo's finds are deduplicated only when name, date and address all match, so a poster's two dates stay two.
- The viewer loads its panel once per page, resets zoom on a page change, and the detail pushes another experience
  only after the viewer has closed.

## Report an issue (design B)

- Detail's last card has "Report an issue" above "Delete experience"; To-do rows have it in the long-press menu.
- `ReportSheet` lists seven reasons (`ReportReason`), a details box (500 characters, placeholder follows the reason) and
  "Remove from exp.", which starts on for "Not a place or event" and "Same as another experience".
- Send saves an `ExperienceReport` (SwiftData, on this iPhone only): experience id, source photo id, reason, details,
  provider, date and whether it was removed. Nothing goes over the network.
- Removing pops back to the list and shows a 4 s toast with Undo (`ToastOverlay`, driven by `AppModel.toast`). Undo
  restores the experience from an `ExperienceSnapshot` and deletes the report. Keeping it shows "Thanks for the report."
- Reports are not used yet; the photo pre-filter (point 5) will read them.

### Report an issue: review fixes

- Toasts also show inside the Map's detail sheet (`.toastOverlay()` on the sheet). AppModel owns the 4 s timer and the
  VoiceOver announcement; overlays only display, so a closing sheet can't cut Undo short.
- Undo refreshes plans, as Send does.
- Each report keeps its own 256 px thumbnail (design: the footer's "with the photo" stays true after removal) and the
  provider that read the experience (`Experience.foundBy`, set by the pipeline; Apple when it stood in).
- Reset app deletes reports.
- UI tests can open a Map sheet with `-uitest.openOnMap <name>`.
- Toasts last 4 s; UI tests lengthen them with `-uitest.toastSeconds 15` so Undo can't expire on a slow simulator.
- Each report also keeps the experience's name and shared picture ID, so a rescan can skip a removed find.


### How far back: review fixes

- Going further back while a scan runs queues another pass (`startOrQueuePass`, `ScanStartPolicy`), so the older
  photos are read right after; the running pass had fetched with the old date.
- With Selected photos the range doesn't apply: every picked photo is read. Settings shows How far back only with full
  access (as onboarding does).
- `photoCount(since:)` and `oldestPhotoDate()` return nil unless exp. can read the library, so no screen can bring up
  the iOS prompt. Rows stay disabled until their counts are in.

## How far back (design D)

- `ScanRange` (1 month … All, default 6 months) and `Preferences.scanStartDate`. Onboarding's "How far back?" card
  (full access only) sets any range from today; Settings › Reading photos › How far back only goes further back, and
  the start date only ever moves earlier. People from before this setting keep the year they had.
- `PhotoScanner.startDate` feeds the fetch; `photoCount(since:)` gives the estimates (count × 1.2 s on Apple).
- Choosing "Allow full access" now stays on step 3 so the card can be set; Continue moves on.
- The cost sentence in the confirm alert comes with usage tracking (design F).

## Scan time, failures and retry (design E)

- `ScanClock`: a moving average of the last 20 photos; "Working out time left" until 20 are timed.
- The Map's scan card shows "Now on <Month> · <done> of <total> photos" and the time left. It shows while the map is
  empty, or while a scan the person asked for runs (`PhotoScanner.isPersonRequested`).
- "<n> photos couldn’t be read" shows on the Map once a scan ends with failures, until dismissed; only new failures
  bring it back (`scan.failedNoticeDismissedAt`). Review opens Couldn’t read in a sheet.
- Settings › Couldn’t read (`FailedPhotosView`) lists photos tried 3 times. Retry and Retry all read them at once
  through `PhotoScanner.retryNow`, outside the scan loop; a read shows a toast, a failure keeps the row with its new
  reason. Skip marks the photo read with nothing found. Photos gone from the library leave the list.
- Shared items that used their 3 tries are listed there too, under "Shared with exp." (`AppModel.failedShares`).
  Retry reads them at once (`retryShares`); swipe › Delete asks first, then removes them from the inbox for good. The
  Settings row and the Map card count photos and shares together ("4 items").

### Couldn't read: review fixes

- Photos deleted from the library leave Couldn't read when its count refreshes (full access only: with Selected
  photos a photo exp. can't see may still be there), so the Settings count, the Map card and the list agree.
- The list holds plain values (`FailedPhotoItem`), not SwiftData rows, so Skip or a deleted photo can't leave a cell
  holding a deleted model.
- The Map's Couldn't read sheet has its own `.toastOverlay()`; AppModel owns the toast's timer.
- Each failure keeps the provider that was asked (`ScannedPhoto.failedProvider`, `ShareRecord.provider`), and the
  reason names it. Older rows fall back to the provider chosen now.
- Shared items are a photo, a link or text (`ShareInbox.kind`). Text reads "Shared text, Dec 3" with a `text.quote`
  tile and "Delete this shared text?" (designer, note under SFailedShares).
- A failed manual retry keeps the photo or share with its tries unchanged (`ManualRetryPolicy`,
  `ShareImportLoop.retry`). `retryFailed` is gone; Retry and going further back use `startOrQueuePass`.
- Reset app also forgets shared items' tries (`share.records`).
- Retry deletes a row whose photo it can't find only with full access. Pruning runs at a run's start and end or
  when no scan is running, and Retry fetches its row again after the read, so no code writes to a deleted row.
- The list reloads after every retry result, so a failed retry shows its new reason.
- The Map card keeps a dismissed count for photos and one for shares (`FailedNoticeState`). Each count lowers its
  mark only once it has loaded.
- The scan loop keeps the provider only for `.counted` and `.transient` failures.
- Reset app cancels running retries, clears the card's dismissed counts and refreshes both failed counts.
- UI tests can seed Couldn't read with `-uitest.seedFailed YES`: two failed photos (IDs in no library) and a shared
  photo and link that failed 3 times. `FailedItemsUITests` takes the PR's screenshots from it.




## Cost, usage limit, pause, rescan and rejected key (design F)

- `Pricing` keeps list prices per model (Claude Opus 5.5 $4/$20, Gemini 3.6 Flash $0.75/$3.75 until Dec 31, 2026 then
  $1.50/$7.50, GPT-6 Luna $0.10/$0.50 per million tokens). Each remote response's `usage` is reported through
  `UsageSink` to `UsageLedger`, which keeps per-month, per-provider tallies in UserDefaults.
- Cost per photo is the running average re-priced at today's list price, seeded with a 1,600-in / 300-out photo.
- The monthly limit ($5 by default, or none) pauses paid reading before the next photo; the Map shows "Paused at your
  $5 limit" and raising the limit restarts the scan. Apple is never paused.
- Settings › Reading photos: Read photos with (prices, Add key, a confirmation sheet for paid providers with an optional
  rescan of photos with nothing found), Your API keys, Usage this month (after the first paid read), How far back,
  Couldn’t read, and Rescan photos (a confirmation dialog for photos with nothing found or all photos).
- A 401/403 (or Gemini's API_KEY_INVALID) stops the scan with `ScanStop.keyRejected`; the Map says "<Provider> didn’t
  accept your key" with Check key and Use Apple until a photo is read or the provider changes.

### Cost and rescan: review fixes

- A rejected key (401, 403, Gemini's API_KEY_INVALID) is rethrown before the Apple fallback, so the scan stops and
  the Map shows the key card (`ExperiencePipeline.fallsBackToApple`).
- The monthly limit is checked in the pipeline before every paid request: scans, shared items and Retry. It throws
  `ExtractionError.limitReached` (`ScanFailure.limitReached`): the scan stops, a share waits without using a try,
  and a retry leaves the photo as it was. Couldn't read's Retry shows "Paused at your $5 limit. exp. carries on
  January 1, or raise the limit in Settings > Usage." instead of trying (design: note under SFailedSheet).
- `Outcome.hadFinds` records that a photo had experiences, even when all were already saved. That is what marks a
  photo as "found", so "Photos with nothing found" doesn't re-read (and bill for) it. New finds are counted apart.
- Removing through a report, or deleting, remembers the find's name and photos (`RemovedFindStore`, key
  `removed.finds`). Reading the same photo again skips a find with a matching name. Undo forgets it.
- How far back's alert adds the paid provider's cost and the over-limit sentence, and its time uses the provider's
  speed (`ScanEstimate.goBackMessage`). Onboarding's estimate uses the provider's speed too.
- Rescan counts and resets only photos still in the library (or visible with Selected photos), 200 at a time.
- Remote requests no longer wait for connectivity: offline fails at once as `.offline`, so nothing hangs.
- Reset app clears `usage.*` and `removed.finds`.
- Apple stands in only for an error about the one request (`ScanFailure.counted`). Offline, a cancel, a rejected key,
  the limit, timeouts, 429 and 5xx stop and resume with the chosen provider, so Apple never finishes photos the person
  asked another provider to read.
- A rescan ends with `startOrQueuePass`, so a scan that started during the reset reads the reset rows in another pass.
- Shared items set the same key-rejected and limit state as photos (`noteShareStop`), and a read clears it. The paused
  card counts both: "<n> photos and <m> shared items are left to read with <Provider>…" (note under TMapPaused).
- Reset dates are written in full everywhere: "January 1".
- Reset app resets the live `UsageLedger`. Rescan counts are worked out off the main actor.
- An account out of credit stops like a rejected key (`ScanFailure.isOutOfCredit`): 402 from any provider, Claude's
  400 "credit balance is too low" or usage-limit reached, OpenAI's 429 insufficient_quota or credit_balance_exhausted,
  and Gemini's depleted prepayment credits. A plain 429 stays a rate limit.
- `AppModel.resumeReading()` clears the key and limit stops, carries on the scan and reads waiting shared items. It
  runs when the limit goes up, a key is replaced (Map or Your API keys), or the provider changes.
- UI tests can seed cost screens with `-uitest.seedUsage YES` (placeholder keys, never real ones, and some Claude
  and Gemini reading this month) and `-uitest.mapCard paused|keyRejected`. `CostUITests` takes the PR's screenshots.

## Photo tagging (developer builds only, Dec 22)

Settings › Developer › Photo tagging. Nigel corrects what exp. did with his photos and exports the corrections, with
the pictures, so the filter and the prompt can be improved. Everything is behind `#if DEBUG`: a Release build has no
model, screen or string of it. Tags never change how exp. scans.

- `PhotoTag` holds what the person said and `PhotoTrace` what exp. did (stage, words, every Vision label at 0.1 or above,
  the model's reply). Traces are written by `ExperiencePipeline.onTrace` while the mode is on. The raw reply is caught
  with a task-local `ModelOutputBox`.
- `PhotoTagging` is the store the screens read. Photos read before the mode was on have no trace, so opening Tag photos
  runs Vision and the filter on them again. It can't reach the extractors, so this never costs anything.
- Picking a new category changes the saved experience at once. "Not an experience" and "Add one exp. missed" are only
  for the export.
- `TagExporter` writes `README.md`, `photos.json` and the photos (1280 px, drawn again, so no EXIF) one at a time, and iOS
  zips the folder. Photos count as shared only when the share sheet says it finished.
- Shared pictures are only kept as a 360 px copy, so that's what the export has for them.
- The switch is kept by `PhotoTagging`, not `Preferences`: `@Observable` doesn't track a property inside `#if DEBUG`.

### Photo filter from a tagged batch (Dec 24)
- `PhotoFilter` decides which library photos the AI reads. A screenshot passes with 3 words. Any other photo passes only with no face in it, and then on a label for printed matter (0.30), a label for a shop or venue (0.15), or 5 words. `furniture`, `clothing`, `food`, `sign` and `building` are no longer reasons to pass. Shared pictures still skip the filter.
- Pictures of exp. itself never pass (`PhotoFilter.showsExp`), or the places on its own map and lists would be saved again. They're recognised from the text Vision reads: the tab bar, or wording only exp. uses. Changing that wording in the app means changing `expPhrases` too; a test in `scripts/tagging` checks they still match. Search results with the keyboard up have nothing to recognise, so those are left to the AI.
- Printed matter and shopfronts pass with no words at all: Vision reads nothing from some article pages and signs.
- Tuned and scored on the same batch, with few pictures worth keeping, so check it on new photos with `scripts/tagging/score_tags.py`. A poster with a face on it, photographed rather than screenshotted, is skipped; the script's "faces allowed" row shows what that costs.
- The extraction instructions say what to keep and skip. `FindKind` says what a find's name is. `watch` is a film, show or anime: saved under Film & TV, never looked up on the map, never merged with a place of the same name. `goods` are things on display with no shop or maker name, named by what they are: never looked up by that name, and merged only when the pictures match.
- Photos already read aren't read again by themselves: Settings › Rescan photos does that. Photo tagging keeps what the old filter saw for photos it judged (version 1 in the export), with no face check, so those need a rescan before `score_tags.py` can score them.

## Categories (Dec 26)
Design: canvas version 1798288056-c119, handoff `exp-design/handoffs/categories-handoff.md`.
- Bakery & dessert, Stay and Film & TV are new. Beauty is now Beauty & wellness, Concert is Concert & stage, and Museum & gallery is Culture. The stored values of the old ones didn't change. `searchWords` keeps the old names, and other words for a category, working in Search.
- **Film & TV has no place** (`ExperienceCategory.hasPlace`): no pin, distance, nudge, "Where" or directions. Read `mapCoordinate` and `shownAddress` for anything shown; `coordinate` and `address` are what's stored, so changing the category back restores the pin.
- `ExtractedExperience.resolvedCategory` keeps the category and `FindKind` in step, and the kind decides: `watch` is always film, and a "film" at a place is an event (a screening).
- `CategoryMove` moved experiences saved before this, once, before anything else runs at launch (`categories.movedToNew` in UserDefaults; Reset app keeps it). Everything with kind `watch` moves to Film & TV. It never touches one corrected in photo tagging.
- A share that was already saved says "Already in To-do" instead of "Already on your map" when the saved one has no pin.
- Jewelry's gem is the template image `category.gem`, because SF Symbols has none. Draw category glyphs with `CategoryGlyph`.
- UI tests: `-uitest.seedCategories YES`.

## Ask exp. in Search (Dec 26)
Design: canvas version 1798289199-7553, handoff `exp-design/handoffs/ask-exp-handoff.md`.
- **Who does what:** Apple's on-device model turns a question into an `AskDraft`. `AskQuery.init(draft:…)` checks the draft against the question. `AskFinder` finds the experiences and writes the sentence, so names, counts, distances, dates and hours never come from the model.
- **Saved text never reaches the model.** It is given the question and the one before it, so a saved name can't instruct it and a long chat can't outgrow it.
- **Plain words win.** `AskLexicon` reads kinds, "around here", days and "haven't tried" without the model. In English, the model's own idea of near, days and status is ignored: a wrong guess would hide results. In other languages the model decides.
- **Follow-ups** keep earlier conditions unless replaced. "Show me all my…" starts over.
- `AskChat` belongs to `AppModel` and lives in memory only. It keeps experience IDs, not the objects, so a deleted one leaves its card.
- The provider that reads photos doesn't matter: questions always use Apple's on-device model.
- UI tests: `-uitest.ask available` replaces only the model (`ScriptedAskInterpreter`). Simulators on CI don't have it, so how well the real model reads questions has to be checked on an iPhone.

## Ask exp. with Siri (Dec 26)

- Three App Shortcuts in `SiriIntents.swift`: find a kind nearby, ask a question, what's on this week. `SiriService` waits for the location and the model, and `SiriWriter` writes the sentence, with `AskFinder` doing the finding. Only the question uses the model.
- **Siri never brings up the location prompt.** Without a location, the answer is what was saved most recently.
- A question the model can't answer within 10 seconds opens Search with it, in a new chat.
- **The list is an intent of its own** (`SiriListIntent`), because buttons only work in a `SnippetIntent`. It gets the whole answer as JSON, so iOS can draw it again without exp. in memory.
- `SiriKind` repeats `ExperienceCategory.plural` as plain text: Xcode reads those titles from the source. A test keeps the two the same.
- CI has no Siri. Unit tests cover the answers and draw the list, and `-uitest.siri "question" -uitest.siriTap row|all` opens what a tap would. Whether Siri hears "exp." has to be checked on an iPhone.
