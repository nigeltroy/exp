import ExpCore
import SwiftUI

/// Today's Morning Brief & Weekly Roundup newsletter view powered by RecommendationEngine and ReminderPlanner.
struct RoundupSheetView: View {
    let experiences: [Experience]
    let userLocation: GeoCoordinate?
    let plannedEvents: [CalendarSlot]
    let referenceDate: Date
    let onSelectExperience: (Experience) -> Void

    @Environment(\.dismiss) private var dismiss

    private let recommendationEngine = RecommendationEngine()
    private let reminderPlanner = ReminderPlanner()

    private var recommendations: [ExperienceRecommendation] {
        recommendationEngine.recommend(
            from: experiences,
            context: RecommendationContext(
                referenceDate: referenceDate,
                userLocation: userLocation,
                plannedEvents: plannedEvents
            )
        )
    }

    private var digest: WeeklyRoundupDigest {
        reminderPlanner.buildWeeklyRoundup(
            from: experiences,
            userLocation: userLocation,
            referenceDate: referenceDate
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    weeklyBannerCard
                    if !recommendations.isEmpty {
                        recommendationsSection
                    }
                    if !digest.onlineQueue.isEmpty {
                        onlineQueueSection
                    }
                }
                .padding(20)
            }
            .navigationTitle("Today & Weekly Roundup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: digest.plainTextSummary) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var weeklyBannerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Weekly Roundup", systemImage: "sparkles")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ExpTheme.badgeUpcoming)
                Spacer()
                Text(referenceDate.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(digest.headline)
                .font(.headline)

            HStack(spacing: 12) {
                statPill(value: digest.upcomingDated.count, label: "Upcoming", tint: ExpTheme.badgeUpcoming)
                statPill(value: digest.nearbyUnlocked.count, label: "Nearby", tint: ExpTheme.brandAccent)
                statPill(value: digest.onlineQueue.count, label: "Online", tint: ExpTheme.color(for: .online))
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func statPill(value: Int, label: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var recommendationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Unlocked for You")
                .font(.headline)

            ForEach(recommendations) { rec in
                Button {
                    dismiss()
                    onSelectExperience(rec.experience)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: rec.experience.category.sfSymbol)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(ExpTheme.color(for: rec.experience.category).gradient, in: RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(rec.experience.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(rec.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var onlineQueueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Online Finds for Free Time")
                .font(.headline)

            ForEach(digest.onlineQueue) { item in
                Button {
                    dismiss()
                    onSelectExperience(item)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            if let highlighted = item.highlightedItems.first {
                                Text("\(highlighted.name) \(highlighted.priceText ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "globe")
                            .foregroundStyle(ExpTheme.color(for: .online))
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
