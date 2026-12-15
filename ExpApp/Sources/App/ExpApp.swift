import SwiftUI

@main
struct ExpApp: App {
    @State private var container = AppContainer.live()

    var body: some Scene {
        WindowGroup {
            RootExperienceShellView(container: container)
        }
    }
}
