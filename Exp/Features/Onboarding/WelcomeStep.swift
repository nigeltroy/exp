import SwiftUI

/// B0: wordmark, headline, street-line background with three pin chips, white "Get started".
struct WelcomeStep: View {
    let onStart: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            WelcomeBackground()
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text("exp.")
                    .font(.wordmark)
                    .tracking(-0.22)
                    .accessibilityLabel("exp.")
                Text("Everything you meant to try, on one map.")
                    .font(.titleWelcome)
                    .displayTracking(46)
                    .lineSpacing(-6)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 22)
                    .accessibilityAddTraits(.isHeader)
                Text("Photos and screenshots become experiences. exp. nudges you when you're close, or when the day comes.")
                    .font(.bodyLarge)
                    .lineSpacing(6)
                    .foregroundStyle(Color.headerLabel)
                    .frame(maxWidth: 320, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)

                Spacer(minLength: 24)

                Button("Get started", action: onStart)
                    .buttonStyle(.primaryInverted)
                    .padding(.horizontal, -4)
                    .padding(.bottom, 8)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 28)
            .padding(.top, 38)
        }
    }
}

/// Faint streets (exact SVG) with the three pin chips placed as in the 390 x 844 mock, scaled to the screen.
private struct WelcomeBackground: View {
    var body: some View {
        GeometryReader { proxy in
            let sx = proxy.size.width / 390
            let sy = proxy.size.height / 844
            ZStack(alignment: .topLeading) {
                Color.cobalt
                Image("WelcomeStreets")
                    .resizable()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                PinChip(title: "Furniture store", systemImage: "sofa", color: .cobalt)
                    .offset(x: 118 * sx, y: 470 * sy)
                PinChip(title: "T-shirt brand", systemImage: "tshirt", color: .accentOrange)
                    .offset(x: 34 * sx, y: 575 * sy)
                PinChip(title: "Market · Sat", systemImage: "calendar", color: .navy)
                    .offset(x: 212 * sx, y: 640 * sy)
            }
        }
    }
}

/// White capsule, 26 pt round icon and 14 pt semibold cobalt text, shadow 0 8 20 rgba(0,10,80,0.3).
struct PinChip: View {
    let title: String
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 26, height: 26)
                .overlay {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
            Text(title)
                .font(.custom(FontName.semibold, fixedSize: 14))
                .foregroundStyle(Color.cobalt)
                .lineLimit(1)
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .background(.white, in: .capsule)
        .shadow(color: Color(hex: 0x000A50, opacity: 0.3), radius: 10, x: 0, y: 8)
        .fixedSize()
    }
}
