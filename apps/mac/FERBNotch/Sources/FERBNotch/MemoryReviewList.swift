import SwiftUI
import NotchCore
import FerbKit

/// FERB's review of what it learned about the owner (kb MEM-460..457, MEM-485, MEM-486), drawn the same in the chat's
/// card and on the Memory page's To check: the list's own buttons on top (Approve all, "Approve 2" while some lines are
/// unticked, Decline all), the line above the items, then each part's question and the line under it, its groups by
/// topic, and every line with its tick. A tap on a line unticks it (the exception); Approve all gives every ticked line
/// its part's yes and every unticked one its no. Every line shows: Approve all answers only what he can see. The reply
/// is the new list (answered lines leave it).
struct MemoryReviewList: View {
    @ObservedObject var model: MemoryReviewModel
    /// The chat's card is narrower and smaller than the Memory page; its question already says how to untick.
    var compact = true

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            if !model.review.parts.isEmpty {
                if !compact && !model.review.hint.isEmpty {
                    Text(model.review.hint).ink(.note, .dim)
                }
                AllButtons(model: model)
            }
            ForEach(model.review.parts) { part in
                PartView(model: model, part: part, compact: compact)
            }
            if let problem = model.problem {
                Text(problem).ink(.caption, color: Lamp.redSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await model.load() }
    }

    /// Approve all (the card's main button) and Decline all, for the whole list.
    private struct AllButtons: View {
        @ObservedObject var model: MemoryReviewModel

        var body: some View {
            // the answer counts what it will do (re.ask.review) and becomes its own progress when pressed
            HStack(spacing: Space.s) {
                if let approve = model.approveLabel {
                    ActionButton(approve, phase: model.sendingAll ? .working(approve) : .idle, rank: .primary) {
                        Task { await model.answerAll(approve: true) }
                    }
                    .accessibilityIdentifier("review-approve")
                }
                if model.review.all.count > 1 {
                    Button(model.review.all[1].label) { Task { await model.answerAll(approve: false) } }
                        .buttonStyle(.ferb(.regular))
                        .accessibilityIdentifier("review-decline")
                        .disabled(model.sendingAll)
                }
            }
        }
    }

    private struct PartView: View {
        @ObservedObject var model: MemoryReviewModel
        let part: MemoryReview.Part
        let compact: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: compact ? 7 : 9) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(part.title).ink(compact ? .strong : .heading)
                    if !part.hint.isEmpty {
                        Text(part.hint).ink(compact ? .caption : .note, .dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(Array(part.groups.enumerated()), id: \.offset) { _, group in
                    VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                        if !group.title.isEmpty {
                            Text(group.title).ink(.caption, weight: .medium, .faint)
                        }
                        ForEach(group.items) { item in
                            ItemRow(model: model, item: item, compact: compact)
                        }
                    }
                }
            }
        }
    }

    /// One line: its tick, its words and the small note under them. The whole row is the tick's button.
    /// One thing to keep or not (re.ask.review): the circle becomes a tick in place, the row brightens under the pointer.
    private struct ItemRow: View {
        @ObservedObject var model: MemoryReviewModel
        let item: MemoryReview.Item
        let compact: Bool
        @State private var hovered = false

        var body: some View {
            let ticked = model.isTicked(item.id)
            Button { model.toggle(item.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                        .font(Ink.body.font)
                        .foregroundStyle(ticked ? Tone.text : Tone.textFaint)
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.text).ink(compact ? .note : .body, ticked ? .primary : .faint)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        if !item.note.isEmpty {
                            Text(item.note).ink(.caption, .faint)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.s)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hovered ? Tone.fill3 : (ticked ? Tone.fill1 : .clear), in: Radius.shape(Radius.control))
                .contentShape(Radius.shape(Radius.control))
                .animation(Motion.hover, value: hovered)
            }
            .buttonStyle(.plain)
            .ferbHover(pointing: true, label: "button") { hovered = $0 }
            .disabled(model.sendingAll)
            .accessibilityLabel(Text(item.text))
            .accessibilityValue(Text(ticked ? "Ticked" : "Not ticked"))
            .accessibilityAddTraits(ticked ? .isSelected : [])
        }
    }
}

/// The Memory page's copy of the review (MEM-460), shown while anything is left to answer; an answer there reloads the
/// page (an approved item joins Always on).
struct MemoryReviewSection: View {
    @ObservedObject var model: MemoryReviewModel
    var changed: () async -> Void = {}

    var body: some View {
        Group {
            if model.review.count > 0 {
                WindowSectionLabel(title: "To check", count: model.review.count)
                WindowCard { MemoryReviewList(model: model, compact: false) }
            }
        }
        .task { await model.load() }
        .onChange(of: model.review) { _, _ in Task { await changed() } }
    }
}
