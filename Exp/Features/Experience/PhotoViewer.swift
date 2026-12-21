import Photos
import SwiftUI
import UIKit

/// Full-screen source photo: pinch or double-tap to zoom, drag to pan, swipe down or tap Close to dismiss.
/// Loads the original from the photo library when exp. still has access, else shows the saved thumbnail.
struct PhotoViewer: View {
    let assetID: String?
    let thumbnail: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
                .opacity(1 - min(abs(dragOffset) / 400, 0.6))

            ZoomableImage(image: image ?? thumbnail, onSwipeDown: { offset, ended in
                if ended {
                    if offset > 120 { dismiss() } else { withAnimation(.snappy) { dragOffset = 0 } }
                } else {
                    dragOffset = offset
                }
            })
            .offset(y: dragOffset)
            .ignoresSafeArea()
            .accessibilityLabel("Source photo")
            .accessibilityHint("Pinch or double-tap to zoom")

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
        .statusBarHidden()
        .task { image = await Self.loadOriginal(assetID) }
    }

    /// The full-size photo, or nil if it's gone or access was removed.
    static func loadOriginal(_ assetID: String?) async -> UIImage? {
        guard let assetID,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject
        else { return nil }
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

/// UIScrollView-backed zoom: pinch, double-tap to zoom in and out, and pan while zoomed.
/// A downward drag at normal zoom reports its offset so the viewer can close.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let onSwipeDown: (CGFloat, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSwipeDown: onSwipeDown) }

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
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
        }
        context.coordinator.layout()
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var onSwipeDown: (CGFloat, Bool) -> Void
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?
        private var lastSize: CGSize = .zero

        init(onSwipeDown: @escaping (CGFloat, Bool) -> Void) { self.onSwipeDown = onSwipeDown }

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

        func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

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
