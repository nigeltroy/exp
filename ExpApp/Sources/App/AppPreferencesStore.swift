import ExpCore
import Foundation
import Observation

/// Persists privacy-first source toggles, reminder schedules, AI configuration, and Keychain API keys.
@Observable
@MainActor
final class AppPreferencesStore {
    private enum Keys {
        static let ingestion = "exp.prefs.ingestion"
        static let reminders = "exp.prefs.reminders"
        static let aiConfig = "exp.prefs.aiConfig"
    }

    private let defaults: UserDefaults
    private let secretStore: SecretStore

    var ingestion: IngestionPreferences {
        didSet { save(ingestion, key: Keys.ingestion) }
    }

    var reminders: ReminderPreferences {
        didSet { save(reminders, key: Keys.reminders) }
    }

    var aiConfiguration: AIConfiguration {
        didSet { save(aiConfiguration, key: Keys.aiConfig) }
    }

    init(defaults: UserDefaults = .standard, secretStore: SecretStore) {
        self.defaults = defaults
        self.secretStore = secretStore
        self.ingestion = Self.load(IngestionPreferences.self, from: defaults, key: Keys.ingestion)
            ?? IngestionPreferences()
        self.reminders = Self.load(ReminderPreferences.self, from: defaults, key: Keys.reminders)
            ?? ReminderPreferences()
        self.aiConfiguration = Self.load(AIConfiguration.self, from: defaults, key: Keys.aiConfig)
            ?? AIConfiguration()
    }

    var activeAPIKey: String {
        switch aiConfiguration.provider {
        case .gemini:
            return secretStore.secret(for: MultimodalLLMExtractor.geminiAPIKeyName) ?? ""
        case .openAI:
            return secretStore.secret(for: MultimodalLLMExtractor.openAIAPIKeyName) ?? ""
        case .heuristicOffline:
            return ""
        }
    }

    func saveAPIKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch aiConfiguration.provider {
        case .gemini:
            try? secretStore.setSecret(trimmed.isEmpty ? nil : trimmed, for: MultimodalLLMExtractor.geminiAPIKeyName)
        case .openAI:
            try? secretStore.setSecret(trimmed.isEmpty ? nil : trimmed, for: MultimodalLLMExtractor.openAIAPIKeyName)
        case .heuristicOffline:
            break
        }
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, from defaults: UserDefaults, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
