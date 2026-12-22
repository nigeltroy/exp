import Photos
import SwiftUI
import UIKit

/// Full-screen source photos: pinch or double-tap to zoom, drag to pan, swipe down or tap Close to dismiss.
/// With several photos (a merged experience) it pages between them. When the photo holds more than one
/// experience, a panel at the bottom lists them; it hides while zoomed in.
/// Loads each original from the photo library when exp. still has access, else shows the saved thumbnail.
struct PhotoViewer: View {
    let photos: [SourcePhoto]
    var startIndex: Int = 0
    /// The experience whose detail opened the viewer ("Viewing" in the panel), if one did.
    var current: Experience?
    /// The experiences found in a picture, by its group ID (`SourcePhoto.groupID`).
    var experiencesInPhoto: (String) -> [Experience] = { _ in [] }
    /// Opens another experience's detail (the viewer closes first).
    var onOpen: (Experience) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var dragOffset: CGFloat = 0
    @State private var isZoomed = false
    /// The experiences in the picture on screen, loaded once per page rather than on every frame.
    @State private var inPhoto: [Experience] = []

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
                .opacity(1 - min(abs(dragOffset) / 400, 0.6))

            TabView(selection: $page) {
                ForEach(Array(photos.enumerated()), id: \.offset) { index, photo in
                    ViewerPage(photo: photo, onSwipeDown: swipedDown, onZoom: { isZoomed = $0 })
                        .accessibilityLabel(photos.count > 1 ? "Photo \(index + 1) of \(photos.count)" : "Source photo")
                        .accessibilityHint("Pinch or double-tap to zoom")
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 && !isZoomed ? .automatic : .never))
            .offset(y: dragOffset)
            .ignoresSafeArea()

            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.18), in: .circle)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 16)
            .padding(.top, 8)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("photoViewer.close")
        }
        .overlay(alignment: .bottom) {
            if inPhoto.count >= 2, !isZoomed, dragOffset == 0 {
                ExperiencesInPhotoPanel(experiences: inPhoto, current: current) { other in
                    // The detail pushes `other` once the viewer has gone (see its onDismiss).
                    onOpen(other)
                    dismiss()
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 34)
                // 34 pt from the screen's bottom edge, not from above the home indicator.
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.container, edges: .bottom)
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: isZoomed)
        .statusBarHidden()
        .onAppear {
            page = min(startIndex, max(photos.count - 1, 0))
            loadInPhoto()
        }
        .onChange(of: page) {
            // A new page starts at normal zoom, so the panel shows again.
            isZoomed = false
            loadInPhoto()
        }
    }

    private func loadInPhoto() {
        guard photos.indices.contains(page), let groupID = photos[page].groupID else { inPhoto = []; return }
        inPhoto = experiencesInPhoto(groupID)
    }

    private func swipedDown(_ offset: CGFloat, _ ended: Bool) {
        if ended {
            if offset > 120 { dismiss() } else { withAnimation(.snappy) { dragOffset = 0 } }
        } else {
            dragOffset = offset
        }
    }

    /// The full-size photo, or nil if it's gone or access was removed.
    static func loadOriginal(_ assetID: String?) async -> UIImage? {
        guard let assetID, let asset = PhotoLibraryImages.asset(assetID) else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let target = CGSize(width: 2400, height: 2400)
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFit, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !degraded { continuation.resume(returning: image) }
            }
        }
    }
}

/// One photo in the viewer: the saved thumbnail first, then the original once loaded; the missing placeholder
/// if it's gone.
private struct ViewerPage: View {
    let photo: SourcePhoto
    let onSwipeDown: (CGFloat, Bool) -> Void
    let onZoom: (Bool) -> Void
    @State private var original: UIImage?
    @State private var isMissing = false
    /// Couldn't load it now (offline iCloud, limited access), though it may still be in the library.
    @State private var isUnavailable = false

