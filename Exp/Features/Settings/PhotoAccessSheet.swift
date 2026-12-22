import SwiftUI

/// The three photo access levels, asked every time Photos is turned on (Settings or onboarding)
/// once iOS has already been answered. iOS only shows its own prompt once per install, and an app
/// can't lower or raise its own access: moving between levels iOS controls happens in iOS Settings,
/// which this sheet opens for you.
struct PhotoAccessSheet: View {
    @Environment(PermissionCenter.self) private var permissions
    @Environment(Preferences.self) private var preferences
    @Environment(PhotoScanner.self) private var scanner
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    /// What the person picked here; starts at what's in effect now.
    @State private var choice: PhotoChoice?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(PhotoChoice.allCases) { option in
                        Button { pick(option) } label: { row(option) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("photoAccess.\(option.rawValue)")
                            .accessibilityAddTraits(current == option ? .isSelected : [])
                        if option == .selected && showsChangeSelection {
                            Divider().padding(.leading, 52)
                            Button { permissions.presentLimitedLibraryPicker() } label: {
                                HStack {
                                    Text("Change selected photos")
                                        .font(.body(15, weight: .medium, relativeTo: .subheadline))
                                        .foregroundStyle(Color.cobalt)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.muted)
                                }
                                .padding(.leading, 52)
                                .padding(.trailing, 12)
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("photoAccess.changeSelection")
                        }
                        if option != PhotoChoice.allCases.last {
                            Divider().padding(.leading, 52)
                        }
                    }
                }
                .background(.white, in: .rect(cornerRadius: Radius.card, style: .continuous))

                if let note {
                    Text(note)
                        .font(.captionSmall)
                        .foregroundStyle(Color.slate)
                        .padding(.horizontal, 4)
                        .padding(.top, 12)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open iOS Settings") { openURL(UIApplication.settingsURL) }
                        .font(.bodyMedium)
                        .tint(.cobalt)
                        .padding(.horizontal, 4)
                        .padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .background(Color.groupedBackground)
            .navigationTitle("Photo access")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { choice = effective }
    }

    // MARK: State

    /// What exp. can do right now: iOS access, and whether Photos is switched on in exp.
    private var effective: PhotoChoice {
        guard preferences.photosEnabled else { return .off }
        return switch permissions.photos {
        case .full: .full
        case .limited: .selected
        case .none, .notDetermined: .off
        }
    }

    private var current: PhotoChoice { choice ?? effective }

    /// "Change selected photos" shows under the Selected row only while iOS has exp. on Limited.
    private var showsChangeSelection: Bool { current == .selected && permissions.photos == .limited }

    /// What iOS still has to change for the choice to take effect.
    private var note: String? {
        switch (current, permissions.photos) {
        case (.off, .full), (.off, .limited):
            "exp. won't read your photos. iOS still lists exp. as allowed; to remove access completely, set Photos to None in iOS Settings."
        case (.selected, .full):
            "To limit exp. to selected photos, set Photos to Limited Access in iOS Settings, then pick the photos there."
        case (.full, .limited):
            "To give exp. your whole library, set Photos to Full Access in iOS Settings."
        case (.selected, .none), (.full, .none):
            "iOS has Photos set to None for exp. Allow access in iOS Settings first."
        default:
            nil
        }
    }

    private func pick(_ option: PhotoChoice) {
        choice = option
        switch option {
        case .off:
            preferences.photosEnabled = false
            Task { await scanner.cancel() }
        case .selected, .full:
            if permissions.photos == .notDetermined {
                // First time: iOS's own prompt offers the same three choices.
                Task {
                    let access = await permissions.requestPhotos()
                    preferences.photosEnabled = access.canScan
                    if access.canScan { scanner.start() }
                    choice = effective
                }
                return
            }
            preferences.photosEnabled = true
            if permissions.photos.canScan { scanner.start() }
            // The limited-library picker only opens from the explicit "Change selected photos" row,
            // never because a row was tapped.
        }
    }

    // MARK: Row

    private func row(_ option: PhotoChoice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: option.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.cobalt)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(option.title)
                    .font(.bodyMedium)
                    .foregroundStyle(Color.ink)
                Text(option.detail)
                    .font(.captionSmall)
                    .foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.cobalt)
                .opacity(current == option ? 1 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .contentShape(.rect)
    }
}

enum PhotoChoice: String, CaseIterable, Identifiable {
    case off, selected, full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .selected: "Selected photos"
        case .full: "Full access"
        }
    }

    var detail: String {
        switch self {
        case .off: "exp. doesn't look at your photos. You can still share photos into exp."
        case .selected: "Only the photos you pick."
        case .full: "Photos newest first, as far back as you chose."
        }
    }

    var symbol: String {
        switch self {
        case .off: "eye.slash"
        case .selected: "photo.badge.checkmark"
        case .full: "photo.stack"
        }
    }
}
