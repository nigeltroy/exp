import SwiftUI
import SwiftData
import CoreLocation

extension View {
    /// Injects the app's services the same way for the app and for previews.
    func appEnvironment(_ model: AppModel) -> some View {
        environment(model)
            .environment(model.preferences)
            .environment(model.permissions)
            .environment(model.location)
            .environment(model.scanner)
            .environment(model.usage)
            .modelContainer(model.container)
    }
}

#if DEBUG
extension AppModel {
    /// In-memory store and throwaway defaults, for SwiftUI previews.
    static let preview: AppModel = {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: Experience.self, ScannedPhoto.self, ExperienceReport.self,
                                               PhotoTag.self, PhotoTrace.self, configurations: configuration)
        let defaults = UserDefaults(suiteName: "exp.preview") ?? .standard
        return AppModel(container: container, preferences: Preferences(defaults: defaults))
    }()

    /// Preview model with a few experiences on the map and lists.
    static let previewWithExperiences: AppModel = {
        let model = AppModel.preview
        let context = model.container.mainContext
        context.insert(Experience(name: "Hay", summary: "Furniture store", category: .furniture,
                                  address: "Strøget 31", coordinate: .init(latitude: 55.678, longitude: 12.575),
                                  openingHours: "Mon-Sat 10 AM-6 PM", source: .photo))
        context.insert(Experience(name: "Soft Goods", summary: "T-shirt brand", category: .clothing, source: .screenshot))
        context.insert(Experience(name: "Night market", summary: "Street food market", category: .market,
                                  eventDate: Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: .now),
                                  source: .shared))
        return model
    }()
}

#Preview("Welcome") {
    WelcomeStep(onStart: {})
}

#Preview("Onboarding") {
    OnboardingFlow()
        .appEnvironment(.preview)
}

#Preview("Tabs, empty") {
    MainTabView()
        .appEnvironment(.preview)
}

#Preview("To-do with experiences") {
    TodoTab()
        .appEnvironment(.previewWithExperiences)
}

#Preview("Settings") {
    SettingsTab()
        .appEnvironment(.preview)
}

#Preview("FAQ") {
    NavigationStack { FAQView() }
}
#endif
