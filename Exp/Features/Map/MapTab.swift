import SwiftUI
import SwiftData
import MapKit

/// Full-screen map centred on the user, glass wordmark and locate button, and a status card above the tab bar.
struct MapTab: View {
    @Environment(AppModel.self) private var model
    @Environment(PhotoScanner.self) private var scanner
    @Environment(LocationService.self) private var location
    @Environment(Preferences.self) private var preferences
    @Environment(UsageLedger.self) private var usage
    @Query(filter: #Predicate<Experience> { !$0.isDone }, sort: \Experience.createdAt, order: .reverse)
    private var allExperiences: [Experience]

    /// Follows To-do's Past filter: past concerts and events are hidden unless it's on.
    private var experiences: [Experience] {
        preferences.showPastEvents ? allExperiences : allExperiences.filter { !$0.isPast() }
    }

    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selected: Experience?
    /// Where the map opens when there's no location yet and nothing saved: the user's country.
    @State private var fallback: MapCameraPosition = .rect(.world)
    /// The failed counts when "<n> items couldn’t be read" was last dismissed: it shows again only for new ones.
    @AppStorage("scan.failedNotice.photos") private var dismissedPhotos = 0
    @AppStorage("scan.failedNotice.shares") private var dismissedShares = 0
    @State private var showFailed = false
    @State private var mapSheet: MapSheet?

    private enum MapSheet: String, Identifiable {
        case usage, replaceKey, provider
        var id: String { rawValue }
    }

    var body: some View {
        Map(position: $position, selection: $selected) {
            UserAnnotation()
            ForEach(experiences) { experience in
                if let coordinate = experience.mapCoordinate {
                    Annotation(experience.name, coordinate: coordinate, anchor: .bottom) {
                        ExperiencePin(category: experience.category)
                    }
                    .tag(experience)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .overlay(alignment: .top) { topBar }
        .safeAreaInset(edge: .bottom) {
            if cardState != .hidden {
                statusCard
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth, value: cardState)
        // After retries bring the count down, only failures beyond the new count show the card again.
        .onChange(of: scanner.failedCount) { lowerDismissed() }
        .onChange(of: model.failedShares.count) { lowerDismissed() }
        .sheet(item: $mapSheet) { sheet in
            switch sheet {
            case .replaceKey:
                APIKeyEditor(provider: preferences.aiProvider, hasKey: true) { newKey in
                    if let newKey {
                        try? KeychainStore.shared.setKey(newKey, for: preferences.aiProvider)
                    } else {
                        try? KeychainStore.shared.removeKey(for: preferences.aiProvider)
                        preferences.aiProvider = .apple
                    }
                    model.resumeReading()
                }
            case .provider, .usage:
                NavigationStack {
                    Group {
                        if sheet == .usage { UsageView() } else { ProviderPickerView() }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { mapSheet = nil }
                        }
                    }
                }
            }
        }
        // A new provider picks the scan up again.
        .onChange(of: preferences.aiProvider) { model.resumeReading() }
        .sheet(isPresented: $showFailed) {
            NavigationStack {
                FailedPhotosView(onDone: { showFailed = false })
            }
            // Retry's toast shows over the sheet; the app's own overlay steps aside meanwhile.
            .toastOverlay(inSheet: true)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .task { await applyFallbackIfNeeded() }
        #if DEBUG
        // UI tests: `-uitest.openOnMap <name>` opens that experience's sheet, as tapping its pin would.
        .task {
            guard let name = UserDefaults.standard.string(forKey: "uitest.openOnMap") else { return }
            try? await Task.sleep(for: .milliseconds(500))
            selected = allExperiences.first { $0.name == name }
        }
        #endif
        // A tapped notification closes any sheet and goes to To-do. Each must open again afterwards.
        .onChange(of: model.selectedTab) {
            selected = nil
            mapSheet = nil
            showFailed = false
        }
        .sheet(item: $selected) { experience in
            NavigationStack {
                ExperienceDetailView(experience: experience)
                    // "Also in this photo" rows open the other experience in the same sheet.
                    .navigationDestination(for: Experience.self) { other in
                        ExperienceDetailView(experience: other)
                    }
            }
            // Toasts from the detail (Report an issue) show over the sheet, not behind it.
            .toastOverlay(inSheet: true)
            .presentationDetents([.medium, .large])
        }
    }

    private var topBar: some View {
        HStack {
            Wordmark(size: 20, color: .cobalt, tracking: -0.4)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .glassEffect(.regular, in: .capsule)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            Button {
                locateTapped()
            } label: {
                Image(systemName: "location.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.cobalt)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Centre on me")
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    // MARK: Location fallback

    /// Without a location fix and with nothing saved, `.automatic` frames an empty patch of map
    /// (a blank grid). Open on the user's country instead, then follow them once a fix arrives.
    private var fallbackCamera: MapCameraPosition {
        experiences.contains { $0.mapCoordinate != nil } ? .automatic : fallback
    }

    private func applyFallbackIfNeeded() async {
        guard location.lastLocation == nil else { return }
        if let region = await MapFallback.countryRegion() {
            fallback = .region(region)
        }
        // Only move the camera if the user hasn't panned it and there's still no fix.
        if position.followsUserLocation, location.lastLocation == nil {
            position = .userLocation(fallback: fallbackCamera)
        }
    }

    private func locateTapped() {
        switch location.access {
        case .notDetermined:
            Task {
                _ = await location.requestWhenInUse()
                location.startUpdating()
                withAnimation(.smooth) { position = .userLocation(fallback: fallbackCamera) }
            }
        case .denied:
            // Location was turned off: the only place to turn it back on is iOS Settings.
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        case .whenInUse, .always:
            withAnimation(.smooth) { position = .userLocation(fallback: fallbackCamera) }
            location.startUpdating()
        }
    }

    // MARK: Status card

    /// What's left to read, photos and shared items (design: note under TMapPaused).
    private var pausedBody: String {
        UsageLedger.pausedBody(photos: max(0, scanner.totalCount - scanner.processedCount), shares: model.waitingShares,
                               provider: preferences.aiProvider, resetLabel: usage.nextResetLabel())
    }

    private var failedNotice: FailedNoticeState {
        get { FailedNoticeState(photos: dismissedPhotos, shares: dismissedShares) }
        nonmutating set {
            dismissedPhotos = newValue.photos
            dismissedShares = newValue.shares
        }
    }

    /// After retries bring a count down, only failures beyond it show the card again. A count lowers its mark only
    /// once it has loaded, so one arriving after the other can't bring a dismissed card back.
    private func lowerDismissed() {
        var notice = failedNotice
        notice.lower(photos: scanner.hasLoadedFailedCount ? scanner.failedCount : nil,
                     shares: model.hasLoadedFailedShares ? model.failedShares.count : nil)
        failedNotice = notice
    }

    private enum CardState: Equatable {
        case merged, scanning, importing, keyRejected, paused, failed, empty, modelUnavailable, hidden
    }

    private var cardState: CardState {
        if model.mergeNotice != nil { return .merged }
        if model.importingCount > 0 { return .importing }
        if let provider = scanner.keyRejectedProvider, provider == preferences.aiProvider { return .keyRejected }
        if scanner.limitPausedUntil != nil && preferences.aiProvider.needsKey { return .paused }
        if scanner.isScanning && (experiences.isEmpty || scanner.isPersonRequested) { return .scanning }
        if !scanner.isScanning && failedNotice.shows(photos: scanner.failedCount, shares: model.failedShares.count) { return .failed }
        if scanner.phase == .modelUnavailable && experiences.isEmpty { return .modelUnavailable }
        // The card goes away once the first experience appears.
        if experiences.isEmpty { return .empty }
        return .hidden
    }

    @ViewBuilder
    private var statusCard: some View {
        switch cardState {
        case .scanning:
            MapStatusCard {
                HStack(spacing: 12) {
                    IconTile(systemImage: "sparkle", background: .tintStrong, foreground: .cobalt, glyphSize: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(scanner.isRescanning ? "Rescanning your photos" : "Looking through your photos").font(.rowTitle)
                        Text(scanSubtitle).font(.caption).foregroundStyle(Color.slate)
                    }
                }
                ProgressBar(value: scanner.progress, height: 6)
                    .padding(.top, 14)
                HStack {
                    Text(scanner.clock.label(remaining: max(0, scanner.totalCount - scanner.processedCount)))
                    Spacer()
                    if preferences.aiProvider.needsKey {
                        Text("\(Money.approx(max(0, usage.totalSpend - scanner.spendAtScanStart))) so far")
                    }
                }
                .font(.caption)
                .foregroundStyle(Color.muted)
                .padding(.top, 8)
            }
        case .keyRejected:
            MapStatusCard {
                HStack(alignment: .top, spacing: 12) {
                    IconTile(systemImage: "key", background: Color(hex: 0xFFEDE5), foreground: .alertOrange, glyphSize: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(preferences.aiProvider.displayName) didn’t accept your key").font(.rowTitle)
                        Text("exp. stopped reading photos. The key may be wrong, expired or out of credit. exp. picks up where it left off once it works.")
                            .font(.caption)
                            .foregroundStyle(Color.slate)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 10) {
                    cardButton("Check key", id: "map.key.check") { mapSheet = .replaceKey }
                    cardButton("Use Apple", id: "map.key.apple") { mapSheet = .provider }
                }
                .padding(.top, 14)
            }
        case .paused:
            MapStatusCard {
                HStack(alignment: .top, spacing: 12) {
                    IconTile(systemImage: "gauge", background: .tintStrong, foreground: .cobalt, glyphSize: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Paused at your \(usage.monthlyLimit.map(Money.limit) ?? "") limit").font(.rowTitle)
                        Text(pausedBody)
                            .font(.caption)
                            .foregroundStyle(Color.slate)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                cardButton("Change limit", id: "map.paused.limit") { mapSheet = .usage }
                    .padding(.top, 14)
            }
        case .failed:
            MapStatusCard {
                HStack(alignment: .top, spacing: 12) {
                    IconTile(systemImage: "exclamationmark.triangle", background: Color(hex: 0xFFEDE5), foreground: .alertOrange, glyphSize: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(FailedCount.label(photos: scanner.failedCount, shares: model.failedShares.count)) couldn’t be read").font(.rowTitle)
                        Text("exp. tried each one 3 times. Everything else is on your map.")
                            .font(.caption)
                            .foregroundStyle(Color.slate)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button {
                        var notice = failedNotice
                        notice.dismiss(photos: scanner.failedCount, shares: model.failedShares.count)
                        failedNotice = notice
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.muted)
                            .frame(width: 30, height: 30)
                            .background(Color.groupedBackground, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                    .accessibilityIdentifier("map.failed.dismiss")
                }
                Button {
                    showFailed = true
                } label: {
                    Text("Review")
                        .font(.body(16, weight: .semibold, relativeTo: .callout))
                        .foregroundStyle(Color.cobalt)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.tint, in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(.top, 14)
                .accessibilityIdentifier("map.failed.review")
            }
        case .merged:
            if let notice = model.mergeNotice {
                MapStatusCard {
                    HStack(spacing: 12) {
                        IconTile(systemImage: "checkmark", background: .tintStrong, foreground: .cobalt, glyphSize: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(notice.title).font(.rowTitle)
                            Text(notice.sentence).font(.caption).foregroundStyle(Color.slate)
                        }
                        Spacer(minLength: 8)
                        Button {
                            selected = notice.experience
                            model.mergeNotice = nil
                        } label: {
                            Text("View")
                                .font(.body(15, weight: .semibold, relativeTo: .subheadline))
                                .foregroundStyle(Color.cobalt)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(Color.tint, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("map.merged.view")
                    }
                }
            }
        case .importing:
            MapStatusCard {
                HStack(spacing: 12) {
                    IconTile(systemImage: "sparkle", background: .tintStrong, foreground: .cobalt, glyphSize: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reading what you shared").font(.rowTitle)
                        Text("It'll show up here in a moment.").font(.caption).foregroundStyle(Color.slate)
                    }
                    Spacer()
                    ProgressView()
                }
            }
        case .modelUnavailable:
            MapStatusCard {
                Text("Apple Intelligence isn't ready").font(.cardTitle)
                Text("Turn on Apple Intelligence in iOS Settings, or add your own key in Settings › Your API keys. exp. picks up where it left off.")
                    .font(.bodySmall)
                    .lineSpacing(3)
                    .foregroundStyle(Color.slate)
                    .padding(.top, 4)
            }
        case .empty:
            MapStatusCard {
                Text("No experiences yet").font(.cardTitle)
                Text("Snap or screenshot something you want to try, or share a photo to exp. It'll show up here.")
                    .font(.bodySmall)
                    .lineSpacing(3)
                    .foregroundStyle(Color.slate)
                    .padding(.top, 4)
            }
        case .hidden:
            EmptyView()
        }
    }

    /// Full-width tinted capsule, 44 tall.
    private func cardButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body(16, weight: .semibold, relativeTo: .callout))
                .foregroundStyle(Color.cobalt)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.tint, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    /// "Now on March · 120 of 1,240 photos"
    private var scanSubtitle: String {
        let counts = "\(scanner.processedCount.formatted()) of \(scanner.totalCount.formatted()) photos"
        if let month = scanner.currentMonthName { return "Now on \(month) · \(counts)" }
        return counts
    }
}

/// White card, 28 pt corners, 18 pt padding, floating shadow.
private struct MapStatusCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .foregroundStyle(Color.ink)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: .rect(cornerRadius: 28, style: .continuous))
            .cardShadow()
            .accessibilityElement(children: .combine)
    }
}

/// Teardrop map pin with the category glyph.
struct ExperiencePin: View {
    let category: ExperienceCategory

    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: 17, bottomLeadingRadius: 4, bottomTrailingRadius: 17, topTrailingRadius: 17)
            .fill(category.color)
            .frame(width: 34, height: 34)
            .rotationEffect(.degrees(-45))
            .overlay {
                CategoryGlyph(category: category, font: .system(size: 14, weight: .bold), assetSize: 16)
            }
            .overlay {
                UnevenRoundedRectangle(topLeadingRadius: 17, bottomLeadingRadius: 4, bottomTrailingRadius: 17, topTrailingRadius: 17)
                    .stroke(.white, lineWidth: 2)
                    .frame(width: 34, height: 34)
                    .rotationEffect(.degrees(-45))
            }
            .shadow(color: Color.ink.opacity(0.2), radius: 4, y: 2)
            .padding(.bottom, 6)
    }
}

/// A best guess at where the user is, without location access: the city of the device's
/// time zone (e.g. Asia/Kolkata → Kolkata), else the country of its region setting.
/// Found once with MapKit search and cached for the session.
@MainActor
enum MapFallback {
    private static var cached: MKCoordinateRegion?

    static func countryRegion() async -> MKCoordinateRegion? {
        if let cached { return cached }
        if let city = timeZoneCity, let center = await search(city) {
            cached = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.6))
        } else if let country, let center = await search(country) {
            // Country-sized view, centred on MapKit's point for the country.
            cached = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 20, longitudeDelta: 20))
        }
        return cached
    }

    private static var timeZoneCity: String? {
        let parts = TimeZone.current.identifier.split(separator: "/")
        guard parts.count >= 2, let last = parts.last, parts.first != "Etc" else { return nil }
        // Not combined with the region setting: people often keep a region (e.g. US) that isn't where they live.
        return last.replacingOccurrences(of: "_", with: " ")
    }

    private static var country: String? {
        guard let code = Locale.current.region?.identifier else { return nil }
        return Locale(identifier: "en_US").localizedString(forRegionCode: code)
    }

    private static func search(_ query: String) async -> CLLocationCoordinate2D? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .address
        let response = try? await MKLocalSearch(request: request).start()
        return response?.mapItems.first?.location.coordinate
    }
}
