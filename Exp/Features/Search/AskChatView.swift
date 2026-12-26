import SwiftUI

/// Questions and answers, oldest first. A new question goes to the top of the screen, under the title.
struct AskChatView: View {
    let chat: AskChat
    /// Everything saved, to look up the rows: one that's been deleted leaves its card.
    let experiences: [Experience]
    let ask: (String) -> Void

    /// Height between the title and the field: the newest turn is at least this tall, so it can reach the top.
    @State private var visibleHeight: CGFloat = 0
    /// The newest question is held at the top while the keyboard comes and goes, until the person scrolls.
    @State private var holdsNewest = false

    /// What the scroll position depends on.
    private struct Position: Equatable {
        var newest: AskChat.Turn.ID?
        var height: CGFloat
    }

    var body: some View {
        let byID = Dictionary(experiences.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 28) {
                    ForEach(chat.turns) { turn in
                        let isNewest = turn.id == chat.turns.last?.id
                        AskTurnView(turn: turn, rows: (turn.reply?.rows ?? []).compactMap { byID[$0] },
                                    showsFootnote: isNewest, isNewest: isNewest, ask: ask,
                                    showAll: { withAnimation(.snappy) { chat.showAllRows(in: turn.id) } },
                                    perform: chat.perform)
                            .frame(minHeight: isNewest ? visibleHeight : nil, alignment: .top)
                            .id(turn.id)
                    }
                }
                .padding(.horizontal, 20)
            }
            // With the 10 pt iOS leaves under the field: 20 pt.
            .contentMargins(.top, 10, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            // Earlier answers would otherwise show through the title and the field.
            .scrollEdgeEffectStyle(.hard, for: .top)
            // The space between the field and the tab bar or keyboard, less the 10 pt margin above a question.
            .onGeometryChange(for: CGFloat.self) { max(0, $0.size.height - 10) } action: { visibleHeight = $0 }
            .onChange(of: Position(newest: chat.turns.last?.id, height: visibleHeight)) { old, new in
                guard let newest = new.newest, chat.turns.count > 1 else { return }
                if new.newest != old.newest {
                    holdsNewest = true
                    withAnimation(.snappy) { proxy.scrollTo(newest, anchor: .top) }
                } else if holdsNewest && new.height < old.height {
                    // The keyboard came up. Not when it leaves: the question stays in place by itself, and a scroll here
                    // would cancel the one to a new question, which arrives a moment later.
                    proxy.scrollTo(newest, anchor: .top)
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { holdsNewest = false }
            }
        }
        .background(.white)
    }
}

/// One question and its answer.
private struct AskTurnView: View {
    /// Rows shown before "Show all".
    private static let shortList = 5

    let turn: AskChat.Turn
    let rows: [Experience]
    let showsFootnote: Bool
    /// Only the newest answer's button works: it asks that question again.
    let isNewest: Bool
    let ask: (String) -> Void
    let showAll: () -> Void
    let perform: (AskReply.Action) -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            AskQuestionBubble(text: turn.question)
            if let reply = turn.reply {
                answer(reply)
                    .transition(.opacity)
            } else {
                AskThinkingLine()
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func answer(_ reply: AskReply) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(reply.text)
                .font(.bodyMedium)
                .lineSpacing(16 * 0.24)
                .foregroundStyle(Color.ink)
                .accessibilityIdentifier("ask.answer")
            if let note = reply.note {
                Text(note)
                    .font(.bodySmall)
                    .lineSpacing(14 * 0.24)
                    .foregroundStyle(Color.slate)
            }
        }
        .fixedSize(horizontal: false, vertical: true)

        if !rows.isEmpty { card }

        if let action = reply.action, isNewest {
            Button(action.title) {
                if action == .openSettings, let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                perform(action)
            }
            .buttonStyle(AskActionButtonStyle())
            .accessibilityIdentifier("ask.action")
        }

        if !reply.suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(reply.suggestions, id: \.self) { question in
                    AskSuggestionButton(question: question) { ask(question) }
                }
            }
        }

        if showsFootnote && reply.isAboutSaved {
            Text("Answered on your iPhone by AI. It can make mistakes.")
                .font(.captionSmall)
                .foregroundStyle(Color.muted)
                // 20 below the answer.
                .padding(.top, 4)
        }
    }

    private var card: some View {
        let shown = turn.showsAllRows ? rows : Array(rows.prefix(Self.shortList))
        return VStack(spacing: 0) {
            ForEach(shown) { experience in
                if experience.id != shown.first?.id { divider }
                NavigationLink(value: experience) {
                    HStack(spacing: 12) {
                        ExperienceRow(experience: experience, here: turn.here)
                        AskChevron()
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask.row")
            }
            if rows.count > shown.count {
                divider
                Button(action: showAll) {
                    Text("Show all \(rows.count)")
                        .font(.body(16, weight: .semibold, relativeTo: .callout))
                        .foregroundStyle(Color.cobalt)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask.showAll")
            }
        }
        .background(.white)
        .clipShape(.rect(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Color.border, lineWidth: 1)
        }
    }

    private var divider: some View { Rectangle().fill(Color.separatorLine).frame(height: 1) }
}
