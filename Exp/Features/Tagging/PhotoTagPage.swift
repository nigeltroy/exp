#if DEBUG
import Combine
import SwiftUI
import UIKit

/// One photo with its tagging panel. The arrows, or a swipe across the photo, move through the list it was opened
/// from.
struct PhotoTagPage: View {
    let keys: [String]

    @Environment(AppModel.self) private var model
    @State private var index: Int
    /// The previous/next bar hides while typing.
    @State private var isKeyboardUp = false
    @State private var showViewer = false
    @State private var confirmClear = false

    init(keys: [String], startIndex: Int) {
        self.keys = keys
        _index = State(initialValue: startIndex)
    }

    private var tagging: PhotoTagging { model.tagging }
    private var key: String { keys[index] }

    var body: some View {
        let info = tagging.info(for: key)
        let photo = SourcePhoto(assetID: info.kind == .shared ? nil : key,
                                thumbnail: info.kind == .shared ? tagging.savedThumbnail(for: key) : nil,
                                groupID: key)
        List {
            Section {
                photoArea(photo)
                    .frame(height: 240)
                    .frame(maxWidth: .infinity)
                    .clipShape(.rect(cornerRadius: Radius.tile, style: .continuous))
                    .gesture(HorizontalPan(onEnded: { distance in
                        if distance < -50 { move(1) } else if distance > 50 { move(-1) }
                    }))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            PhotoTagPanel(photoKey: key)
        }
        // A new photo starts at the top, with a fresh panel.
        .id(key)
        .contentMargins(.bottom, 100, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .overlay(alignment: .bottom) {
            if !isKeyboardUp { pager }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isKeyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isKeyboardUp = false }
        .navigationTitle(info.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            // The same title as the bar's own, which can't shrink: a year makes it long beside Clear.
            ToolbarItem(placement: .principal) {
                Text(info.title)
                    .font(.body(17, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
            }
            if tagging.entries[key] != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear") { confirmClear = true }
                        .tint(.cobalt)
                        .accessibilityIdentifier("tagging.clear")
                        .confirmationDialog("Clear your changes to this photo?", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("Clear changes", role: .destructive) { tagging.clear(key) }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Removes your tags, notes and answers, and puts back the categories exp. chose.")
                        }
                }
            }
        }
        .fullScreenCover(isPresented: $showViewer) { PhotoViewer(photos: [photo]) }
    }

    @ViewBuilder
    private func photoArea(_ photo: SourcePhoto) -> some View {
        if photo.isMissing {
            MissingPhotoPlaceholder(style: .large)
        } else {
            Button { showViewer = true } label: {
                Color.clear
                    .overlay { SourcePhotoImage(photo: photo) }
                    .clipped()
                    .overlay(alignment: .bottomTrailing) { ExpandBadge() }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Photo, opens full screen")
            .accessibilityIdentifier("tagging.photo")
        }
    }

    private var pager: some View {
        HStack {
            pageButton("chevron.left", label: "Previous photo", step: -1)
            Spacer()
            Text("\((index + 1).formatted(.number)) of \(keys.count.formatted(.number))")
                .font(.body(15, weight: .medium, relativeTo: .subheadline))
                .foregroundStyle(Color.slate)
                .accessibilityIdentifier("tagging.position")
            Spacer()
            pageButton("chevron.right", label: "Next photo", step: 1)
        }
        .padding(.horizontal, 6)
        .modifier(GlassBar(height: 56))
    }

    private func pageButton(_ systemImage: String, label: String, step: Int) -> some View {
        Button { move(step) } label: {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(keys.indices.contains(index + step) ? Color.cobalt : .disabledForeground)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!keys.indices.contains(index + step))
        .accessibilityLabel(label)
    }

    private func move(_ step: Int) {
        guard keys.indices.contains(index + step) else { return }
        index += step
    }
}
#endif
