import SwiftUI

/// Settings › Read photos with: Apple, or any provider that has a key.
struct ProviderPickerView: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        List {
            Section {
                ForEach(AIProvider.allCases) { provider in
                    let available = !provider.needsKey || KeychainStore.shared.hasKey(for: provider)
                    Button {
                        preferences.aiProvider = provider
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(provider.displayName)
                                    .font(.bodyMedium)
                                    .foregroundStyle(Color.ink)
                                Text(provider == .apple ? "Reads photos on your iPhone" : (available ? "Photos are sent to \(provider.displayName) to be read" : "Add a key first"))
                                    .font(.captionSmall)
                                    .foregroundStyle(Color.muted)
                            }
                            Spacer()
                            if preferences.aiProvider == provider {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.cobalt)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!available)
                    .opacity(available ? 1 : 0.45)
                    .accessibilityAddTraits(preferences.aiProvider == provider ? .isSelected : [])
                }
            } footer: {
                SectionFooter("Apple’s built-in AI works locally. With another provider, each photo exp. reads is sent to that provider using your key.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .navigationTitle("Read photos with")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Your API keys: add, replace or remove a Claude, Gemini or OpenAI key. Stored in the Keychain.
struct APIKeysView: View {
    var onChange: () -> Void = {}

    @Environment(Preferences.self) private var preferences
    @State private var editing: AIProvider?
    @State private var version = 0

    var body: some View {
        List {
            Section {
                ForEach(AIProvider.keyed) { provider in
                    let hasKey = version >= 0 && KeychainStore.shared.hasKey(for: provider)
                    Button {
                        editing = provider
                    } label: {
                        HStack {
                            Text(provider.displayName)
                                .font(.bodyMedium)
                                .foregroundStyle(Color.ink)
                            Spacer()
                            Text(hasKey ? "Added" : "Add key")
                                .font(.body(15, relativeTo: .subheadline))
                                .foregroundStyle(hasKey ? Color.muted : .cobalt)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        if hasKey {
                            Button("Remove", role: .destructive) { remove(provider) }
                        }
                    }
                }
            } footer: {
                SectionFooter("Keys are kept in the Keychain on this iPhone and only sent to their own provider.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .navigationTitle("Your API keys")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { provider in
            APIKeyEditor(provider: provider, hasKey: KeychainStore.shared.hasKey(for: provider)) { newKey in
                if let newKey {
                    try? KeychainStore.shared.setKey(newKey, for: provider)
                } else {
                    remove(provider)
                }
                version += 1
                onChange()
            }
        }
    }

    private func remove(_ provider: AIProvider) {
        try? KeychainStore.shared.removeKey(for: provider)
        if preferences.aiProvider == provider { preferences.aiProvider = .apple }
        version += 1
        onChange()
    }
}

private struct APIKeyEditor: View {
    let provider: AIProvider
    let hasKey: Bool
    /// A key to save, or nil to remove the existing one.
    let onSave: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("\(provider.displayName) API key", text: $key)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focused)
                } footer: {
                    Text("Photos exp. reads are sent to \(provider.displayName) when it's chosen under Read photos with.")
                }
                if hasKey {
                    Section {
                        Button("Remove key", role: .destructive) {
                            onSave(nil)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(hasKey ? "Replace key" : "Add key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(key)
                        dismiss()
                    }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(.cobalt)
    }
}
