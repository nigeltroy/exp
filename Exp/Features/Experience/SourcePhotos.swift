import Photos
import SwiftUI
import UIKit

/// Loads source photos from the library and remembers which ones are gone.
@MainActor
enum PhotoLibraryImages {
    private static var missing: Set<String> = []
    private static var present: Set<String> = []

    /// Whether exp. can say for sure the photo is no longer in the library: only with full access, where a
    /// photo that isn't found was deleted. With limited or no access it may just be out of reach, and an iCloud
    /// photo that won't download offline is still there. Never asks for access.
    static func isGone(_ assetID: String) -> Bool {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return false }
        if present.contains(assetID) { return false }
        if missing.contains(assetID) { return true }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject != nil
        if found { present.insert(assetID) } else { missing.insert(assetID) }
        return !found
    }

    /// The asset, if exp. may look it up. With access not decided yet, a fetch could bring up the iOS prompt.
    static func asset(_ assetID: String) -> PHAsset? {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            return PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject
        default:
            return nil
        }
    }

    /// A display-size copy of the photo, or nil if it can't be loaded now.
    static func image(_ assetID: String, maxDimension: CGFloat = 1200) async -> UIImage? {
        guard let asset = asset(assetID) else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: maxDimension, height: maxDimension),
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

/// One source photo of an experience: a shared picture (its saved thumbnail) or a library photo, loaded from the
/// library, with the saved thumbnail standing in for the first.
struct SourcePhoto: Identifiable, Hashable {
    var assetID: String?
    var thumbnail: Data?
    /// Groups the experiences found in this picture: the library photo's ID or the shared picture's.
    var groupID: String?
    var id: String { assetID ?? groupID ?? "thumbnail" }

    /// The pictures of an experience, in order: a shared picture first, then library photos. Empty when it has
    /// none (shared text or a link).
    static func all(for experience: Experience) -> [SourcePhoto] {
        var pages: [SourcePhoto] = []
        let shared = experience.hasSharedPicture
        if shared, let thumbnail = experience.thumbnail {
            pages.append(SourcePhoto(assetID: nil, thumbnail: thumbnail, groupID: experience.sharedImageID))
        }
        for (index, id) in experience.sourceAssetIDs.enumerated() {
            pages.append(SourcePhoto(assetID: id, thumbnail: !shared && index == 0 ? experience.thumbnail : nil, groupID: id))
        }
        if pages.isEmpty, let thumbnail = experience.thumbnail {
            pages.append(SourcePhoto(assetID: nil, thumbnail: thumbnail, groupID: nil))
        }
        return pages
    }

    /// Nothing to show: no saved thumbnail, and the photo was deleted from the library (`PhotoLibraryImages.isGone`).
    @MainActor
    var isMissing: Bool {
        guard thumbnail == nil else { return false }
        guard let assetID else { return true }
        return PhotoLibraryImages.isGone(assetID)
    }
}

/// Grey tile with the `photo.missing` icon, for a source photo that's no longer in the library.
/// Sizes from the handoff: 48 pt and smaller, icon only at 20 pt; 65–159 pt, 28 pt icon; detail size, 36 pt icon
/// with the caption.
struct MissingPhotoPlaceholder: View {
    enum Style {
        /// To-do and Search thumbnails (48 pt and smaller).
        case small
        /// 65–159 pt.
        case medium
        /// The detail photo area, with the caption.
        case large
    }

    var style: Style
    var cornerRadius: CGFloat = Radius.tile

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.missingPhotoBackground)
            .overlay {
                VStack(spacing: 10) {
                    Image("photo.missing")
                        .renderingMode(.template)
                        .resizable()
                        .frame(width: iconSize, height: iconSize)
                        .foregroundStyle(Color.missingPhotoIcon)
                    if style == .large {
                        Text("Photo no longer in your library")
                            .font(.body(14, weight: .medium, relativeTo: .subheadline))
                            .foregroundStyle(Color.muted)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo no longer in your library")
    }

    private var iconSize: CGFloat {
        switch style {
        case .small: 20
        case .medium: 28
        case .large: 36
        }
    }
}

/// A source photo filling its frame: the thumbnail, the photo from the library, or the missing placeholder.
struct SourcePhotoImage: View {
    let photo: SourcePhoto
    var placeholderStyle: MissingPhotoPlaceholder.Style = .large
    @State private var loaded: UIImage?
    @State private var isMissing = false
    @State private var isUnavailable = false

    var body: some View {
        Group {
            if let image = thumbnailImage ?? loaded {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if isMissing {
                MissingPhotoPlaceholder(style: placeholderStyle)
            } else if isUnavailable {
                // Still in the library but not loadable now (offline iCloud, limited access).
                Color.missingPhotoBackground
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 28))
                            .foregroundStyle(Color.missingPhotoIcon)
                    }
                    .accessibilityLabel("Photo not available right now")
            } else {
                Color.missingPhotoBackground
            }
        }
        .task(id: photo) {
            guard thumbnailImage == nil else { return }
            if photo.isMissing {
                isMissing = true
            } else if let assetID = photo.assetID {
                loaded = await PhotoLibraryImages.image(assetID)
                // Not loading (offline iCloud, limited access) isn't the same as deleted.
                isMissing = loaded == nil && PhotoLibraryImages.isGone(assetID)
                isUnavailable = loaded == nil && !isMissing
            }
        }
    }

    private var thumbnailImage: UIImage? { photo.thumbnail.flatMap(UIImage.init(data:)) }
}

/// The page dots under a paging photo: 7 pt circles, 8 pt apart, white for the current page and white at 55%
/// for the others, each with a 2 pt shadow.
struct PhotoPageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(.white.opacity(index == current ? 1 : 0.55))
                    .frame(width: 7, height: 7)
                    .shadow(color: .black.opacity(0.4), radius: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

extension Color {
    /// Background of a missing source photo (#E9EBF3).
    static let missingPhotoBackground = Color(hex: 0xE9EBF3)
    /// The `photo.missing` icon (#6E7499).
    static let missingPhotoIcon = Color(hex: 0x6E7499)
}

extension Experience {
    /// The detail's Found row: "From 3 photos" when merged from several, "From a photo · 2 found" when the
    /// photo held more than one experience, else "From a photo".
    static func foundLabel(source: ExperienceSource, photoCount: Int, foundInPhoto: Int) -> String {
        if photoCount >= 2 { return "From \(photoCount) photos" }
        let base = source.fromLabel.capitalizedFirst
        return foundInPhoto >= 2 ? "\(base) · \(foundInPhoto) found" : base
    }
}
