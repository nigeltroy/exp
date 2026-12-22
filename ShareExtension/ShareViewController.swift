import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// "Share › exp." from Photos, Instagram, Safari and other apps. Queues the item for the app to read
/// next time it opens, so the extension stays light and nothing is sent anywhere from here.
final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareView(state: state, onDone: { [weak self] in self?.finish() }))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)

        Task { await saveSharedItems() }
    }

    private func saveSharedItems() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        let caption = (extensionContext?.inputItems as? [NSExtensionItem])?
            .compactMap { $0.attributedContentText?.string }
            .first

        var images: [Data] = []
        var url: URL?
        var text: String? = caption

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
               let data = await Self.loadImageJPEG(from: provider) {
                images.append(data)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier), url == nil {
                url = await Self.loadURL(from: provider)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), text == nil {
                text = await Self.loadText(from: provider)
            }
        }

        do {
            if images.isEmpty {
                guard url != nil || text != nil else { throw CocoaError(.fileReadUnknown) }
                try ShareInbox.save(imageJPEG: nil, text: text, url: url)
            } else {
                for image in images {
                    try ShareInbox.save(imageJPEG: image, text: text, url: url)
                }
            }
            state.phase = .saved(count: max(images.count, 1))
        } catch {
            state.phase = .failed
        }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    // MARK: Loading

    private nonisolated static func loadImageJPEG(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: .image) { data, _ in
                guard let data, let image = UIImage(data: data) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Self.downscaledJPEG(image))
            }
        }
    }

    private nonisolated static func downscaledJPEG(_ image: UIImage) -> Data? {
        let maxDimension: CGFloat = 1600
        let scale = min(1, maxDimension / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.85)
    }

    private nonisolated static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url)
            }
        }
    }

    private nonisolated static func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                continuation.resume(returning: text)
            }
        }
    }
}

@Observable
final class ShareState {
    enum Phase: Equatable {
        case saving
        case saved(count: Int)
        case failed
    }

    var phase: Phase = .saving
}

private struct ShareView: View {
    let state: ShareState
    let onDone: () -> Void

    private let cobalt = Color(red: 31 / 255, green: 59 / 255, blue: 1)
    private let ink = Color(red: 11 / 255, green: 15 / 255, blue: 46 / 255)
    private let slate = Color(red: 75 / 255, green: 81 / 255, blue: 128 / 255)

    var body: some View {
        VStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(cobalt)
                .frame(width: 56, height: 56)
                .overlay {
                    Text("exp.")
                        .font(.custom("SpaceGrotesk-Bold", fixedSize: 18))
                        .foregroundStyle(.white)
                }
                .accessibilityHidden(true)

            switch state.phase {
            case .saving:
                ProgressView("Adding to exp.")
            case .saved(let count):
                Text(count == 1 ? "Added to exp." : "Added \(count) to exp.")
                    .font(.custom("Inter-SemiBold", size: 20, relativeTo: .title3))
                    .foregroundStyle(ink)
                Text("exp. works out what it is the next time you open it, and puts it on your map.")
                    .font(.custom("Inter-Regular", size: 15, relativeTo: .body))
                    .foregroundStyle(slate)
                    .multilineTextAlignment(.center)
            case .failed:
                Text("Couldn't add this")
                    .font(.custom("Inter-SemiBold", size: 20, relativeTo: .title3))
                    .foregroundStyle(ink)
                Text("Try sharing a photo, a screenshot or a link.")
                    .font(.custom("Inter-Regular", size: 15, relativeTo: .body))
                    .foregroundStyle(slate)
                    .multilineTextAlignment(.center)
            }

            Button(action: onDone) {
                Text("Done")
                    .font(.custom("Inter-SemiBold", size: 17, relativeTo: .headline))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(cobalt, in: .capsule)
            }
            .buttonStyle(.plain)
            .disabled(state.phase == .saving)
            // .plain doesn't dim the custom label when disabled; the design shows it at 40% while adding.
            .opacity(state.phase == .saving ? 0.4 : 1)
            .padding(.top, 8)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
        .preferredColorScheme(.light)
    }
}
