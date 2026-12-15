import ExpCore
import SwiftUI

/// Composition root wiring real iOS platform adapters and clean DI for SwiftUI and tests.
@MainActor
final class AppContainer {
    let repository: ExperienceRepository
    let secretStore: SecretStore
    let preferences: AppPreferencesStore
    let calendarService: CalendarSchedulingService
    let proximityService: ProximityMonitoringService
    let notificationScheduler: NotificationSchedulingService
    let mapViewModel: ExperienceMapViewModel
    let reminderPlanner = ReminderPlanner()

    private let photoSource: PhotoAssetSource
    private let ocrRecognizer: OCRTextRecognizer
    private let placeEnricher: PlaceEnricher

    init(
        repository: ExperienceRepository,
        secretStore: SecretStore,
        preferences: AppPreferencesStore,
        photoSource: PhotoAssetSource,
        ocrRecognizer: OCRTextRecognizer,
        placeEnricher: PlaceEnricher,
        calendarService: CalendarSchedulingService,
        proximityService: ProximityMonitoringService,
        notificationScheduler: NotificationSchedulingService
    ) {
        self.repository = repository
        self.secretStore = secretStore
        self.preferences = preferences
        self.photoSource = photoSource
        self.ocrRecognizer = ocrRecognizer
        self.placeEnricher = placeEnricher
        self.calendarService = calendarService
        self.proximityService = proximityService
        self.notificationScheduler = notificationScheduler
        self.mapViewModel = ExperienceMapViewModel(repository: repository)
    }

    static func live() -> AppContainer {
        let repository: ExperienceRepository
        if let container = try? SwiftDataExperienceRepository.makeDefaultContainer(inMemory: false) {
            repository = SwiftDataExperienceRepository(container: container)
        } else {
            repository = InMemoryExperienceRepository(seed: SampleExperienceFixtures.sampleSet())
        }
        let secretStore = KeychainSecretStore()
        let preferences = AppPreferencesStore(secretStore: secretStore)
        let scheduler = UNNotificationScheduler()
        let proximity = CoreLocationProximityService()

        return AppContainer(
            repository: repository,
            secretStore: secretStore,
            preferences: preferences,
            photoSource: PhotosLibraryAssetSource(),
            ocrRecognizer: VisionOCRRecognizer(),
            placeEnricher: MapKitPlaceEnricher(),
            calendarService: EventKitCalendarService(),
            proximityService: proximity,
            notificationScheduler: scheduler
        )
    }

    func makePhotoImportViewModel() -> PhotoImportViewModel {
        let pipeline = PhotoIngestionPipeline(
            source: photoSource,
            ocrRecognizer: ocrRecognizer,
            repository: repository
        )
        let extractor = MultimodalLLMExtractor(
            configuration: preferences.aiConfiguration,
            secretStore: secretStore
        )
        let coordinator = ExperienceIngestionCoordinator(
            extractor: extractor,
            placeEnricher: placeEnricher
        )
        return PhotoImportViewModel(
            pipeline: pipeline,
            coordinator: coordinator,
            repository: repository
        )
    }

    func syncRemindersAndGeofences(referenceDate: Date = Date()) async {
        let experiences = mapViewModel.allExperiences
        let geofences = reminderPlanner.selectGeofenceTargets(
            from: experiences,
            userLocation: mapViewModel.userCoordinate,
            preferences: preferences.reminders
        )
        proximityService.syncGeofences(geofences)

        let morningPayload = reminderPlanner.buildDailyMorningReminder(
            from: experiences,
            preferences: preferences.reminders,
            referenceDate: referenceDate
        )
        await notificationScheduler.scheduleDailyMorningReminder(morningPayload)

        if preferences.reminders.isWeeklyRoundupEnabled {
            let digest = reminderPlanner.buildWeeklyRoundup(
                from: experiences,
                userLocation: mapViewModel.userCoordinate,
                referenceDate: referenceDate
            )
            await notificationScheduler.scheduleWeeklyRoundup(
                digest,
                weekday: preferences.reminders.weeklyRoundupWeekday,
                hour: preferences.reminders.morningHour,
                minute: preferences.reminders.morningMinute
            )
        }
    }
}

struct RootExperienceShellView: View {
    let container: AppContainer

    @State private var showImportSheet = false
    @State private var showRoundupSheet = false
    @State private var showSettingsSheet = false
    @State private var importViewModel: PhotoImportViewModel?
    @State private var upcomingCalendarSlots: [CalendarSlot] = []

    var body: some View {
        ExperienceMapView(
            viewModel: container.mapViewModel,
            onOpenImport: {
                importViewModel = container.makePhotoImportViewModel()
                showImportSheet = true
            },
            onOpenRoundup: {
                Task {
                    if container.preferences.ingestion.isCalendarEnabled {
                        upcomingCalendarSlots = await container.calendarService.fetchUpcomingSlots(from: Date(), days: 7)
                    }
                    showRoundupSheet = true
                }
            },
            onOpenSettings: {
                showSettingsSheet = true
            }
        )
        .sheet(item: Binding(
            get: { container.mapViewModel.selectedExperience },
            set: { newValue in
                if newValue == nil { container.mapViewModel.clearSelection() }
            }
        )) { experience in
            let distance = experience.location.flatMap { loc in
                container.mapViewModel.userCoordinate?.distanceMeters(to: loc.coordinate)
            }
            ExperienceDetailSheet(
                experience: experience,
                distanceMeters: distance,
                calendarService: container.calendarService,
                onKeywordTap: { keyword in
                    container.mapViewModel.applyKeywordFilter(keyword)
                },
                onStatusChange: { newStatus in
                    Task {
                        await container.mapViewModel.updateStatus(for: experience, to: newStatus)
                        await container.syncRemindersAndGeofences()
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showImportSheet) {
            if let importViewModel {
                PhotoImportSheet(
                    viewModel: importViewModel,
                    preferences: container.preferences.ingestion,
                    userLocation: container.mapViewModel.userCoordinate,
                    onExperienceSaved: { saved in
                        Task {
                            await container.mapViewModel.upsert(saved)
                            await container.syncRemindersAndGeofences()
                            container.mapViewModel.select(saved)
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showRoundupSheet) {
            RoundupSheetView(
                experiences: container.mapViewModel.allExperiences,
                userLocation: container.mapViewModel.userCoordinate,
                plannedEvents: upcomingCalendarSlots,
                referenceDate: Date(),
                onSelectExperience: { experience in
                    container.mapViewModel.select(experience)
                }
            )
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsView(
                preferences: container.preferences,
                onRemindersChanged: {
                    Task { await container.syncRemindersAndGeofences() }
                }
            )
        }
        .task {
            await container.mapViewModel.load(seedIfEmpty: true)
            await container.syncRemindersAndGeofences()
        }
    }
}
