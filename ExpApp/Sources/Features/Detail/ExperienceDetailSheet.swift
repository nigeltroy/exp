import ExpCore
import MapKit
import SwiftUI

/// Rich Apple Maps / Corner-inspired detail sheet presented on marker or card tap.
struct ExperienceDetailSheet: View {
    let experience: Experience
    let distanceMeters: Double?
    let referenceDate: Date
    let calendarService: CalendarSchedulingService
    let onKeywordTap: (String) -> Void
    let onStatusChange: (ExperienceStatus) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var showCalendarPicker = false
    @State private var scheduledStartDate: Date
    @State private var durationMinutes = 60
    @State private var calendarBannerMessage: String?
    @State private var isScheduling = false
    @State private var successHapticCount = 0

    init(
        experience: Experience,
        distanceMeters: Double?,
        referenceDate: Date = Date(),
        calendarService: CalendarSchedulingService,
        onKeywordTap: @escaping (String) -> Void,
        onStatusChange: @escaping (ExperienceStatus) -> Void
    ) {
        self.experience = experience
        self.distanceMeters = distanceMeters
        self.referenceDate = referenceDate
        self.calendarService = calendarService
        self.onKeywordTap = onKeywordTap
        self.onStatusChange = onStatusChange

        let defaultDate = experience.nextUpcomingOccurrence(from: referenceDate)?.startsAt
            ?? Calendar.current.date(byAdding: .day, value: 1, to: referenceDate)
            ?? referenceDate
        _scheduledStartDate = State(initialValue: defaultDate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection
                    if let calendarBannerMessage {
                        confirmationBanner(calendarBannerMessage)
                    }
                    actionButtonsSection
                    if showCalendarPicker {
                        inlineCalendarScheduler
                    }
                    if !experience.highlightedItems.isEmpty {
                        highlightedItemsSection
                    }
                    if !experience.occurrences.isEmpty {
                        occurrencesSection
                    }
                    detailsSection
                    if !experience.keywords.isEmpty {
                        keywordsSection
                    }
                    provenanceFooter
                }
                .padding(20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
        .sensoryFeedback(.success, trigger: successHapticCount)
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CategoryBadgeView(category: experience.category)
                statusBadge
                Spacer()
                if let distanceText = ExpTheme.formattedDistance(distanceMeters) {
                    Text(distanceText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Text(experience.title)
                .font(.title2.bold())

            if let venueLine = venueSubtitle {
                Text(venueLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text(experience.summary)
                .font(.body)
                .foregroundStyle(.primary.opacity(0.9))
                .padding(.top, 2)
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        if let isOpen = experience.openingHours?.isOpen(at: referenceDate) {
            ExperienceStatusPill(
                text: isOpen ? "Open now" : "Closed",
                icon: isOpen ? "checkmark.circle.fill" : "clock.fill",
                tint: isOpen ? ExpTheme.statusOpen : ExpTheme.statusClosed
            )
        } else if !experience.hasPhysicalLocation {
            ExperienceStatusPill(
                text: "Online Find",
                icon: "globe",
                tint: ExpTheme.color(for: .online)
            )
        }
    }

    private var venueSubtitle: String? {
        let parts = [experience.brandOrVenueName, experience.location?.neighborhood, experience.location?.city]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    private func confirmationBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(ExpTheme.statusOpen)
            Text(message)
                .font(.subheadline.weight(.medium))
            Spacer()
        }
        .padding(12)
        .background(ExpTheme.statusOpen.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var actionButtonsSection: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    showCalendarPicker.toggle()
                }
            } label: {
                Label("Add to Calendar", systemImage: "calendar.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(.white)
                    .background(ExpTheme.brandAccent.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            if experience.hasPhysicalLocation {
                Button {
                    openDirectionsInAppleMaps()
                } label: {
                    Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.body.weight(.semibold))
                        .frame(width: 48, height: 44)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Directions in Apple Maps")
            }

            if let websiteURL = experience.websiteURL {
                Button {
                    openURL(websiteURL)
                } label: {
                    Image(systemName: "safari.fill")
                        .font(.body.weight(.semibold))
                        .frame(width: 48, height: 44)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Open Website")
            }

            Button {
                onStatusChange(.completed)
                successHapticCount += 1
                dismiss()
            } label: {
                Image(systemName: "checkmark")
                    .font(.body.weight(.bold))
                    .frame(width: 48, height: 44)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .accessibilityLabel("Mark experience completed")
        }
    }

    private var inlineCalendarScheduler: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Schedule Visit")
                .font(.subheadline.weight(.semibold))

            DatePicker("Date & Time", selection: $scheduledStartDate, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.compact)

            Picker("Duration", selection: $durationMinutes) {
                Text("30 min").tag(30)
                Text("1 hour").tag(60)
                Text("2 hours").tag(120)
            }
            .pickerStyle(.segmented)

            Button {
                Task { await scheduleNow() }
            } label: {
                HStack {
                    if isScheduling {
                        ProgressView().tint(.white)
                    } else {
                        Text("Save Event to Apple Calendar")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .foregroundStyle(.white)
                .background(ExpTheme.statusOpen.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .disabled(isScheduling)
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var highlightedItemsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Highlighted Items")
                .font(.headline)

            ForEach(experience.highlightedItems) { item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "tag.fill")
                        .foregroundStyle(ExpTheme.color(for: experience.category))
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(item.name)
                                .font(.subheadline.weight(.semibold))
                            if let price = item.priceText {
                                Text(price)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(ExpTheme.brandAccent)
                            }
                        }
                        if let detail = item.detail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let url = item.productURL {
                        Button("Shop") {
                            openURL(url)
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                    }
                }
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var occurrencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Potential Dates & Events")
                .font(.headline)

            ForEach(experience.occurrences) { occurrence in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(occurrence.title)
                            .font(.subheadline.weight(.semibold))
                        Text(occurrence.startsAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let notes = occurrence.notes {
                            Text(notes)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Plan") {
                        scheduledStartDate = occurrence.startsAt
                        showCalendarPicker = true
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(ExpTheme.badgeUpcoming)
                }
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Details")
                .font(.headline)

            VStack(alignment: .leading, spacing: 10) {
                if let hours = experience.openingHours?.summaryText {
                    Label(hours, systemImage: "clock")
                        .font(.subheadline)
                }
                if let address = experience.location?.address {
                    let full = [address, experience.location?.neighborhood, experience.location?.city]
                        .compactMap { $0 }
                        .joined(separator: ", ")
                    Label(full, systemImage: "mappin.and.ellipse")
                        .font(.subheadline)
                }
                if let url = experience.websiteURL {
                    Label(url.host ?? url.absoluteString, systemImage: "link")
                        .font(.subheadline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var keywordsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Searchable Keywords")
                .font(.headline)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(experience.keywords, id: \.self) { keyword in
                        Button {
                            dismiss()
                            onKeywordTap(keyword)
                        } label: {
                            Text("#\(keyword)")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(.secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var provenanceFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(
                "Captured via \(experience.provenance.sourceType.displayName)",
                systemImage: experience.provenance.sourceType == .screenshot ? "rectangle.dashed" : "camera"
            )
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)

            if let snippet = experience.provenance.rawOCRSnippet, !snippet.isEmpty {
                Text("OCR: \(snippet)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
        .padding(.top, 4)
    }

    private func scheduleNow() async {
        isScheduling = true
        defer { isScheduling = false }
        do {
            _ = try await calendarService.scheduleExperience(
                experience,
                startDate: scheduledStartDate,
                durationMinutes: durationMinutes
            )
            onStatusChange(.scheduled)
            showCalendarPicker = false
            calendarBannerMessage = "Added to your Calendar for \(scheduledStartDate.formatted(date: .abbreviated, time: .shortened))."
            successHapticCount += 1
        } catch {
            calendarBannerMessage = error.localizedDescription
        }
    }

    private func openDirectionsInAppleMaps() {
        guard let coord = experience.location?.coordinate else { return }
        let placemark = MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: coord.latitude, longitude: coord.longitude))
        let mapItem = MKMapItem(placemark: placemark)
        mapItem.name = experience.title
        mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}
