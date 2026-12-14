import ExpCore
import SwiftUI

@main
struct ExpApp: App {
    var body: some Scene {
        WindowGroup {
            BootstrapRootView()
        }
    }
}

struct BootstrapRootView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "map.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("exp")
                .font(.largeTitle.bold())
            Text("Core engine \(ExpCoreInfo.version)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
