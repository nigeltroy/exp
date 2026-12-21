import SwiftUI
import SwiftData

/// B6 "6 of 6": body depends on photo access. "Go to my map" marks onboarding done.
struct DoneStep: View {
    let onBack: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(PermissionCenter.self) private var permissions

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OnboardingHeader(step: 6, onBack: onBack)

            Text("You’re set.")
                .font(.titleOnboarding)
                .displayTracking(36)
                .foregroundStyle(.white)
                .padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
                .onboardingEntrance(0)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(lede)
                        .font(.bodyLarge)
                        .lineSpacing(6)
                        .foregroundStyle(Color.headerLabel)
                        .fixedSize(horizontal: false, vertical: true)

                    switch permissions.photos {
                    case .full: FullScanCard()
                    case .limited: LimitedScanCard()
                    case .none, .notDetermined: ShareHintCard()
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onboardingEntrance(1)

            Button("Go to my map") { model.completeOnboarding() }
                .buttonStyle(.primaryInverted)
                .padding(.bottom, 8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .onboardingBackground()
    }

    private var lede: String {
        switch permissions.photos {
        case .full: "Your experiences will pop up on the map as exp. works through your photos. You can keep using your phone."
        case .limited: "exp. is reading the photos you chose. New ones only come in when you add them."
        case .none, .notDetermined: "Your map starts empty. Share a photo or post into exp. and it shows up here."
        }
    }
}

private struct WhiteCard<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .foregroundStyle(Color.ink)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: .rect(cornerRadius: 26, style: .continuous))
    }
}

/// "Scanning the past year", a bar from this month back to a year ago, and the experiences found so far.
private struct FullScanCard: View {
    @Environment(PhotoScanner.self) private var scanner
    @Query(sort: \Experience.createdAt, order: .reverse) private var experiences: [Experience]

    var body: some View {
        WhiteCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Scanning the past year").font(.cardTitle)
                Spacer()
                Text("Newest first").font(.caption).foregroundStyle(Color.slate)
            }
            ProgressBar(value: scanner.progress)
            HStack {
                Text(Date.now, format: .dateTime.month(.abbreviated).year())
                Spacer()
                Text(Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now, format: .dateTime.month(.abbreviated).year())
            }
            .font(.caption)
            .foregroundStyle(Color.slate)

            if !experiences.isEmpty {
                Text("Experiences so far")
                    .font(.body(13, weight: .semibold, relativeTo: .footnote))
                    .foregroundStyle(Color.cobalt)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(experiences.prefix(4)) { experience in
                        HStack(spacing: 10) {
                            CategoryDot(category: experience.category)
                            Text("\(experience.category.label) \(Text("· \(experience.source.fromLabel)").foregroundStyle(Color.muted))")
                                .font(.body(15, relativeTo: .subheadline))
                                .lineLimit(1)
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.smooth, value: experiences.count)
            }
        }
    }
}

/// "Reading the 12 photos you picked" with the real count.
private struct LimitedScanCard: View {
    @Environment(PhotoScanner.self) private var scanner
    @State private var count = PhotoScanner.availableCount()

    var body: some View {
        WhiteCard(spacing: 10) {
            Text(count == 1 ? "Reading the photo you picked" : "Reading the \(count) photos you picked")
                .font(.cardTitle)
            ProgressBar(value: scanner.progress)
            Text("exp. only sees these. Add more any time from Settings, or share a photo into exp.")
                .font(.bodySmall)
                .lineSpacing(3)
                .foregroundStyle(Color.slate)
        }
    }
}

/// Illustration of the share sheet with exp. highlighted.
private struct ShareHintCard: View {
    var body: some View {
        WhiteCard {
            Text("Add things with Share").font(.cardTitle)
            HStack(spacing: 10) {
                ShareTarget(label: "Messages") {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: 0x34C759))
                }
                ShareTarget(label: "exp.", highlighted: true) {
                    AppBadge(size: 48, cornerRadius: 12)
                        .overlay {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .stroke(Color.white, lineWidth: 3)
                                .padding(-1.5)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .stroke(Color.cobalt, lineWidth: 2)
                                .padding(-4)
                        }
                }
                ShareTarget(label: "Notes") {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.unselectedDot)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color.tint, in: .rect(cornerRadius: 18, style: .continuous))
            .accessibilityHidden(true)
            Text("In Photos, Instagram or Safari, tap Share and pick exp. Your map fills up as you go.")
                .font(.bodySmall)
                .lineSpacing(3)
                .foregroundStyle(Color.slate)
        }
    }
}

private struct ShareTarget<Icon: View>: View {
    let label: String
    var highlighted = false
    @ViewBuilder var icon: Icon

    var body: some View {
        VStack(spacing: 4) {
            icon.frame(width: 48, height: 48)
            Text(label)
                .font(.custom(highlighted ? FontName.semibold : FontName.regular, fixedSize: 11))
                .foregroundStyle(highlighted ? Color.cobalt : .slate)
        }
        .frame(width: 56)
    }
}
