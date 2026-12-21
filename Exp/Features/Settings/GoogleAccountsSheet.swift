import SwiftUI

/// Picks which of the iPhone's calendar accounts are Google. iOS doesn't say which provider an account
/// belongs to and people rename them ("Work", "Personal"), so exp. asks, with likely ones ticked.
struct GoogleAccountsSheet: View {
    @Environment(Preferences.self) private var preferences
    @Environment(PermissionCenter.self) private var permissions
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var picked: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                if permissions.calendarAccounts.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No Google account on this iPhone")
                                .font(.rowTitle)
                                .foregroundStyle(Color.ink)
                            Text("Add it in iOS Settings › Apps › Calendar › Calendar Accounts › Add Account › Google, with Calendars turned on. Then come back here.")
                                .font(.bodySmall)
                                .foregroundStyle(Color.slate)
                        }
                        .padding(.vertical, 6)
                        Button("Open iOS Settings") { openURL(UIApplication.settingsURL) }
                    }
                } else {
                    Section {
                        ForEach(permissions.calendarAccounts) { account in
                            Button {
                                if picked.contains(account.id) { picked.remove(account.id) } else { picked.insert(account.id) }
                            } label: {
                                HStack(spacing: 12) {
                                    GoogleLogo(size: 22)
                                        .opacity(picked.contains(account.id) ? 1 : 0.35)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(account.title)
                                            .font(.bodyMedium)
                                            .foregroundStyle(Color.ink)
                                        Text(account.calendarTitles.joined(separator: ", "))
                                            .font(.caption)
                                            .foregroundStyle(Color.slate)
                                            .lineLimit(2)
                                    }
                                    Spacer()
                                    if picked.contains(account.id) {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(Color.cobalt)
                                    }
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(picked.contains(account.id) ? .isSelected : [])
                        }
                    } header: {
                        Text("Calendar accounts on this iPhone")
                    } footer: {
                        Text("Select the accounts that are Google. exp. reads them through iOS, so there's nothing to sign in to. Your other calendars count as Apple Calendar.")
                    }
                }
            }
            .navigationTitle("Google Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        preferences.googleAccountIDs = Array(picked)
                        preferences.googleCalendarEnabled = !picked.isEmpty
                        dismiss()
                    }
                    .disabled(permissions.calendarAccounts.isEmpty)
                }
            }
            .onAppear {
                permissions.refreshCalendarSources()
                let saved = Set(preferences.googleAccountIDs).intersection(permissions.calendarAccounts.map(\.id))
                picked = saved.isEmpty
                    ? Set(permissions.calendarAccounts.filter(\.looksLikeGoogle).map(\.id))
                    : saved
            }
        }
    }
}

extension Preferences {
    /// Names of the accounts marked as Google that are still on the iPhone, e.g. "Work, Personal".
    func googleAccountNames(in accounts: [CalendarAccount]) -> String? {
        let names = accounts.filter { googleAccountIDs.contains($0.id) }.map(\.title)
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}
