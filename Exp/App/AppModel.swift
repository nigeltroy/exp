import Foundation
import SwiftUI
import UserNotifications
import Observation
import SwiftData
import UIKit
import CoreLocation

/// App-wide services, created once and shared through the environment.
@Observable
final class AppModel {
    let preferences: Preferences
    let permissions: PermissionCenter
    let location: LocationService
    let scanner: PhotoScanner
    let usage: UsageLedger
    /// Questions in Search. Here rather than in the tab, so it lasts as long as the app.
    let ask: AskChat
    let container: ModelContainer
    #if DEBUG
    /// Settings › Developer › Photo tagging.
    let tagging: PhotoTagging
    #endif

    @ObservationIgnored let pipeline: ExperiencePipeline
    @ObservationIgnored let nearby = NearbyMonitor()
    @ObservationIgnored private var isImportingShares = false
    @ObservationIgnored private var planTask: Task<Void, Never>?
    @ObservationIgnored private var planVersion = 0

    var selectedTab: AppTab = .map
    /// What To-do has pushed. Tapping a notification sets it.
    var todoPath: [Experience] = []

    /// Shared items waiting to be read (shown on the Map card while > 0).
    private(set) var importingCount = 0

    /// A confirmation at the bottom of the screen (see `ToastOverlay`). AppModel owns its 4 s timer and the VoiceOver
    /// announcement, so overlays on several layers (the app, a sheet) only display it and a closing sheet can't
    /// cut it short.
    var toast: ToastMessage? {
        didSet {
            guard let toast, toast != oldValue else { return }
            AccessibilityNotification.Announcement(toast.text).post()
            Task { [weak self] in
                try? await Task.sleep(for: max(Self.toastDuration, toast.duration ?? .zero))
                if self?.toast == toast { self?.toast = nil }
            }
        }
    }

    /// Sheets showing their own toast overlay. While one is open, the app's overlay (under the sheet) stays empty, so
    /// the toast is drawn once, on top.
    var sheetToastHosts = 0

    /// 4 s. UI tests can lengthen it (`-uitest.toastSeconds 15`) so a slow simulator doesn't miss Undo.
    private static var toastDuration: Duration {
        #if DEBUG
        let seconds = UserDefaults.standard.double(forKey: "uitest.toastSeconds")
        if seconds > 0 { return .seconds(seconds) }
        #endif
        return .seconds(4)
    }

    /// A shared item that was already saved: the Map card says so for 4 seconds ("Already on your map", or "Already in
    /// To-do" when it has no pin).
    /// Merges during a photo scan are silent.
    struct MergeNotice: Equatable {
        let experience: Experience
        let title: String
        let sentence: String
        let shownAt: Date

        /// `experience` is the saved one, after the merge added `filled` to it.
        init(experience: Experience, filled: [MergedField], shownAt: Date = .now) {
            let onMap = experience.mapCoordinate != nil
            self.experience = experience
            title = onMap ? "Already on your map" : "Already in To-do"
            sentence = MergedField.sentence(filled, name: experience.name, onMap: onMap)
            self.shownAt = shownAt
        }
    }

    var mergeNotice: MergeNotice? {
        didSet {
            guard let notice = mergeNotice else { return }
            Task { [weak self] in
                try? await Task.sleep(for: Self.toastDuration)
                if self?.mergeNotice == notice { self?.mergeNotice = nil }
            }
        }
    }

    private func noteMerge(_ outcome: ExperiencePipeline.Outcome) {
        guard let merge = outcome.onlyMerge else { return }
        mergeNotice = MergeNotice(experience: merge.experience, filled: merge.filled)
    }

