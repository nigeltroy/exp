import SwiftUI

/// Settings › Read photos with: Apple (free, on the iPhone) or a provider billed to the person's key, with what
/// each costs. Choosing a paid provider asks first (`ProviderSwitchSheet`).
struct ProviderPickerView: View {
    @Environment(Preferences.self) private var preferences
    @Environment(UsageLedger.self) private var usage
    @State private var addingKey: AIProvider?
    @State private var switching: AIProvider?
    @State private var version = 0

    var body: some View {
        List {
            Section {
                ForEach(AIProvider.allCases) { provider in
                    let hasKey = version >= 0 && (!provider.needsKey || KeychainStore.shared.hasKey(for: provider))
                    Button {
                        choose(provider, hasKey: hasKey)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(provider.displayName)
                                    .font(.bodyMedium)
                                    .foregroundStyle(Color.ink)
                                Text(subtitle(for: provider))
                                    .font(.captionSmall)
                                    .foregroundStyle(Color.muted)
                            }
                            Spacer()
                            if preferences.aiProvider == provider {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.cobalt)
                            } else if !hasKey {
                                Text("Add key")
                                    .font(.body(15, relativeTo: .subheadline))
                                    .foregroundStyle(Color.cobalt)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(preferences.aiProvider == provider ? .isSelected : [])
                    .accessibilityIdentifier("provider.\(provider.rawValue)")
                }
            } footer: {
                SectionFooter("Apple reads photos on your iPhone for free. Other providers bill your key; prices are estimates from each provider’s list price. Switching doesn’t read old photos again. To do that, use Rescan photos.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .navigationTitle("Read photos with")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $addingKey) { provider in
            APIKeyEditor(provider: provider, hasKey: false) { newKey in
                guard let newKey else { return }
                try? KeychainStore.shared.setKey(newKey, for: provider)
                version += 1
                // With the key in, carry on to the switch.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    switching = provider
                }
            }
        }
        .sheet(item: $switching) { provider in
            ProviderSwitchSheet(provider: provider)
        }
    }

    /// "On your iPhone · Free", "Sent to Anthropic · about $1.24 per 100 photos"
    private func subtitle(for provider: AIProvider) -> String {
        guard provider.needsKey else { return "On your iPhone · Free" }
        return "Sent to \(Pricing.company(provider)) · \(Money.about(usage.costPerPhoto(provider) * 100)) per 100 photos"
    }

    private func choose(_ provider: AIProvider, hasKey: Bool) {
        guard provider != preferences.aiProvider else { return }
        if !hasKey { addingKey = provider }
        else if provider.needsKey { switching = provider }
        else { preferences.aiProvider = provider }
    }
}

/// "Read photos with Claude?": what it costs, and an optional rescan of photos with nothing found.
struct ProviderSwitchSheet: View {
    let provider: AIProvider

    @Environment(Preferences.self) private var preferences
    @Environment(UsageLedger.self) private var usage
    @Environment(PhotoScanner.self) private var scanner
    @Environment(\.dismiss) private var dismiss
    @State private var alsoRescan = false
    @State private var monthlyPhotos: Int?
    @State private var monthlyLoaded = false
    @State private var nothingFound = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Read photos with \(provider.displayName)?")
                .font(.body(22, weight: .semibold, relativeTo: .title2))
                .foregroundStyle(Color.ink)
            Text("New photos are sent to \(Pricing.company(provider)) and billed to your \(provider.displayName) key. Photos already read stay as they are.")
                .font(.body(15, relativeTo: .subheadline))
                .foregroundStyle(Color.slate)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                row("Each 100 photos", Money.approx(perPhoto * 100))
                Divider().padding(.leading, 16)
                // Left out when the library can't be counted.
                if !(monthlyLoaded && monthlyPhotos == nil) {
                    row("New photos a month", monthlyPhotos.map { "about \(ScanEstimate.count($0)) · \(Money.approx(Double($0) * perPhoto))" } ?? "…")
                    Divider().padding(.leading, 16)
                }
                Toggle(isOn: $alsoRescan) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Also rescan photos with nothing found").font(.bodyMedium).foregroundStyle(Color.ink)
                        Text("\(ScanEstimate.count(nothingFound)) photos · \(Money.approx(rescanCost)) · \(ScanEstimate.duration(photos: nothingFound, secondsPerPhoto: Pricing.secondsPerPhoto(provider)))")
                            .font(.captionSmall)
                            .foregroundStyle(Color.muted)
                    }
                }
                .tint(.cobalt)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier("switch.rescan")
            }
            .background(.white, in: .rect(cornerRadius: 16, style: .continuous))
            if alsoRescan, let left = usage.leftThisMonth(), let limit = usage.monthlyLimit, rescanCost > left {
                Text("That’s more than the \(Money.plain(left)) left of your \(Money.limit(limit)) monthly limit. exp. pauses at the limit and carries on \(usage.nextResetLabel()). You can change the limit in Settings › Usage.")
                    .font(.caption)
                    .foregroundStyle(Color.alertOrange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Use \(provider.displayName)") { confirm() }
                .buttonStyle(.primary)
                .accessibilityIdentifier("switch.confirm")
            Button("Cancel") { dismiss() }
                .font(.body(16, weight: .semibold, relativeTo: .callout))
                .foregroundStyle(Color.cobalt)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .padding(24)
        .background(Color.groupedBackground)
        .presentationDetents([.height(alsoRescan ? 560 : 520)])
        .presentationCornerRadius(38)
        .presentationBackground(Color.groupedBackground)
        .task {
            monthlyPhotos = await Task.detached { Self.averageMonthlyPhotos() }.value
            monthlyLoaded = true
            nothingFound = await scanner.rescanCount(.nothingFound)
        }
    }

    private var perPhoto: Double { usage.costPerPhoto(provider) }
    private var rescanCost: Double { Double(nothingFound) * perPhoto }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.bodyMedium).foregroundStyle(Color.ink)
            Spacer()
            Text(value).font(.body(15, relativeTo: .subheadline)).foregroundStyle(Color.slate)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
    }

    private func confirm() {
        preferences.aiProvider = provider
        let rescan = alsoRescan
        dismiss()
        if rescan { Task { await scanner.rescan(.nothingFound) } }
    }

    /// New photos a month, averaged over the last 3 months.
    /// Nil when exp. can't read the library.
    nonisolated static func averageMonthlyPhotos() -> Int? {
        let since = Calendar.current.date(byAdding: .month, value: -3, to: .now) ?? .now
        return PhotoScanner.photoCount(since: since).map { $0 / 3 }
    }
}

/// Settings › Your API keys: add, replace or remove a Claude, Gemini or OpenAI key. Stored in the Keychain.
struct APIKeysView: View {
    /// Called with the provider whose key changed.
    var onChange: (AIProvider) -> Void = { _ in }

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
                onChange(provider)
            }
        }
    }

    private func remove(_ provider: AIProvider) {
        try? KeychainStore.shared.removeKey(for: provider)
        if preferences.aiProvider == provider { preferences.aiProvider = .apple }
        version += 1
        onChange(provider)
    }
}

struct APIKeyEditor: View {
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
