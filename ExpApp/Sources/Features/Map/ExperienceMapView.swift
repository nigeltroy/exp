import ExpCore
import MapKit
import SwiftUI

/// Primary map-first canvas uniting physical pins, floating search/filter pills, and a persistent draggable sheet.
struct ExperienceMapView: View {
    @Bindable var viewModel: ExperienceMapViewModel
    var onOpenImport: (() -> Void)?
    var onOpenRoundup: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    @State private var sheetDetent: MapSheetDetent = .medium
    @State private var filterHapticCounter: Int = 0

    var body: some View {
        ZStack {
            mapCanvas
            floatingTopChrome
            floatingTrailingControls
            persistentBottomSheet
        }
        .sensoryFeedback(.selection, trigger: viewModel.selectedExperience?.id)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: filterHapticCounter)
        .task {
            if viewModel.allExperiences.isEmpty {
                await viewModel.load(seedIfEmpty: true)
            }
        }
    }

    private var mapCanvas: some View {
        Map(position: $viewModel.cameraPosition) {
            UserAnnotation()
            ForEach(viewModel.mapPins) { match in
                if let coord = match.experience.location?.coordinate {
                    let clCoord = CLLocationCoordinate2D(latitude: coord.latitude, longitude: coord.longitude)
                    Annotation(match.experience.title, coordinate: clCoord, anchor: .bottom) {
                        Button {
                            viewModel.select(match.experience)
                        } label: {
                            ExperienceMapPinView(
                                experience: match.experience,
                                isSelected: viewModel.selectedExperience?.id == match.experience.id,
                                referenceDate: Date()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .ignoresSafeArea()
    }

    private var floatingTopChrome: some View {
        VStack(spacing: 10) {
            searchBarPill
            filterChipStrip
            Spacer()
        }
        .padding(.top, 8)
    }

    private var searchBarPill: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField("Search places, brands, areas…", text: $viewModel.searchText)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Clear search")
            }

            if let onOpenRoundup {
                Button(action: onOpenRoundup) {
                    Image(systemName: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ExpTheme.badgeUpcoming)
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("Today & Weekly Roundup")
            }

            if let onOpenSettings {
                Button(action: onOpenSettings) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("Privacy & Source Settings")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .expGlassSurface(cornerRadius: 22)
        .padding(.horizontal, 16)
    }

    private var filterChipStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ExperienceLens.allCases, id: \.self) { lens in
                    filterChip(
                        title: lens.displayName,
                        icon: icon(for: lens),
                        isSelected: viewModel.selectedLens == lens,
                        tint: ExpTheme.brandAccent
                    ) {
                        viewModel.selectedLens = lens
                        filterHapticCounter += 1
                    }
                }

                filterChip(
                    title: "Open Now",
                    icon: "clock.fill",
                    isSelected: viewModel.onlyOpenNow,
                    tint: ExpTheme.statusOpen
                ) {
                    viewModel.onlyOpenNow.toggle()
                    filterHapticCounter += 1
                }

                ForEach([ExperienceCategory.shopping, .fashion, .foodAndDrink, .event, .culture], id: \.self) { category in
                    filterChip(
                        title: category.displayName,
                        icon: category.sfSymbol,
                        isSelected: viewModel.selectedCategory == category,
                        tint: ExpTheme.color(for: category)
                    ) {
                        viewModel.toggleCategory(category)
                        filterHapticCounter += 1
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func filterChip(
        title: String,
        icon: String,
        isSelected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? .white : .primary)
            .background(
                isSelected ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.regularMaterial),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.08), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.08), radius: 6, x: 0, y: 2)
        }
        .buttonStyle(.plain)
    }

    private var floatingTrailingControls: some View {
        VStack(spacing: 10) {
            Spacer()
            HStack {
                Spacer()
                VStack(spacing: 10) {
                    Button {
                        viewModel.focusOnAllPins()
                        filterHapticCounter += 1
                    } label: {
                        Image(systemName: "scope")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .expGlassSurface(cornerRadius: 22)
                    }
                    .accessibilityLabel("Fit all experiences on map")

                    if let onOpenImport {
                        Button(action: onOpenImport) {
                            Image(systemName: "plus")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 50, height: 50)
                                .background(ExpTheme.brandAccent.gradient, in: Circle())
                                .shadow(color: ExpTheme.brandAccent.opacity(0.4), radius: 10, x: 0, y: 5)
                        }
                        .accessibilityLabel("Import photo or screenshot")
                    }
                }
                .padding(.trailing, 16)
                .padding(.bottom, sheetDetent == .peek ? 164 : 330)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: sheetDetent)
    }

    private var persistentBottomSheet: some View {
        MapBottomSheetContainer(detent: $sheetDetent) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(sheetHeaderTitle)
                        .font(.headline)
                    Spacer()
                    if viewModel.activeFilterCount > 0 {
                        Button("Reset") {
                            viewModel.clearFilters()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ExpTheme.brandAccent)
                    }
                }
                .padding(.horizontal, 18)

                if viewModel.matches.isEmpty {
                    emptySheetState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(viewModel.matches) { match in
                                Button {
                                    viewModel.select(match.experience)
                                } label: {
                                    ExperienceRowCard(match: match, referenceDate: Date())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 32)
                    }
                }
            }
        }
    }

    private var emptySheetState: some View {
        VStack(spacing: 10) {
            Image(systemName: "map.circle")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("No matching experiences")
                .font(.subheadline.weight(.semibold))
            Text("Try another keyword or import a storefront photo or Instagram screenshot.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private var sheetHeaderTitle: String {
        let count = viewModel.matches.count
        let noun = count == 1 ? "Experience" : "Experiences"
        if !viewModel.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            return "\(count) \(noun) for \"\(viewModel.searchText)\""
        }
        switch viewModel.selectedLens {
        case .all: return "\(count) Saved \(noun)"
        case .nearby: return "\(count) Nearby on Map"
        case .upcoming: return "\(count) Upcoming \(noun)"
        case .online: return "\(count) Online \(count == 1 ? "Find" : "Finds")"
        }
    }

    private func icon(for lens: ExperienceLens) -> String {
        switch lens {
        case .all: return "square.grid.2x2.fill"
        case .nearby: return "location.fill"
        case .upcoming: return "calendar"
        case .online: return "globe"
        }
    }
}
