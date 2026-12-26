import AppIntents
import SwiftUI

/// The list under Siri's answer. The card, its background and Done are Siri's, so this uses the system's font and colours.
struct SiriListView: View {
    /// Nil or without rows, there's no list and Siri's sentence is enough.
    let answer: SiriAnswer?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Siri cuts a snippet off at 400 pt.
    private var mostRows: Int { typeSize >= .accessibility5 ? 1 : typeSize >= .accessibility2 ? 2 : SiriAnswer.mostRows }

    var body: some View {
        if let answer, !answer.rows.isEmpty {
            let shown = answer.rows.prefix(mostRows)
            VStack(alignment: .leading, spacing: 0) {
                if let heading = answer.heading {
                    Text(heading)
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                }
                ForEach(shown) { row in
                    Button(intent: OpenFromSiriIntent(.experience(row.id))) { SiriRow(row: row) }
                        .buttonStyle(.plain)
                }
                if answer.total > shown.count, let link = answer.showAll {
                    Button(intent: OpenFromSiriIntent(link)) {
                        Text("Show all \(answer.total) in exp.")
                            .font(.system(.body, weight: .semibold))
                            .foregroundStyle(colorScheme == .dark ? Color(red: 157 / 255, green: 171 / 255, blue: 1) : .cobalt)
                            .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
}

private struct SiriRow: View {
    let row: SiriAnswer.Row

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // The largest text needs the whole width for the name.
        let isTextOnly = typeSize >= .accessibility3
        HStack(spacing: 12) {
            if !isTextOnly { CategoryDot(category: row.category, size: 40) }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(row.detail)
                    .font(.system(.subheadline))
                    .foregroundStyle(.secondary)
                    // Two for "Concert & stage · Fri, Jan 8 · 4.6 km".
                    .lineLimit(isTextOnly ? 1 : 2)
            }
            Spacer(minLength: 0)
            if !isTextOnly {
                Image(systemName: "chevron.right")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 60)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("Siri’s list") {
    let rows = [("Saltwick Kitchen", "350 m"), ("Juniper Table", "900 m"), ("Marrow Kitchen", "3.4 km")].map {
        SiriAnswer.Row(id: UUID(), name: $0.0, category: .restaurant, detail: "Restaurant · \($0.1)")
    }
    SiriListView(answer: SiriAnswer(spoken: "", heading: "Your restaurants", rows: rows, total: 8, showAll: .question("Show me all my restaurants", words: "Restaurant")))
}
#endif
