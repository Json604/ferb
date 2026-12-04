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
    /// On the composer (re.ask.review): the keys that answer it are written in its buttons (↩ keeps, esc keeps none).
    var keys = false

    var body: some View {
        if compact { docked } else { page }
    }

    /// The list on the composer (re.ask.review): one flat row per thing, ticked to start with, then the answer that
    /// counts what it will do ("Keep 5", "Keep 3" as he unticks, only "Keep none" with nothing ticked); while it loads,
    /// the rows' shapes; pressed, "Keeping 3"; if it didn't reach FERB, the band says so with Try again.
    private var docked: some View {
        let ticked = model.review.ids.filter(model.isTicked).count
        return VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                if !model.loaded && model.review.parts.isEmpty {
                    ForEach(0..<4, id: \.self) { index in
                        HStack(spacing: Space.s) {
                            Skeleton(width: 13, height: 13, radius: 7)
                            Skeleton(width: [190, 150, 220, 170][index], height: 10)
                        }
                        .padding(.horizontal, Space.s).padding(.vertical, 8)
                    }
                } else {
                    ForEach(model.review.parts) { part in
                        ForEach(Array(part.groups.enumerated()), id: \.offset) { _, group in
                            ForEach(group.items) { item in ItemRow(model: model, item: item, compact: true) }
                        }
                    }
                }
            }
            if let failed = model.failedAll {
                Problem(Self.didNotReach, action: "Try again") { Task { await model.answerAll(approve: failed) } }
                    .transition(.arrive)
            } else if let problem = model.problem {
                Problem(problem)
            }
            HStack(spacing: Space.s) {
                if ticked > 0 || !model.loaded {
                    DockAnswerButton(title: Self.keep(ticked), rank: .primary,
                                     key: keys && model.loaded && !model.sendingAll ? "↩" : nil,
                                     sending: model.sendingAll && model.sendingApprove,
                                     progress: Self.keeping(ticked)) {
                        Task { await model.answerAll(approve: true) }
                    }
                    .disabled(!model.loaded || model.sendingAll)
                    .opacity(model.loaded || ticked > 0 ? 1 : 0)
                    .accessibilityIdentifier("review-approve")
                }
                DockAnswerButton(title: Self.keepNone, key: keys && model.loaded && !model.sendingAll ? "esc" : nil,
                                 sending: model.sendingAll && !model.sendingApprove) {
                    Task { await model.answerAll(approve: false) }
                }
                .disabled(!model.loaded || model.sendingAll)
                .accessibilityIdentifier("review-decline")
                Spacer(minLength: 0)
            }
            .padding(.top, Space.xxs)
        }
        .animation(Motion.quick, value: ticked)
        .animation(Motion.move, value: model.failedAll)
        .task { await model.load() }
    }

    /// re.ask.review's words (APP-1192; MEM-485's "Approve all" no longer holds for the chat's list).
    static func keep(_ n: Int) -> String { "Keep \(n)" }
    static func keeping(_ n: Int) -> String { "Keeping \(n)" }
    static let keepNone = "Keep none"
    static let didNotReach = "Your choice didn’t reach FERB, so nothing was kept yet."

    private var page: some View {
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