    init(container: ModelContainer, preferences: Preferences = Preferences()) {
        self.container = container
        self.preferences = preferences
        self.permissions = PermissionCenter()
        self.location = LocationService()
        self.scanner = PhotoScanner()
        self.usage = UsageLedger()
        self.pipeline = ExperiencePipeline(preferences: preferences)
        // The same set as Search: past events follow To-do's Past filter.
        let saved = { (try? container.mainContext.fetch(FetchDescriptor<Experience>())) ?? [] }
        self.ask = AskChat(
            interpreter: Self.askInterpreter,
            location: AskChat.Location(location),
            hiddenPast: { preferences.showPastEvents ? [] : saved().filter { $0.isPast() } },
            experiences: { preferences.showPastEvents ? saved() : saved().filter { !$0.isPast() } }
        )
        #if DEBUG
        self.tagging = PhotoTagging(container: container)
        #endif

        scanner.configure(container: container, pipeline: pipeline) { [weak location] in location?.lastLocation }
        scanner.isEnabled = { [weak preferences] in preferences?.photosEnabled ?? true }
        scanner.homeLocation = { [weak preferences] in preferences?.homeLocation?.location }
        scanner.startDate = { [weak preferences] in preferences?.scanStartDate ?? ScanRange.default.startDate() }
        scanner.provider = { [weak preferences] in preferences?.aiProvider ?? .apple }
        scanner.limitReachedUntil = { [weak preferences, weak usage] in
            guard let preferences, let usage else { return nil }
            return usage.pausedUntil(for: preferences.aiProvider)
        }
        scanner.totalSpend = { [weak usage] in usage?.totalSpend ?? 0 }
        // Checked before every paid request, so shared items and Retry stop at the limit too.
        pipeline.limitReachedUntil = { [weak usage] provider in usage?.pausedUntil(for: provider) }
        usage.listen()
        #if DEBUG
        pipeline.onTrace = { [weak tagging] key, trace in tagging?.note(trace, for: key) }
        tagging.onExperiencesChanged = { [weak self] in
            guard let self else { return }
            Task { await self.refreshPlans() }
        }
        #endif
        nearby.onArrival = { [weak self] id in
            guard let self else { return }
            Task { await self.arrived(at: id) }
        }
    }

