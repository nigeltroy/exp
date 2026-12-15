import ExpCore
import PhotosUI
import SwiftUI

/// Native iOS PhotosPicker + recent library scan sheet with editable Extraction Preview cards.
struct PhotoImportSheet: View {
    @Bindable var viewModel: PhotoImportViewModel
    let preferences: IngestionPreferences
    let userLocation: GeoCoordinate?
    let onExperienceSaved: (Experience) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var saveHapticCount = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    importActionsCard
                    if viewModel.isProcessing {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(viewModel.statusMessage ?? "Processing…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else if let status = viewModel.statusMessage {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if let error = viewModel.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(ExpTheme.statusClosed)
                    }

                    if !viewModel.pendingPreviews.isEmpty {
                        Text("Extraction Preview")
                            .font(.headline)
                        ForEach(viewModel.pendingPreviews) { preview in
                            ExtractionPreviewCard(
                                experience: preview,
                                onSave: { title, category, neighborhood, hours, keywordsCSV in
                                    viewModel.updatePreview(
                                        id: preview.id,
                                        title: title,
                                        category: category,
                                        neighborhood: neighborhood,
                                        hoursSummary: hours,
                                        keywordsCSV: keywordsCSV
                                    )
                                    Task {
                                        if let saved = await viewModel.commitPreview(id: preview.id) {
                                            saveHapticCount += 1
                                            onExperienceSaved(saved)
                                        }
                                    }
                                },
                                onDiscard: {
                                    viewModel.discardPreview(id: preview.id)
                                }
                            )
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Import Experience")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sensoryFeedback(.success, trigger: saveHapticCount)
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await viewModel.processSelectedImageData(
                        data,
                        assetID: newItem.itemIdentifier ?? UUID().uuidString,
                        userLocation: userLocation
                    )
                }
                selectedPhotoItem = nil
            }
        }
    }

    private var importActionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Capture from Photos or Screenshots")
                .font(.headline)
            Text("exp extracts EXIF location, on-device OCR text, hours, and searchable keywords — then lets you review before saving.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label("Pick Photo", systemImage: "photo.on.rectangle.angled")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(.white)
                        .background(ExpTheme.brandAccent.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                Button {
                    Task {
                        await viewModel.scanRecentLibrary(preferences: preferences, userLocation: userLocation)
                    }
                } label: {
                    Label("Scan Recent", systemImage: "sparkles.rectangle.stack")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct ExtractionPreviewCard: View {
    let experience: Experience
    let onSave: (String, ExperienceCategory, String, String, String) -> Void
    let onDiscard: () -> Void

    @State private var title: String
    @State private var category: ExperienceCategory
    @State private var neighborhood: String
    @State private var hoursSummary: String
    @State private var keywordsCSV: String

    init(
        experience: Experience,
        onSave: @escaping (String, ExperienceCategory, String, String, String) -> Void,
        onDiscard: @escaping () -> Void
    ) {
        self.experience = experience
        self.onSave = onSave
        self.onDiscard = onDiscard
        _title = State(initialValue: experience.title)
        _category = State(initialValue: experience.category)
        _neighborhood = State(initialValue: experience.location?.neighborhood ?? "")
        _hoursSummary = State(initialValue: experience.openingHours?.summaryText ?? "")
        _keywordsCSV = State(initialValue: experience.keywords.joined(separator: ", "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CategoryBadgeView(category: category)
                Spacer()
                Text(experience.provenance.sourceType.displayName)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            TextField("Experience title", text: $title)
                .font(.headline)
                .textFieldStyle(.roundedBorder)

            Picker("Category", selection: $category) {
                ForEach(ExperienceCategory.allCases, id: \.self) { cat in
                    Text(cat.displayName).tag(cat)
                }
            }
            .pickerStyle(.menu)

            if experience.hasPhysicalLocation {
                TextField("Neighborhood (e.g. Area A)", text: $neighborhood)
                    .font(.subheadline)
                    .textFieldStyle(.roundedBorder)
                TextField("Opening hours", text: $hoursSummary)
                    .font(.subheadline)
                    .textFieldStyle(.roundedBorder)
            }

            if let highlighted = experience.highlightedItems.first {
                Label("Highlighted: \(highlighted.name) \(highlighted.priceText ?? "")", systemImage: "tag.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ExpTheme.brandAccent)
            }

            TextField("Keywords (comma-separated)", text: $keywordsCSV)
                .font(.caption)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 10) {
                Button("Discard", role: .destructive, action: onDiscard)
                    .buttonStyle(.bordered)

                Button {
                    onSave(title, category, neighborhood, hoursSummary, keywordsCSV)
                } label: {
                    Text("Save to Map")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(ExpTheme.brandAccent.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
