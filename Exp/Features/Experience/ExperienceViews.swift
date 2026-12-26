import SwiftUI
import SwiftData
import MapKit
import CoreLocation

/// One row in To-do and Search: category dot, name, summary and distance.
struct ExperienceRow: View {
    let experience: Experience
    var here: CLLocation?

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(experience.name)
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                    .strikethrough(experience.isDone, color: .muted)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.slate)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let data = experience.thumbnail, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 48, height: 48)
                .clipShape(.rect(cornerRadius: Radius.iconTile, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    CategoryDot(category: experience.category, size: 20)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .offset(x: 4, y: 4)
                }
                .accessibilityHidden(true)
        } else if let assetID = experience.sourceAssetID, PhotoLibraryImages.isGone(assetID) {
            // Found in a photo that's since gone from the library.
            MissingPhotoPlaceholder(style: .small, cornerRadius: Radius.iconTile)
                .frame(width: 48, height: 48)
                .overlay(alignment: .bottomTrailing) {
                    CategoryDot(category: experience.category, size: 20)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .offset(x: 4, y: 4)
                }
        } else {
            CategoryDot(category: experience.category, size: 48)
        }
    }

    private var detail: String { experience.rowDetail(here: here) }
}

extension Experience {
    /// "Restaurant · Sat 20 Dec · 1.2 km": the To-do row's second line, also used in "Also in this photo".
    func rowDetail(here: CLLocation?) -> String {
        let experience = self
        var parts = [experience.category.label]
        if let date = experience.datedEvent {
            parts.append(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
        }
        if let meters = experience.distance(from: here) {
            parts.append(Self.distanceText(meters))
        }
        return parts.joined(separator: " · ")
    }

    /// "350 m", "1.2 km", or feet and miles where the locale uses them. `spelledOut`: "350 metres".
    static func distanceText(_ meters: CLLocationDistance, locale: Locale = .current, spelledOut: Bool = false) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: spelledOut ? .wide : .abbreviated, usage: .road).locale(locale))
    }

    /// The detail's done button. With a place: "I've been here". Without one (a brand, an online shop): "I've
    /// explored this".
    var doneButtonTitle: String {
        if isDone { return "Mark as not done" }
        if category == .film { return "I’ve watched this" }
        return mapCoordinate == nil ? "I've explored this" : "I've been here"
    }
}

/// Detail sheet: photo, what it is, where, when, and actions.
struct ExperienceDetailView: View {
    @Bindable var experience: Experience
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var showPhoto = false
    @State private var photoPage = 0
    /// Another experience picked in the photo viewer's panel.
    @State private var openFromViewer: Experience?
    @State private var showReport = false
    /// Picked in the viewer's panel; opened once the viewer has closed.
    @State private var pendingOpen: Experience?

    private var photos: [SourcePhoto] { SourcePhoto.all(for: experience) }

    /// The other experiences found in the same picture as this one (its first picture, from the library or shared).
    private var companions: [Experience] {
        guard let pictureID = experience.firstPictureID else { return [] }
        return context.experiences(firstFoundIn: pictureID).filter { $0.id != experience.id }
    }

