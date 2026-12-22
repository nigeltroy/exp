import SwiftUI

/// B5 "5 of 6": map illustration with a radius ring and sample nudge. "Allow location" asks for When In Use.
struct NearbyStep: View {
    let onBack: () -> Void
    let onContinue: () -> Void

    @Environment(LocationService.self) private var location
    @Environment(Preferences.self) private var preferences
    @State private var isRequesting = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                OnboardingHeader(step: 5, onBack: onBack)
                Text("Get notified when you're close to an experience")
                    .font(.titleOnboarding)
                    .displayTracking(36)
                    .lineSpacing(-4)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 18)
                    .accessibilityAddTraits(.isHeader)
                    .onboardingEntrance(0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            NearbyIllustration()
                .frame(height: 250)
                .onboardingEntrance(1)

            OnboardingSheet(spacing: 12) {
                Text("exp. checks your location against places you've saved, locally. It never tracks where you've been.")
                    .font(.bodyMedium)
                    .lineSpacing(5)
                    .foregroundStyle(Color.slateDeep)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.cobalt)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text(statusText)
                        .font(.caption)
                        .lineSpacing(3)
                        .foregroundStyle(Color.slate)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tint, in: .rect(cornerRadius: Radius.tile, style: .continuous))
            } footer: {
                if location.access == .notDetermined {
                    Button("Allow location", action: request)
                        .buttonStyle(.primary)
                        .disabled(isRequesting)
                    Button("Not now", action: onContinue)
                        .buttonStyle(.secondary)
                } else if location.access.isAuthorized && !preferences.nearbyNudgesEnabled {
                    // iOS already allows location (for example after a reset): still ask, don't assume.
                    Button("Turn on nearby nudges") {
                        preferences.nearbyNudgesEnabled = true
                        onContinue()
                    }
                    .buttonStyle(.primary)
                    Button("Not now", action: onContinue)
                        .buttonStyle(.secondary)
                } else {
                    Button("Continue", action: onContinue)
                        .buttonStyle(.primary)
                }
            }
        }
        .onboardingBackground()
    }

    private var statusText: String {
        switch location.access {
        case .notDetermined:
            "iOS asks in two steps. Now it’s “While Using App”. Later, when a nudge is first due, exp. asks for “Always” so it can remind you with the app closed."
        case .whenInUse, .always:
            "Location on while you use exp. The first time a nearby nudge is due, exp. will ask once more so it can remind you in the background."
        case .denied:
            "Location is off. The map still works, and you can turn nudges on later in Settings."
        }
    }

    private func request() {
        isRequesting = true
        Task {
            let access = await location.requestWhenInUse()
            preferences.nearbyNudgesEnabled = access.isAuthorized
            isRequesting = false
            await OnboardingAdvance.afterPrompt(onContinue)
        }
    }
}

/// Street lines, dashed radius ring, walking path and user dot (exact SVG), plus the pin and sample nudge.
private struct NearbyIllustration: View {
    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / 390
            ZStack(alignment: .topLeading) {
                Image("NearbyMap")
                    .resizable()
                    .frame(width: proxy.size.width, height: 250)
                    .accessibilityHidden(true)

                // White teardrop pin at the ring centre (250, 118).
                UnevenRoundedRectangle(topLeadingRadius: 19, bottomLeadingRadius: 4, bottomTrailingRadius: 19, topTrailingRadius: 19)
                    .fill(.white)
                    .frame(width: 38, height: 38)
                    .rotationEffect(.degrees(-45))
                    .overlay {
                        Image(systemName: "sofa")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.cobalt)
                    }
                    .offset(x: 232 * scale, y: 86)
                    .accessibilityHidden(true)

                VStack {
                    Spacer()
                    HStack(alignment: .center, spacing: 10) {
                        AppBadge(size: 32, cornerRadius: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Nearby")
                                .font(.body(14, weight: .semibold, relativeTo: .subheadline))
                            Text("You’re close to the furniture store you snapped: Hollow Oak Furniture. Mon–Sat 10 AM–7 PM.")
                                .font(.bodySmall)
                                .lineSpacing(1)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(Color.ink)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
                    .background(.white.opacity(0.94), in: .rect(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Sample notification: Nearby. You’re close to the furniture store you snapped: Hollow Oak Furniture. Mon–Sat 10 AM–7 PM.")
                }
            }
        }
    }
}
