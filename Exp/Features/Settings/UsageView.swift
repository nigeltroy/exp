import SwiftUI

/// Settings › Usage this month: spend against the monthly limit, by provider, and since the start.
struct UsageView: View {
    @Environment(UsageLedger.self) private var usage
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @Environment(PhotoScanner.self) private var scanner

    var body: some View {
        List {
            Section { hero }
            Section {
                ForEach(AIProvider.allCases) { provider in
                    tallyRow(provider, usage.thisMonth()[provider])
                }
            } header: {
                SectionHeader("This month by provider")
            }
            Section {
                Picker("Pause reading at", selection: limitBinding) {
                    ForEach(UsageLedger.limitOptions, id: \.self) { limit in
                        Text(limit.map(Money.limit) ?? "No limit").tag(limit)
                    }
                }
                .pickerStyle(.menu)
                .font(.bodyMedium)
                .tint(.cobalt)
                .accessibilityIdentifier("usage.limit")
            } header: {
                SectionHeader("Monthly limit")
            } footer: {
                SectionFooter("At the limit, exp. stops sending photos to your provider until the 1st and tells you on the Map. Choose No limit to never pause.")
            }
            Section {
                ForEach(AIProvider.allCases) { provider in
                    tallyRow(provider, usage.sinceStart()[provider])
                }
            } header: {
                SectionHeader("Since you started")
            } footer: {
                SectionFooter("Estimates use each provider’s list price and the size of each request. Your provider’s bill is the final word.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.groupedBackground)
        .navigationTitle("Usage")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var limitBinding: Binding<Double?> {
        Binding(
            get: { usage.monthlyLimit },
            set: { newLimit in
                usage.monthlyLimit = newLimit
                // A higher limit (or none) carries on a paused scan at once.
                if scanner.limitPausedUntil != nil { model.resumeReading() }
            }
        )
    }

    private var hero: some View {
        let spent = usage.spentThisMonth()
        let month = Date.now.formatted(.dateTime.month(.wide))
        let provider = preferences.aiProvider
        let photos = usage.thisMonth()[provider]?.photos ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(month) so far").font(.caption).foregroundStyle(Color.muted)
            Text(Money.approx(spent))
                .font(.custom("SpaceGrotesk-Bold", size: 40, relativeTo: .largeTitle))
                .foregroundStyle(Color.ink)
            Text("\(photos.formatted()) photos read with \(provider.displayName)")
                .font(.caption).foregroundStyle(Color.slate)
            if let limit = usage.monthlyLimit {
                ProgressBar(value: limit > 0 ? spent / limit : 1, height: 8)
                    .padding(.top, 8)
                HStack {
                    Text("\(Money.plain(spent)) of your \(Money.limit(limit)) limit")
                    Spacer()
                    Text("Resets \(usage.nextResetLabel())")
                }
                .font(.caption)
                .foregroundStyle(Color.muted)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func tallyRow(_ provider: AIProvider, _ tally: ProviderTally?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.displayName).font(.bodyMedium).foregroundStyle(Color.ink)
                Text("\((tally?.photos ?? 0).formatted()) photos").font(.captionSmall).foregroundStyle(Color.muted)
            }
            Spacer()
            Text(provider.needsKey ? Money.approx(tally?.cost ?? 0) : "Free")
                .font(.body(15, relativeTo: .subheadline))
                .foregroundStyle(Color.slate)
        }
    }
}
