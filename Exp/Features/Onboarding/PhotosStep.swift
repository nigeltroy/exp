import SwiftUI

/// "Start with your photos": what exp. does with them, and that notifications are off. Continue shows iOS's Photos
/// prompt, unless it was answered before, then opens the Map whatever the answer.
struct PhotosStep: View {
    @Environment(AppModel.self) private var model
    @Environment(PermissionCenter.self) private var permissions
    @Environment(Preferences.self) private var preferences
    @State private var isAsking = false

    var body: some View {
        VStack(spacing: 0) {
            // The title scrolls with the sheet, so large text never squeezes it; the button stays put.
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        sheet
                            .frame(maxHeight: .infinity, alignment: .top)
                            .background(.white, in: .rect(topLeadingRadius: Radius.sheet, topTrailingRadius: Radius.sheet, style: .continuous))
                    }
                    .frame(minHeight: proxy.size.height, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            Button("Continue", action: start)
                .buttonStyle(.primary)
                .disabled(isAsking)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .background(.white)
        }
        .background {
            VStack(spacing: 0) {
                Color.cobalt
                Color.white
            }
            .ignoresSafeArea()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Start with your photos")
                .font(.titleOnboarding)
                .displayTracking(36)
                .lineHeight(.multiple(factor: 1.02))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text("exp. looks for things you meant to try and puts them on your map.")
                .font(.bodyLarge)
                .lineSpacing(4)
                .foregroundStyle(Color.headerLabel)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        // 78 pt from the top of a screen with a 62 pt status bar.
        .padding(.top, 16)
        .padding(.bottom, 26)
        .background { Color.cobalt }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 26) {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color.tintStrong)
                .frame(height: 206)
                .overlay { Image("HowExtract").resizable().frame(width: 190, height: 190) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 18) {
                fact("iphone", "Stays on your iPhone", "Photos are read and saved here. No account.")
                fact("clock.arrow.circlepath", "Starts with the last 6 months", "Go further back any time in Settings.")
                fact("bell.slash", "Notifications are off", "Turn on only the ones you want in Settings.")
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 16)
    }

    private func fact(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            IconTile(systemImage: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.cardTitle)
                    .foregroundStyle(Color.ink)
                Text(detail)
                    .font(.body(15, relativeTo: .subheadline))
                    .lineSpacing(2)
                    .foregroundStyle(Color.slate)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func start() {
        isAsking = true
        Task {
            var access = permissions.photos
            if access == .notDetermined { access = await permissions.requestPhotos() }
            preferences.photosEnabled = access.canScan
            model.completeOnboarding()
        }
    }
}