    var body: some View {
        Group {
            if let image = original ?? photo.thumbnail.flatMap(UIImage.init(data:)) {
                ZoomableImage(image: image, onSwipeDown: onSwipeDown, onZoom: onZoom)
            } else if isMissing {
                MissingPhotoPlaceholder(style: .large, cornerRadius: 0)
                    .frame(maxWidth: 358, maxHeight: 240)
                    .clipShape(.rect(cornerRadius: Radius.tile, style: .continuous))
            } else if isUnavailable {
                Image(systemName: "photo")
                    .font(.system(size: 36, weight: .regular))
                    .foregroundStyle(.white.opacity(0.5))
                    .accessibilityLabel("Photo not available right now")
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: photo) {
            original = await PhotoViewer.loadOriginal(photo.assetID)
            isMissing = original == nil && photo.thumbnail == nil && photo.assetID.map(PhotoLibraryImages.isGone) ?? true
            isUnavailable = original == nil && photo.thumbnail == nil && !isMissing
        }
    }
}

/// The bottom panel listing the experiences in the photo on screen.
private struct ExperiencesInPhotoPanel: View {
    let experiences: [Experience]
    let current: Experience?
    let onOpen: (Experience) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(experiences.count) experiences in this photo")
                .font(.body(13, weight: .semibold, relativeTo: .footnote))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 10)
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(experiences) { experience in
                let isCurrent = experience.id == current?.id
                Button { if !isCurrent { onOpen(experience) } } label: {
                    HStack(spacing: 12) {
                        CategoryDot(category: experience.category, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(experience.name)
                                .font(.rowTitle)
                                .foregroundStyle(.white)
                            Text(experience.rowDetail(here: nil))
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer(minLength: 0)
                        if isCurrent {
                            Text("Viewing")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .frame(minHeight: 56 - 12)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 16)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                // Not .disabled: that fades the row, and the design shows "Viewing" at full strength.
                .allowsHitTesting(!isCurrent)
                .accessibilityIdentifier("photoViewer.panel.row")
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 28, style: .continuous))
        .background(Color(red: 44 / 255, green: 44 / 255, blue: 52 / 255).opacity(0.82),
                    in: .rect(cornerRadius: 28, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

/// UIScrollView-backed zoom: pinch, double-tap to zoom in and out, and pan while zoomed.
/// A downward drag at normal zoom reports its offset so the viewer can close.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let onSwipeDown: (CGFloat, Bool) -> Void
    /// True while zoomed in above 1×.
    var onZoom: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onSwipeDown: onSwipeDown, onZoom: onZoom) }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = LayoutReportingScrollView()
        scrollView.onLayout = { [weak coordinator = context.coordinator] in coordinator?.layout() }
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.isAccessibilityElement = true
        imageView.accessibilityIdentifier = "photoViewer.image"
        imageView.accessibilityLabel = "Source photo"
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.delegate = context.coordinator
        scrollView.addGestureRecognizer(pan)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.onSwipeDown = onSwipeDown
        context.coordinator.onZoom = onZoom
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
        }
        context.coordinator.layout()
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var onSwipeDown: (CGFloat, Bool) -> Void
        var onZoom: (Bool) -> Void
        private var wasZoomed = false
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?
        private var lastSize: CGSize = .zero

        init(onSwipeDown: @escaping (CGFloat, Bool) -> Void, onZoom: @escaping (Bool) -> Void) {
            self.onSwipeDown = onSwipeDown
            self.onZoom = onZoom
        }

        func layout() {
            guard let scrollView, let imageView else { return }
            let size = scrollView.bounds.size
            guard size != .zero, scrollView.zoomScale == 1, !scrollView.isZooming else { return }
            if size != lastSize || imageView.bounds.size != size {
                lastSize = size
                imageView.frame = CGRect(origin: .zero, size: size)
                scrollView.contentSize = size
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centre()
            let zoomed = scrollView.zoomScale > 1.01
            if zoomed != wasZoomed {
                wasZoomed = zoomed
                onZoom(zoomed)
            }
        }

        private func centre() {
            guard let scrollView, let imageView else { return }
            let offsetX = max((scrollView.bounds.width - scrollView.contentSize.width) / 2, 0)
            let offsetY = max((scrollView.bounds.height - scrollView.contentSize.height) / 2, 0)
            imageView.center = CGPoint(x: scrollView.contentSize.width / 2 + offsetX,
                                       y: scrollView.contentSize.height / 2 + offsetY)
        }

        @objc func doubleTapped(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1 {
                scrollView.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let scale: CGFloat = 2.5
                let size = CGSize(width: scrollView.bounds.width / scale, height: scrollView.bounds.height / scale)
                scrollView.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                           width: size.width, height: size.height), animated: true)
            }
        }

        @objc func panned(_ gesture: UIPanGestureRecognizer) {
            guard let scrollView, scrollView.zoomScale == 1 else { return }
            let y = max(gesture.translation(in: scrollView).y, 0)
            switch gesture.state {
            case .changed: onSwipeDown(y, false)
            case .ended, .cancelled, .failed: onSwipeDown(y, true)
            default: break
            }
        }

        /// The swipe-to-close pan only starts at normal zoom and mostly downward.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer, let scrollView, pan.view === scrollView,
                  pan !== scrollView.panGestureRecognizer else { return true }
            let velocity = pan.velocity(in: scrollView)
            return scrollView.zoomScale == 1 && velocity.y > abs(velocity.x)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Tells the coordinator when SwiftUI gives the scroll view its real size, so the image fills it.
private final class LayoutReportingScrollView: UIScrollView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}
