import ExpCore
import SwiftUI

/// Privacy-first settings screen for toggleable ingestion sources, AI extraction config, and reminders.
struct SettingsView: View {
    @Bindable var preferences: AppPreferencesStore
    let onRemindersChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var apiKeyDraft: String = ""
    @State private var savedKeyToast = false

    var body: some View {
        NavigationStack {
            Form {
                privacySourcesSection
                aiExtractionSection
                remindersSection
            }
            .navigationTitle("Settings & Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        onRemindersChanged()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                apiKeyDraft = preferences.activeAPIKey
            }
            .onChange(of: preferences.aiConfiguration.provider) { _, newProvider in
                preferences.aiConfiguration.modelName = newProvider.defaultModelName
                apiKeyDraft = preferences.activeAPIKey
            }
        }
    }

    private var privacySourcesSection: some View {
        Section {
            Toggle(isOn: $preferences.ingestion.isCameraPhotosEnabled) {
                Label("Camera Photos", systemImage: "camera.fill")
            }
            Toggle(isOn: $preferences.ingestion.isScreenshotsEnabled) {
                Label("Screenshots (IG Posts & Ads)", systemImage: "rectangle.dashed")
            }
            Toggle(isOn: $preferences.ingestion.isCalendarEnabled) {
                Label("Calendar Schedule", systemImage: "calendar")
            }

            HStack {
                Label("Instagram Likes & Saves", systemImage: "heart.rectangle")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Phase 2")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.16), in: Capsule())
            }
        } header: {
            Text("Ingestion Sources")
        } footer: {
            Text("exp only reads sources you explicitly enable. For Phase 1, screenshot Instagram posts you want saved.")
        }
    }

    private var aiExtractionSection: some View {
        Section {
            Picker("Provider", selection: $preferences.aiConfiguration.provider) {
                ForEach(AIProviderKind.allCases, id: \.self) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }

            if preferences.aiConfiguration.provider != .heuristicOffline {
                TextField("Model", text: $preferences.aiConfiguration.modelName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("API Key (stored in iOS Keychain)", text: $apiKeyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
                    Button("Save API Key") {
                        preferences.saveAPIKey(apiKeyDraft)
                        savedKeyToast = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ExpTheme.brandAccent)

                    if !preferences.activeAPIKey.isEmpty {
                        Button("Clear", role: .destructive) {
                            apiKeyDraft = ""
                            preferences.saveAPIKey("")
                            savedKeyToast = false
                        }
                    }
                }

                if savedKeyToast {
                    Label("Saved securely to iOS Keychain", systemImage: "lock.shield.fill")
                        .font(.caption)
                        .foregroundStyle(ExpTheme.statusOpen)
                }
            }
        } header: {
            Text("AI Extraction Engine")
        } footer: {
            Text("Without an API key, exp automatically falls back to on-device Vision OCR + MapKit enrichment.")
        }
    }

    private var remindersSection: some View {
        Section {
            Toggle(isOn: $preferences.reminders.isDailyMorningDigestEnabled) {
                Label("Daily Morning Date Reminders", systemImage: "sun.horizon.fill")
            }

            if preferences.reminders.isDailyMorningDigestEnabled {
                Stepper(
                    "Morning time: \(formattedMorningTime)",
                    value: $preferences.reminders.morningHour,
                    in: 5...12
                )
            }

            Toggle(isOn: $preferences.reminders.isLocationRemindersEnabled) {
                Label("Dynamic Location Reminders", systemImage: "location.circle.fill")
            }

            if preferences.reminders.isLocationRemindersEnabled {
                VStack(alignment: .leading) {
                    Text("Proximity radius: \(Int(preferences.reminders.geofenceRadiusMeters)) m")
                        .font(.subheadline)
                    Slider(value: $preferences.reminders.geofenceRadiusMeters, in: 150...1_000, step: 50)
                }
            }

            Toggle(isOn: $preferences.reminders.isWeeklyRoundupEnabled) {
                Label("Weekly Roundup Digest", systemImage: "newspaper.fill")
            }
        } header: {
            Text("Reminders & Notifications")
        } footer: {
            Text("Dynamic geofences automatically track your closest saved spots within Apple's 20-region CoreLocation limit.")
        }
    }

    private var formattedMorningTime: String {
        let minuteText = String(format: "%02d", preferences.reminders.morningMinute)
        return "\(preferences.reminders.morningHour):\(minuteText) AM"
    }
}
