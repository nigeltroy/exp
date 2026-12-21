import SwiftUI

/// Onboarding step 3: "Where's home?". Photos with no location of their own (and none to borrow from
/// photos taken around then) are looked up around home, instead of wherever the phone happens to be.
struct HomeCard: View {
    @Environment(Preferences.self) private var preferences
    @State private var showPicker = false

    var body: some View {
        Button { showPicker = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "house.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.cobalt, in: .rect(cornerRadius: 32 * 0.225, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Where's home?")
                        .font(.rowTitle)
                        .foregroundStyle(Color.ink)
                    Text(preferences.homeLocation?.name ?? "Helps place photos that don't say where they were taken.")
                        .font(.caption)
                        .foregroundStyle(preferences.homeLocation == nil ? Color.slate : Color.cobalt)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(preferences.homeLocation == nil ? "Set" : "Change")
                    .font(.body(14, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Color.cobalt)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(Color.tint, in: .capsule)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: .rect(cornerRadius: Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(preferences.homeLocation == nil ? Color.border : Color.cobalt, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.home")
        .sheet(isPresented: $showPicker) {
            NavigationStack {
                HomeLocationView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showPicker = false }
                        }
                    }
            }
        }
    }
}
