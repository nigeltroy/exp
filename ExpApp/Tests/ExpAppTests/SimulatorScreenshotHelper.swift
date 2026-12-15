import SwiftUI
import UIKit
import XCTest

@MainActor
enum SimulatorScreenshotHelper {
    /// Renders a SwiftUI view inside the live iOS Simulator window and writes a PNG to `EXP_SCREENSHOT_DIR`.
    static func capture<V: View>(
        _ view: V,
        named name: String,
        interfaceStyle: UIUserInterfaceStyle = .light,
        settleSeconds: TimeInterval = 0.8,
        testCase: XCTestCase
    ) {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = interfaceStyle

        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first

        let window: UIWindow
        if let windowScene {
            window = UIWindow(windowScene: windowScene)
            window.frame = windowScene.coordinateSpace.bounds
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        }

        window.overrideUserInterfaceStyle = interfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        RunLoop.main.run(until: Date().addingTimeInterval(settleSeconds))
        window.layoutIfNeeded()

        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        let image = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }

        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        testCase.add(attachment)

        if let outputDir = ProcessInfo.processInfo.environment["EXP_SCREENSHOT_DIR"], !outputDir.isEmpty {
            let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            let fileURL = dirURL.appendingPathComponent("\(name).png")
            if let pngData = image.pngData() {
                try? pngData.write(to: fileURL)
            }
        }

        window.isHidden = true
    }
}
