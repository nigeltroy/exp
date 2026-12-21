import Photos
import SwiftUI

/// Asks the person to turn on location for the Camera app. No app can change that setting, so this
/// explains why it helps and gives the exact path. It only helps photos taken from now on; older photos
/// without a location borrow one from photos taken around the same time (`PhotoLocationIndex`).
struct CameraLocationTip: View {
    @Environment(\.openURL) private var openURL
    @State private var missing: (count: Int, of: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "location.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.cobalt)
                    .accessibilityHidden(true)
                Text("Turn on location for Camera")
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
            }
            Text("Photos that know where they were taken let exp. find the right place, even when you're far from home.")
                .font(.caption)
                .foregroundStyle(Color.slate)
                .fixedSize(horizontal: false, vertical: true)
            if let missing, missing.count > 0 {
                Text("\(missing.count) of your last \(missing.of) photos have no location.")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.alertOrange)
            }
            Text("iOS Settings › Privacy & Security › Location Services › Camera › While Using the App")
                .font(.captionSmall)
                .foregroundStyle(Color.ink)
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: .rect(cornerRadius: 10, style: .continuous))
                .fixedSize(horizontal: false, vertical: true)
            Button("Open iOS Settings") { openURL(UIApplication.settingsURL) }
                .font(.bodyMedium)
                .tint(.cobalt)
                .accessibilityHint("Opens exp.'s page in iOS Settings. Go back to Settings, then Privacy & Security.")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tint, in: .rect(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.cameraLocationTip")
        .task { missing = await Self.countMissingLocations() }
    }

    /// Of the last 100 camera photos (not screenshots), how many have no location.
    static func countMissingLocations(sample: Int = 100) async -> (count: Int, of: Int)? {
        await Task.detached(priority: .utility) { () -> (count: Int, of: Int)? in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(format: "(mediaSubtypes & %d) == 0", PHAssetMediaSubtype.photoScreenshot.rawValue)
            options.fetchLimit = sample
            let result = PHAsset.fetchAssets(with: .image, options: options)
            guard result.count > 0 else { return nil }
            var missing = 0
            result.enumerateObjects { asset, _, _ in if asset.location == nil { missing += 1 } }
            return (missing, result.count)
        }.value
    }
}