    private static var askInterpreter: any AskInterpreter {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "uitest.ask") == "available" { return ScriptedAskInterpreter() }
        #endif
        return AppleAskInterpreter()
    }

    /// Launch work that never shows a permission prompt.
    func bootstrap() async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "uitest.seedExperiences") { seedForUITests() }
        if UserDefaults.standard.bool(forKey: "uitest.seedCategories") { seedCategoriesForUITests() }
        if let seed = UserDefaults.standard.string(forKey: "uitest.seedAsk") { seedAskForUITests(near: seed != "far") }
        if UserDefaults.standard.bool(forKey: "uitest.seedFailed") { seedFailedForUITests() }
        if UserDefaults.standard.bool(forKey: "uitest.seedUsage") { seedUsageForUITests() }
        if let card = UserDefaults.standard.string(forKey: "uitest.scanCard") {
            scanner.seedScanningForUITests(rescanning: card == "rescanning")
        }
        if UserDefaults.standard.bool(forKey: "uitest.seedMissingPhoto") { seedMissingPhotoForUITests() }
        if UserDefaults.standard.bool(forKey: "uitest.seedTagging") { tagging.seedForUITests() }
        #endif
        await permissions.refresh()
        // Before shared items are read, which can take a while: clears what an older version left planned.
        await refreshPlans()
        if preferences.hasCompletedOnboarding {
            scanner.start()
            location.startUpdating()
        }
        await importSharedItems()
        await refreshPlans()
        BackgroundWork.scheduleRefresh()
    }

    func sceneDidBecomeActive() async {
        await permissions.refresh()
        location.refresh()
        if preferences.hasCompletedOnboarding { scanner.start() }
        await importSharedItems()
        await refreshPlans()
    }

    func sceneDidEnterBackground() {
        if scanner.isScanning || scanner.phase == .idle { BackgroundWork.scheduleScan() }
    }

    /// Ends onboarding and lands on the Map tab. Photos are read from the last 6 months, counted from now.
    func completeOnboarding() {
        preferences.chooseScanRange(.default)
        preferences.hasCompletedOnboarding = true
        scanner.start()
        location.startUpdating()
        Task { await refreshPlans() }
    }

    // MARK: Developer reset

    /// Developer builds only: puts exp. back to a fresh install, so the next screen is onboarding.
    /// Deletes saved experiences and scan progress, API keys, scheduled digests and watched regions,
    /// and every preference. iOS permissions can't be reset by an app; they stay as they are.
    func resetForDevelopment() async {
        // Retries are cancelled and awaited first, so none saves a find after the delete below.
        await scanner.cancelRetries()
        let shareTasks = Array(shareRetryTasks.values)
        shareTasks.forEach { $0.cancel() }
        for task in shareTasks { await task.value }
        shareRetryTasks = [:]
        lastShareRetryTask = nil
        retryingShares = []
        await scanner.cancel()
        #if DEBUG
        await tagging.reset()
        #endif
        ask.close()
        let context = container.mainContext
        try? context.delete(model: Experience.self)
        try? context.delete(model: ScannedPhoto.self)
        try? context.delete(model: ExperienceReport.self)
        try? context.save()
        DefaultsShareRecordStore.removeAll()
        usage.reset()
        UserDefaults.standard.removeObject(forKey: RemovedFindStore.key)
        for key in ["scan.failedNoticeDismissedAt", "scan.failedNotice.photos", "scan.failedNotice.shares"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        for provider in AIProvider.keyed { try? KeychainStore.shared.removeKey(for: provider) }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        nearby.watch([], radius: 0)
        todoPath = []
        selectedTab = .map
        location.stopUpdating()
        preferences.resetToDefaults()
        // iOS keeps its permissions after a reset (only deleting the app clears them), so start
        // every source off: onboarding turns Photos on, and Settings the rest, instead of
        // silently reusing the old answer.
        preferences.photosEnabled = false
        preferences.calendarEnabled = false
        preferences.googleCalendarEnabled = false
        scanner.refreshFailedCount()
        refreshFailedShares()
        // Waits for a plan already running, which may have read what was deleted, then clears what it left.
        await refreshPlans()
        for key in [Self.nudgeLogKey, PlaceLookups.key] { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// After Home is set: tries again to place experiences that have no coordinates, searching around home.
    func placeExperiencesWithoutLocation() async {
        guard let home = preferences.homeLocation?.location else { return }
        let context = container.mainContext
        // A film has no place, and goods with no name can't be searched for.
        let named = FindKind.place.rawValue
        let unplaced = (try? context.fetch(FetchDescriptor<Experience>(predicate: #Predicate<Experience> { $0.latitude == nil && $0.kindRaw == named }))) ?? []
        for experience in unplaced where experience.category.hasPlace {
            let query = ExtractedExperience(isExperience: true, name: experience.name, summary: experience.summary,
                                            category: experience.categoryRaw, address: experience.address ?? "",
                                            openingHours: "", eventDate: "")
            guard let place = await PlaceResolver.resolve(query, near: nil, home: home) else { continue }
            experience.latitude = place.coordinate.latitude
            experience.longitude = place.coordinate.longitude
            if experience.address == nil { experience.address = place.address }
            if experience.placeID == nil { experience.placeID = place.identifier }
        }
        try? context.save()
        await refreshPlans()
    }

    // MARK: Notifications

    private static let nudgeLogKey = "nudges.log"

    private var nudgeLog: NudgeLog {
        get { UserDefaults.standard.decoded(forKey: Self.nudgeLogKey) ?? NudgeLog() }
        set { UserDefaults.standard.encode(newValue, forKey: Self.nudgeLogKey) }
    }

    /// A calendar is on under Sources, and iOS lets exp. read it.
    var hasCalendarSource: Bool {
        permissions.calendar == .granted
            && (preferences.calendarEnabled || (preferences.googleCalendarEnabled && !preferences.googleAccountIDs.isEmpty))
    }

    /// The notifications that are really on, given what iOS allows.
    var activeNotifications: ActiveNotifications {
        ActiveNotifications(preferences.notifications, notifications: permissions.notifications, location: location.access,
                            hasCalendar: hasCalendarSource)
    }

    /// Plans the digests and the watched places again. Call when experiences, settings or calendars change. Runs one
    /// at a time, and one that a newer call has overtaken does nothing.
    func refreshPlans() async {
        planVersion += 1
        let version = planVersion
        let previous = planTask
        let task = Task {
            await previous?.value
            guard version == planVersion else { return }
            await plan()
        }
        planTask = task
        await task.value
    }

    private func plan() async {
        // iOS may have started exp. in the background, where nothing has read these yet.
        await permissions.refresh()
        location.refresh()
        nearby.start()
        let context = container.mainContext
        let open = (try? context.fetch(FetchDescriptor<Experience>(predicate: #Predicate<Experience> { !$0.isDone }))) ?? []
        let now = Date.now
        let settings = preferences.notifications
        let active = activeNotifications
        let here = NearbyRules.newest(location.lastLocation, nearby.lastKnownLocation)

        let watched = active.nearby && !location.isApproximate
            ? NearbyRules.watched(open.compactMap(\.nearbyPlace), near: here, current: nearby.watchedIDs, settings: settings,
                                  log: nudgeLog, now: now)
            : []
        nearby.watch(watched, radius: settings.nearby.distance.meters)

        var digests = DigestPlanner(settings: settings, active: active, items: open.map(DigestPlanner.Item.init), plans: [])
        if active.anyDigest, active.plans, let calendars = CalendarSources.calendars(
            in: permissions.eventStore,
            apple: preferences.calendarEnabled,
            google: preferences.googleCalendarEnabled,
            googleAccountIDs: Set(preferences.googleAccountIDs)
        ) {
            digests.plans = await CalendarPlans.load(from: permissions.eventStore, calendars: calendars, start: now,
                                                     end: digests.horizon(now: now), near: here,
                                                     home: preferences.homeLocation?.location)
        }
        await NotificationSender.replacePending(prefixes: [DigestPlanner.morningPrefix, DigestPlanner.weeklyPrefix],
                                                with: digests.notifications(now: now))
    }

    /// iOS says the iPhone is near a watched place. Everything is checked again: the place may be done or deleted, or the
    /// settings changed, since it was watched.
    private func arrived(at id: UUID) async {
        await permissions.refresh()
        location.refresh()
        let now = Date.now
        let settings = preferences.notifications
        guard activeNotifications.nearby, let experience = experience(id), let place = experience.nearbyPlace,
              NearbyRules.shouldNudge(place, settings: settings, log: nudgeLog, now: now)
        else { return }
        nudgeLog.note(id, at: now)
        await NotificationSender.sendNow(PlannedNotification(
            identifier: "nearby.\(id.uuidString)",
            title: "Nearby",
            body: NearbyRules.body(name: experience.name, summary: experience.summary, category: experience.category,
                                   verb: experience.source.verb, openingHours: experience.openingHours),
            date: now,
            experienceID: id
        ))
        // It's quiet for 30 days now, so another place can be watched instead.
        await refreshPlans()
    }

    private func experience(_ id: UUID) -> Experience? {
        try? container.mainContext.fetch(FetchDescriptor<Experience>(predicate: #Predicate<Experience> { $0.id == id })).first
    }

    /// A tapped notification: the experience it names, or To-do when it names several or that one is gone.
    func openNotification(experienceID: UUID?) {
        guard preferences.hasCompletedOnboarding else { return }
        UIApplication.shared.dismissSheets()
        selectedTab = .todo
        todoPath = experienceID.flatMap(experience).map { [$0] } ?? []
    }

    // MARK: Share extension inbox

    /// Reads everything the share extension queued while the app was closed.
    func importSharedItems() async {
        guard !isImportingShares else { return }
        refreshFailedShares()
        let records = DefaultsShareRecordStore()
        // Items waiting out the hour, or given up on after 3 tries, aren't read now, so they don't show as importing.
        let items = ShareImportLoop.due(ShareInbox.pending(), store: records)
        guard !items.isEmpty else { return }
        isImportingShares = true
        importingCount = items.count
        defer {
            isImportingShares = false
            importingCount = 0
        }

        await ShareImportLoop.run(
            items,
            store: records,
            read: { item in
                do {
                    let outcome = try await readShare(item)
                    scanner.noteShareRead()
                    noteMerge(outcome)
                } catch ShareImportLoop.ReadError.failed(let failure, let provider) {
                    scanner.noteShareStop(failure, provider: provider.flatMap(AIProvider.init(rawValue:)) ?? preferences.aiProvider)
                    throw ShareImportLoop.ReadError.failed(failure, provider: provider)
                }
            },
            remove: { ShareInbox.remove($0) },
            onHandled: { importingCount -= 1 }
        )
        refreshFailedShares()
    }

    /// Reads one shared item into experiences. Throws `ShareImportLoop.ReadError`.
    private func readShare(_ item: ShareInbox.Item) async throws -> ExperiencePipeline.Outcome {
        let context = container.mainContext
        do {
            if let data = ShareInbox.imageData(for: item), let image = UIImage(data: data) {
                return try await pipeline.process(
                    image: image,
                    source: .shared,
                    sharedImageID: "share-\(item.id.uuidString)",
                    capturedAt: item.createdAt,
                    sharedText: item.text,
                    url: item.url,
                    nearby: location.lastLocation,
                    skipPrefilter: true,
                    into: context
                )
            }
            return try await pipeline.process(sharedText: item.text, url: item.url, nearby: location.lastLocation, into: context)
        } catch ExtractionError.modelUnavailable {
            throw ShareImportLoop.ReadError.modelUnavailable
        } catch {
            throw ShareImportLoop.ReadError.failed(ScanFailure(error), provider: pipeline.activeProvider.rawValue)
        }
    }

    // MARK: Shared items that couldn't be read

    /// Shared items tried 3 times: kept, never tried automatically, listed in Settings › Couldn’t read.
    private(set) var failedShares: [ShareInbox.Item] = []
    /// Shared items still to be read automatically (not given up on): the Map's paused card counts them.
    private(set) var waitingShares = 0
    /// Shared items being tried again right now.
    private(set) var retryingShares: Set<UUID> = []
    /// Every share Retry asked for, each waiting for the one before. Each removes itself when done.
    @ObservationIgnored private var shareRetryTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastShareRetryTask: Task<Void, Never>?
    /// False until the shared items are first read at launch: the Map card waits for it.
    private(set) var hasLoadedFailedShares = false

    func refreshFailedShares() {
        let records = DefaultsShareRecordStore()
        let pending = ShareInbox.pending()
        failedShares = pending
            .filter { records.record(for: $0.id).tries >= ShareImportPolicy.maxAttempts }
            .sorted { $0.createdAt > $1.createdAt }
        waitingShares = pending.count - failedShares.count
        hasLoadedFailedShares = true
    }

    /// Retry or Retry all: reads these shared items now. `onResult` gets the names of new experiences, or nil
    /// when it failed again (the item stays).
    func retryShares(_ ids: [UUID], onResult: @escaping ([String]?) -> Void) {
        let items = failedShares.filter { ids.contains($0.id) && !retryingShares.contains($0.id) }
        guard !items.isEmpty else { return }
        retryingShares.formUnion(items.map(\.id))
        let previous = lastShareRetryTask
        let id = UUID()
        let task = Task {
            await previous?.value
            defer { shareRetryTasks[id] = nil }
            let records = DefaultsShareRecordStore()
            for item in items {
                guard !Task.isCancelled else { break }
                var names: [String] = []
                let read = await ShareImportLoop.retry(item, store: records, read: { item in
                    names = try await readShare(item).newExperiences.map(\.name)
                }, remove: { ShareInbox.remove($0) })
                guard !Task.isCancelled else { break }
                onResult(read ? names : nil)
                retryingShares.remove(item.id)
                refreshFailedShares()
            }
            await refreshPlans()
        }
        shareRetryTasks[id] = task
        lastShareRetryTask = task
    }

    /// The person fixed what stopped reading (raised the limit, replaced the key, changed provider): clear both
    /// stops, carry on the scan, and read waiting shared items now. If it still can't, they set the state again.
    func resumeReading() {
        scanner.noteShareRead()
        scanner.startOrQueuePass()
        Task { await importSharedItems() }
    }

    /// Swipe › Delete: removes a shared item for good.
    func deleteShare(_ item: ShareInbox.Item) {
        ShareInbox.remove(item)
        DefaultsShareRecordStore().set(nil, for: item.id)
        refreshFailedShares()
    }
}

#if DEBUG
extension AppModel {
    /// UI tests (`-uitest.seedFailed YES`): two photos and two shared items that failed 3 times, for Couldn’t
    /// read. The photo IDs aren't in any library; without full access they stay listed (nothing can tell they're gone).
    func seedFailedForUITests() {
        let context = container.mainContext
        try? context.delete(model: ScannedPhoto.self)
        let now = Date.now
        let download = ScannedPhoto(localIdentifier: "uitest-failed-icloud", record: PhotoRecord(
            isFinished: false, failedAttempts: ScanRetryPolicy.maxAttempts,
            lastError: ScannedPhoto.loadFailurePrefix + ": offline", scannedAt: now))
        let provider = ScannedPhoto(localIdentifier: "uitest-failed-provider", record: PhotoRecord(
            isFinished: false, failedAttempts: ScanRetryPolicy.maxAttempts, lastError: "providerHTTP(status: 500)",
            scannedAt: now.addingTimeInterval(-60)))
        provider.failedProvider = AIProvider.claude.rawValue
        context.insert(download)
        context.insert(provider)
        try? context.save()

        let records = DefaultsShareRecordStore()
        for item in ShareInbox.pending() { ShareInbox.remove(item) }
        DefaultsShareRecordStore.removeAll()
        let swatch = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { context in
            UIColor(red: 1, green: 0.42, blue: 0.21, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        }.jpegData(compressionQuality: 0.8)
        try? ShareInbox.save(imageJPEG: swatch, text: nil, url: nil)
        try? ShareInbox.save(imageJPEG: nil, text: nil, url: URL(string: "https://example.com/event"))
        for item in ShareInbox.pending() {
            records.set(ShareRecord(tries: ShareImportPolicy.maxAttempts, stops: 0, lastTried: now,
                                    provider: AIProvider.claude.rawValue), for: item.id)
        }
        scanner.refreshFailedCount(prune: false)
        refreshFailedShares()
    }

    /// UI tests (`-uitest.seedUsage YES`): placeholder keys (not real ones) for Claude and Gemini, and some
    /// Claude reading this month, so Usage and the provider screens have something to show.
    /// `-uitest.mapCard paused|keyRejected` puts the Map in that state, as a shared item hitting it would.
    func seedUsageForUITests() {
        for provider in [AIProvider.claude, .gemini] {
            try? KeychainStore.shared.setKey("uitest-placeholder-not-a-key", for: provider)
        }
        usage.reset()
        // No shared item left from another test may be sent with a placeholder key.
        for item in ShareInbox.pending() { ShareInbox.remove(item) }
        DefaultsShareRecordStore.removeAll()
        for _ in 0..<120 { usage.record(.claude, TokenUsage(inputTokens: 1_600, outputTokens: 180)) }
        for _ in 0..<12 { usage.record(.gemini, TokenUsage(inputTokens: 1_500, outputTokens: 160)) }
        switch UserDefaults.standard.string(forKey: "uitest.mapCard") {
        case "paused":
            // About $1.20 spent against a $1 limit, and one shared link waiting: it stops at the limit unsent.
            usage.monthlyLimit = 1
            try? ShareInbox.save(imageJPEG: nil, text: nil, url: URL(string: "https://example.com/market"))
            refreshFailedShares()
            scanner.noteShareStop(.limitReached(until: usage.startOfNextMonth()), provider: preferences.aiProvider)
        case "keyRejected":
            scanner.noteShareStop(.keyRejected, provider: preferences.aiProvider)
        default:
            break
        }
    }

    /// UI tests (`-uitest.seedMissingPhoto YES`): an experience whose source photo isn't in the library, for the
    /// placeholder (shown only with full access).
    func seedMissingPhotoForUITests() {
        let context = container.mainContext
        let gone = Experience(name: "Paper Lantern", summary: "Tea house", category: .cafe, source: .photo,
                              sourceAssetID: "uitest-missing-asset/L0/001")
        context.insert(gone)
        try? context.save()
    }

    /// UI tests (`-uitest.seedCategories YES`): a stay, a bakery, a museum and a film, replacing whatever is saved.
    /// The film has coordinates, which must not show.
    func seedCategoriesForUITests() {
        let context = container.mainContext
        try? context.delete(model: Experience.self)
        let poster = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 240)).image { context in
            UIColor(red: 0.16, green: 0.22, blue: 0.48, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 360, height: 240))
            UIColor(red: 0.08, green: 0.12, blue: 0.3, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 156, width: 360, height: 84))
            UIColor(red: 1, green: 0.84, blue: 0.42, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 220, y: 30, width: 76, height: 76))
            UIColor(red: 1, green: 0.42, blue: 0.21, alpha: 1).setFill()
            context.fill(CGRect(x: 80, y: 60, width: 28, height: 96))
        }.jpegData(compressionQuality: 0.8)
        context.insert(Experience(name: "Fernhill Cabins", summary: "Lakeside cabins", category: .stay,
                                  address: "8 Fernhill Rd", coordinate: .init(latitude: 43.6700, longitude: -79.3700), source: .shared))
        context.insert(Experience(name: "Sable & Rye", summary: "Bakery", category: .bakery,
                                  coordinate: .init(latitude: 43.6560, longitude: -79.3900), source: .photo))
        context.insert(Experience(name: "Marlowe Rings", summary: "Ring brand", category: .jewelry,
                                  coordinate: .init(latitude: 43.6600, longitude: -79.3500), source: .screenshot))
        context.insert(Experience(name: "Halden House", summary: "Design collection", category: .culture,
                                  coordinate: .init(latitude: 43.6450, longitude: -79.3650), source: .photo))
        let film = Experience(name: "The Last Lighthouse", summary: "Film to watch", category: .film,
                              address: "2 Nowhere St", coordinate: .init(latitude: 43.6500, longitude: -79.3400),
                              source: .screenshot, thumbnail: poster)
        film.kind = .watch
        context.insert(film)
        try? context.save()
        // `-uitest.sharedAgain YES`: as if the film had just been shared a second time.
        if UserDefaults.standard.bool(forKey: "uitest.sharedAgain") { mergeNotice = MergeNotice(experience: film, filled: []) }
    }

    /// UI tests (`-uitest.seedAsk near|far`): made-up places around `-uitest.here 43.66,-79.36`, for questions in
    /// Search. `far` leaves out the restaurants within 2 km.
    func seedAskForUITests(near: Bool) {
        let context = container.mainContext
        try? context.delete(model: Experience.self)
        func add(_ name: String, _ category: ExperienceCategory, meters: Double, address: String? = nil, hours: String? = nil,
                 date: Date? = nil, isDone: Bool = false) {
            // Due north, where a degree is about 111 km.
            let experience = Experience(name: name, summary: category.label, category: category, address: address,
                                        coordinate: .init(latitude: 43.66 + meters / 111_111, longitude: -79.36),
                                        openingHours: hours, eventDate: date, source: .photo)
            experience.isDone = isDone
            context.insert(experience)
        }
        if near {
            add("Saltwick Kitchen", .restaurant, meters: 350, address: "12 Pier Rd, Northgate", hours: "Tue\u{2013}Sun 5\u{2013}11 PM")
            add("Juniper Table", .restaurant, meters: 900)
        }
        add("Marrow Kitchen", .restaurant, meters: 3_400, address: "80 Mill St, Northgate")
        add("Osteria Lume", .restaurant, meters: 4_100)
        add("Tamarind Row", .restaurant, meters: 5_600)
        add("Copper Spoon", .restaurant, meters: 6_200)
        add("Fig & Ember", .restaurant, meters: 7_300)
        add("Old Mill Diner", .restaurant, meters: 2_600, isDone: true)
        add("Kiln Coffee", .cafe, meters: 1_500)
        let weekend = AskDates.thisWeekend.days(now: .now, calendar: .current)
        add("Harbour Lights Fair", .market, meters: 1_200, date: weekend.upperBound.addingTimeInterval(-6 * 3600))
        try? context.save()
    }

    /// UI tests (`-uitest.seedExperiences YES`): a known set of experiences, replacing whatever is saved.
    func seedForUITests() {
        let context = container.mainContext
        try? context.delete(model: Experience.self)
        let day: TimeInterval = 24 * 3600
        let swatch = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { context in
            UIColor(red: 0.12, green: 0.23, blue: 1, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
            UIColor.white.setFill()
            context.fill(CGRect(x: 100, y: 150, width: 100, height: 100))
        }.jpegData(compressionQuality: 0.8)
        context.insert(Experience(name: "Corduroy Lounge", summary: "Sticky date puddings", category: .restaurant,
                                  address: "1012 Queen St E", coordinate: .init(latitude: 43.6626, longitude: -79.3375),
                                  source: .screenshot, thumbnail: swatch))
        context.insert(Experience(name: "Emily Gao", summary: "Ring brand", category: .jewelry,
                                  eventDate: Date.now.addingTimeInterval(-5 * day), source: .screenshot, thumbnail: swatch))
        context.insert(Experience(name: "Harbourfront Jazz", summary: "Jazz concert", category: .concert,
                                  coordinate: .init(latitude: 43.6387, longitude: -79.3816),
                                  eventDate: Date.now.addingTimeInterval(-10 * day), source: .shared))
        context.insert(Experience(name: "Winter Night Market", summary: "Night market", category: .market,
                                  coordinate: .init(latitude: 43.6505, longitude: -79.3592),
                                  eventDate: Date.now.addingTimeInterval(10 * day), source: .shared))
        // Two finds from one shared picture ("Also in this photo").
        for (name, summary) in [("Hollow Oak", "Furniture store"), ("Bread & Butter", "Bakery")] {
            let find = Experience(name: name, summary: summary, category: name == "Hollow Oak" ? .furniture : .bakery,
                                  source: .shared, thumbnail: swatch)
            find.sharedImageID = "share-uitest"
            context.insert(find)
        }
        try? context.save()
    }
}
#endif