    @ViewBuilder
    private var photoArea: some View {
        if photos.count == 1, let data = photos[0].thumbnail, let image = UIImage(data: data) {
            // One photo, as before.
            Button { showPhoto = true } label: {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 260)
                    .clipShape(.rect(cornerRadius: Radius.tile, style: .continuous))
                    .overlay(alignment: .bottomTrailing) { ExpandBadge() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Source photo")
            .accessibilityHint("Opens it full screen")
            .accessibilityIdentifier("detail.photo")
        } else if photos.count == 1 {
            photoPageView(photos[0], index: 0)
                .frame(height: 240)
        } else {
            TabView(selection: $photoPage) {
                ForEach(Array(photos.enumerated()), id: \.offset) { index, photo in
                    photoPageView(photo, index: index).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 240)
            .overlay(alignment: .bottom) {
                PhotoPageDots(count: photos.count, current: photoPage)
                    .padding(.bottom, 16)
            }
        }
    }

    /// One page of the detail photo: tappable to open full screen, unless the photo is gone.
    @ViewBuilder
    private func photoPageView(_ photo: SourcePhoto, index: Int) -> some View {
        if photo.isMissing {
            MissingPhotoPlaceholder(style: .large)
                .accessibilityIdentifier("detail.photo.missing")
        } else {
            Button {
                photoPage = index
                showPhoto = true
            } label: {
                // The filled photo is larger than its frame: as an overlay it can't push the badge past the edge.
                Color.clear
                    .overlay { SourcePhotoImage(photo: photo) }
                    .contentShape(.rect)
                    .clipShape(.rect(cornerRadius: Radius.tile, style: .continuous))
                    .overlay(alignment: .bottomTrailing) { ExpandBadge() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(photos.count > 1 ? "Photo \(index + 1) of \(photos.count), opens full screen" : "Source photo")
            .accessibilityHint(photos.count > 1 ? "" : "Opens it full screen")
            .accessibilityIdentifier("detail.photo")
        }
    }

    var body: some View {
        List {
            if !photos.isEmpty {
                Section {
                    photoArea
                        .frame(maxWidth: .infinity)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .fullScreenCover(isPresented: $showPhoto, onDismiss: {
                            // Push only after the viewer is gone, or the push can be dropped.
                            if let other = pendingOpen {
                                pendingOpen = nil
                                openFromViewer = other
                            }
                        }) {
                            PhotoViewer(
                                photos: photos,
                                startIndex: photoPage,
                                current: experience,
                                experiencesInPhoto: { context.experiences(inPhoto: $0) },
                                onOpen: { other in pendingOpen = other }
                            )
                        }
                }
            }
            if companions.count > 0 {
                Section {
                    ForEach(companions) { other in
                        NavigationLink(value: other) {
                            CompanionRow(experience: other, here: model.location.lastLocation)
                        }
                        // The row sets its own 60 pt height; the List adds no vertical inset.
                        .listRowInsets(.vertical, 0)
                        .accessibilityIdentifier("detail.alsoInPhoto.row")
                    }
                } header: {
                    Text("Also in this photo")
                        .font(.body(13, weight: .semibold, relativeTo: .footnote))
                        .tracking(0.52)
                        .textCase(.uppercase)
                        .foregroundStyle(Color.muted)
                        .padding(.top, 22 - 8)
                }
                .listSectionSeparatorTint(Color.separatorLine)
            }
            #if DEBUG
            // The photo on screen's tagging panel (Settings › Developer). No picture, no panel.
            if model.tagging.isOn, photos.indices.contains(photoPage), let key = photos[photoPage].groupID {
                ForEach([key], id: \.self) { PhotoTagPanel(photoKey: $0) }
            }
            #endif
            Section {
                LabeledContent("What it is", value: experience.category.label)
                if let address = experience.shownAddress {
                    LabeledContent("Where", value: address)
                }
                if let hours = experience.openingHours {
                    LabeledContent("Open", value: hours)
                }
                if let date = experience.datedEvent {
                    LabeledContent("When") {
                        Text(date.experienceDateLabel)
                    }
                }
                LabeledContent("Found", value: Experience.foundLabel(source: experience.source,
                                                                    photoCount: max(photos.count, 1),
                                                                    foundInPhoto: companions.count + 1))
            }
            Section {
                Button(experience.doneButtonTitle) {
                    experience.isDone.toggle()
                    experience.doneAt = experience.isDone ? .now : nil
                    try? context.save()
                    Task { await model.refreshPlans() }
                }
                if let coordinate = experience.mapCoordinate {
                    Button("Get directions") {
                        let item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
                        item.name = experience.name
                        item.openInMaps()
                    }
                }
                if let url = experience.sourceURL {
                    Link("Open shared link", destination: url)
                }
            }
            Section {
                Button("Report an issue") { showReport = true }
                    .foregroundStyle(Color.cobalt)
                    .accessibilityIdentifier("detail.report")
                Button("Delete experience", role: .destructive) {
                    RemovedFindStore().remember(experience.removedFind)  // A rescan won't bring it back.
                    context.delete(experience)
                    try? context.save()
                    Task { await model.refreshPlans() }
                    dismiss()
                }
            }
        }
        // Grouped background with white cards, as in Settings (design: detail and Map sheet).
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .tint(.cobalt)
        .navigationDestination(item: $openFromViewer) { other in
            ExperienceDetailView(experience: other)
        }
        .sheet(isPresented: $showReport) {
            ReportSheet(experience: experience) { removed in
                if removed { dismiss() }
            }
        }
        .navigationTitle(experience.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// On a photo that opens full screen.
struct ExpandBadge: View {
    var body: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .padding(7)
            .background(.black.opacity(0.45), in: .circle)
            .padding(8)
    }
}

/// A row in "Also in this photo": category dot, name, the To-do detail line, and a chevron.
struct CompanionRow: View {
    let experience: Experience
    var here: CLLocation?

    var body: some View {
        HStack(spacing: 12) {
            CategoryDot(category: experience.category, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(experience.name)
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                Text(experience.rowDetail(here: here))
                    .font(.caption)
                    .foregroundStyle(Color.slate)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
    }
}

extension ModelContext {
    /// Experiences first found in a picture (`SourcePhoto.groupID`), in the order they were saved.
    func experiences(firstFoundIn pictureID: String) -> [Experience] {
        let key: String? = pictureID
        let descriptor = FetchDescriptor<Experience>(
            predicate: #Predicate { $0.sourceAssetID == key || $0.sharedImageID == key },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        return (try? fetch(descriptor)) ?? []
    }

    /// Every experience found in a picture, including ones merged in later.
    func experiences(inPhoto pictureID: String) -> [Experience] {
        let first = experiences(firstFoundIn: pictureID)
        // `moreSourceAssetIDs` is a stored array, which a fetch predicate can't look inside.
        let merged = ((try? fetch(FetchDescriptor<Experience>())) ?? [])
            .filter { $0.moreSourceAssetIDs.contains(pictureID) && !first.contains($0) }
        return first + merged
    }
}

extension String {
    var capitalizedFirst: String { self.prefix(1).uppercased() + self.dropFirst() }
}

extension Date {
    /// "Saturday, Nov 28", with the time only when one was given.
    var experienceDateLabel: String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: self)
        return components.hour == 0 && components.minute == 0
            ? formatted(.dateTime.weekday(.wide).day().month())
            : formatted(.dateTime.weekday(.wide).day().month().hour().minute())
    }
}
