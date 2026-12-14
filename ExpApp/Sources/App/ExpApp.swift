import ExpCore
import SwiftUI

@main
struct ExpApp: App {
    @State private var mapViewModel: ExperienceMapViewModel

    init() {
        let repository: ExperienceRepository
        if let container = try? SwiftDataExperienceRepository.makeDefaultContainer(inMemory: false) {
            repository = SwiftDataExperienceRepository(container: container)
        } else {
            repository = InMemoryExperienceRepository(seed: SampleExperienceFixtures.sampleSet())
        }
        _mapViewModel = State(initialValue: ExperienceMapViewModel(repository: repository))
    }

    var body: some Scene {
        WindowGroup {
            ExperienceMapView(viewModel: mapViewModel)
        }
    }
}
