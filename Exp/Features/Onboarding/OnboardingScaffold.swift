import SwiftUI

/// Header used on steps 1 to 6: a 44 pt round back button and a centred "N of 6" label. No Skip: every step is seen.
struct OnboardingHeader: View {
    let step: Int
    let onBack: () -> Void
    @Environment(\.onboardingMotion) private var motion

    var body: some View {
        if motion.isShared {
            // The flow draws the header once so it stays still between steps; keep its space here.
            Color.clear.frame(height: 44).accessibilityHidden(true)
        } else {
            standalone
        }
    }

    private var standalone: some View {
        ZStack {
            Text("\(step) of 6")
                .font(.body(14, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(Color.headerLabel)
                .accessibilityLabel("Step \(step) of 6")

            HStack {
                OnboardingBackButton(action: onBack)

                Spacer()
            }
        }
    }
}

/// Cobalt screen with a header, an optional block under the title, and a white bottom sheet whose
/// content scrolls above pinned buttons.
struct OnboardingStepScaffold<HeaderExtra: View, Content: View, Footer: View>: View {
    let step: Int
    let title: String
    let onBack: () -> Void
    var headerBottomPadding: CGFloat = 22
    var sheetSpacing: CGFloat = 10
    @ViewBuilder var headerExtra: HeaderExtra
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                OnboardingHeader(step: step, onBack: onBack)
                Text(title)
                    .font(.titleOnboarding)
                    .displayTracking(36)
                    .lineSpacing(-4)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 18)
                    .accessibilityAddTraits(.isHeader)
                    .onboardingEntrance(0)
                headerExtra
                    .onboardingEntrance(0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, headerBottomPadding)

            OnboardingSheet(spacing: sheetSpacing) { content } footer: { footer }
        }
        .onboardingBackground()
    }
}

extension OnboardingStepScaffold where HeaderExtra == EmptyView {
    init(
        step: Int,
        title: String,
        onBack: @escaping () -> Void,
        sheetSpacing: CGFloat = 10,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(step: step, title: title, onBack: onBack, sheetSpacing: sheetSpacing,
                  headerExtra: { EmptyView() }, content: content, footer: footer)
    }
}

/// White sheet with 32 pt top corners, 22 pt top and 18 pt side padding.
struct OnboardingSheet<Content: View, Footer: View>: View {
    var spacing: CGFloat = 10
    @Environment(\.onboardingMotion) private var motion
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) { content }
                    .onboardingEntrance(1)
                    .padding(.horizontal, Metrics.sheetHorizontalPadding)
                    .padding(.top, Metrics.sheetTopPadding)
                    .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)

            VStack(spacing: 4) { footer }
                .padding(.horizontal, Metrics.sheetHorizontalPadding)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if motion.isShared {
                // The flow draws one white sheet for every step and glides it to this height.
                GeometryReader { proxy in
                    Color.clear.preference(key: OnboardingSheetTopKey.self,
                                           value: [motion.step: proxy.frame(in: .named(OnboardingFlow.space)).minY])
                }
            } else {
                UnevenRoundedRectangle(topLeadingRadius: Radius.sheet, topTrailingRadius: Radius.sheet, style: .continuous)
                    .fill(.white)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }
}

/// The light card used in the sheet: tint background, 22 pt corners, 14 pt padding.
struct SheetCard<Content: View>: View {
    var alignment: VerticalAlignment = .center
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: alignment, spacing: 14) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tint, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }
}
