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
        } else {
            CategoryDot(category: experience.category, size: 48)
        }
    }

    private var detail: String {
        var parts = [experience.category.label]
        if let date = experience.datedEvent {
            parts.append(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
        }
        if let meters = experience.distance(from: here) {
            parts.append(Measurement(value: meters, unit: UnitLength.meters)
                .formatted(.measurement(width: .abbreviated, usage: .road)))
        }
        return parts.joined(separator: " · ")
    }
}

/// Detail sheet: photo, what it is, where, when, and actions.
struct ExperienceDetailView: View {
    @Bindable var experience: Experience
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var showPhoto = false

    var body: some View {
        List {
            if let data = experience.thumbnail, let image = UIImage(data: data) {
                Section {
                    Button { showPhoto = true } label: {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 260)
                            .clipShape(.rect(cornerRadius: Radius.tile, style: .continuous))
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(7)
                                    .background(.black.opacity(0.45), in: .circle)
                                    .padding(8)
                            }
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityLabel("Source photo")
                    .accessibilityHint("Opens it full screen")
                    .accessibilityIdentifier("detail.photo")
                    .fullScreenCover(isPresented: $showPhoto) {
                        PhotoViewer(assetID: experience.sourceAssetID, thumbnail: image)
                    }
                }
            }
            Section {
                LabeledContent("What it is", value: experience.category.label)
                if let address = experience.address {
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
                LabeledContent("Found", value: experience.source.fromLabel.capitalizedFirst)
            }
            Section {
                // With a place: "I've been here". Without one (a brand, an online shop): "I've explored this".
                Button(experience.isDone ? "Mark as not done" : (experience.coordinate == nil ? "I've explored this" : "I've been here")) {
                    experience.isDone.toggle()
                    experience.doneAt = experience.isDone ? .now : nil
                    try? context.save()
                    Task { await model.refreshPlans() }
                }
                if let coordinate = experience.coordinate {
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
                Button("Delete experience", role: .destructive) {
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
        .navigationTitle(experience.name)
        .navigationBarTitleDisplayMode(.inline)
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
