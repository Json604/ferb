import FerbAppModel
import FerbDesign
import FerbMobile
import SwiftUI

/// The review of what FERB learned (kb MEM-460, MEM-485, MEM-486), as FERB.app draws it: the list's own buttons on top
/// (Approve all, "Approve 2" while some lines are unticked, Decline all), the line above the items (`showHint`: the
/// sheet; the card's question already says it), then each part's title and line, its groups by topic, and every line
/// with its tick. A tap on a line unticks it (the exception); Approve all gives every ticked line its part's yes and
/// every unticked one its no. Every word is the Mac's. The list is read when it shows; the Mac's reply replaces it.
struct ReviewList: View {
    let model: AppModel
    let ink: CardInk
    var showHint = false
    /// In the To check sheet (the redesign's phonemore.sheet.review): Approve all and Decline all first as 40-point pills,
    /// Approve all becoming "Approving" (Decline all goes) and the list dimming under it; each line's circle 22 points.
    var sheet = false
    @Environment(\.busy) private var busySet
    @State private var approving = false

    var body: some View {
        let busy = busySet.contains("review")
        let r = model.review
        VStack(alignment: .leading, spacing: 14) {
            if sheet && !r.parts.isEmpty {
                HStack(spacing: 8) {
                    if let label = r.approveLabel {
                        PhonePill(label, look: .black, phase: busy && approving ? .working(L.s("sheet_approving")) : .idle, height: 40, fill: false,
                                  action: busy ? nil : { approving = true; model.answerMemoryReviewAll(approve: true) })
                            .accessibilityIdentifier("review:approve")
                    }
                    if let label = r.declineLabel, !(busy && approving) {
                        PhonePill(label, look: .grey, height: 40, fill: false,
                                  action: busy ? nil : { approving = false; model.answerMemoryReviewAll(approve: false) })
                            .accessibilityIdentifier("review:decline")
                    }
                }
                if showHint, let h = r.hint { Text(h).phone(.note, ink.secondary).fixedSize(horizontal: false, vertical: true) }
            } else if !r.parts.isEmpty && !ink.onFerb {
                if showHint, let h = r.hint { Text(h).phone(.note, ink.secondary).fixedSize(horizontal: false, vertical: true) }
                ReviewFlow(spacing: 6) {
                    if let label = r.approveLabel {
                        chip(label, strong: true, busy: busy) { model.answerMemoryReviewAll(approve: true) }
                            .accessibilityIdentifier("review:approve")
                    }
                    if let label = r.declineLabel {
                        chip(label, strong: false, busy: busy) { model.answerMemoryReviewAll(approve: false) }
                            .accessibilityIdentifier("review:decline")
                    }
                }
            }
            ForEach(r.parts) { p in part(p, busy) }
                .opacity(sheet && busy ? 0.45 : 1)
            // in the question card the answers are at the foot, as the question's own Yes and No (phonechat.question.more,
            // Review list; re.phone.notices, A few to keep): Approve all in white filling the row, Decline all beside it
            if !sheet && !r.parts.isEmpty && ink.onFerb {
                HStack(spacing: 8) {
                    if let label = r.approveLabel {
                        PhonePill(label, look: .white, phase: busy ? .working(L.s("question_sending")) : .idle, height: 44,
                                  action: { model.answerMemoryReviewAll(approve: true) })
                            .accessibilityIdentifier("review:approve")
                    }
                    if let label = r.declineLabel, !busy {
                        PhonePill(label, look: .onColour, height: 44, action: { model.answerMemoryReviewAll(approve: false) })
                            .fixedSize()
                            .accessibilityIdentifier("review:decline")
                    }
                }
                .padding(.top, 2)
                .animation(KitMotion.move, value: busy)
            }
        }
        .animation(KitMotion.quick, value: busy)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { model.loadMemoryReview() }
    }

    private func part(_ p: ReviewLayout.Part, _ busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: sheet ? 8 : 3) {
                Text(p.title).phone(.strong, ink.primary).fixedSize(horizontal: false, vertical: true)
                if let h = p.hint { Text(h).phone(.note, ink.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            ForEach(p.groups) { g in
                VStack(alignment: .leading, spacing: 6) {
                    if let t = g.title { Text(t).phone(.caption, ink.secondary).padding(.top, 4) }
                    ForEach(g.items) { item in self.item(item, busy) }
                }
            }
        }
    }

    /// One line: its tick, its words and the small note under them; the whole row is the tick's button.
    private func item(_ item: ReviewLayout.Item, _ busy: Bool) -> some View {
        let ticked = model.review.isTicked(item.id)
        return HStack(alignment: sheet ? .center : .top, spacing: sheet ? 12 : 10) {
            if sheet {
                // the circle fills with motion when ticked (phonemore.sheet.review)
                ZStack {
                    Circle().strokeBorder(ticked ? Color.clear : PhoneTone.chevron, lineWidth: 1.5)
                    if ticked { Circle().fill(.black).transition(.scale.combined(with: .opacity)); Tick(size: 11, color: .white) }
                }
                .frame(width: 22, height: 22)
                .animation(KitMotion.quick, value: ticked)
            } else if ink.onFerb {
                // in the question: an amber ring and tick when ticked, a white ring when not (QReview)
                ZStack {
                    Circle().strokeBorder(ticked ? CardTint.asking.phoneAccent : .white.opacity(0.45), lineWidth: 1.5)
                    if ticked { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(CardTint.asking.phoneAccent) }
                }
                .frame(width: 22, height: 22)
            } else {
                ZStack {
                    Circle().fill(ticked ? ink.primary : Color.clear)
                    Circle().strokeBorder(ticked ? ink.primary : ink.secondary, lineWidth: 1.5)
                    if ticked { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(ink.card) }
                }
                .frame(width: 20, height: 20).padding(.top, 1)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.text).phone(sheet ? .body : .note, sheet ? ink.primary : ticked ? ink.primary : ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let n = item.note { Text(n).phone(.caption, ink.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, sheet ? 11 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ink.onFerb ? Color.white.opacity(ticked ? 0.1 : 0.04) : ticked ? ink.fill : Color.clear,
                    in: RoundedRectangle(cornerRadius: ink.onFerb ? PhoneRadius.chip : 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ticked || ink.onFerb ? Color.clear : ink.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .pressable(busy ? nil : { model.review.toggle(item.id) })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(ticked ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(Text(ticked ? "Ticked" : "Not ticked"))
        .accessibilityIdentifier("review-item:\(item.id)")
    }

    /// A small button: the Mac's words in a capsule, the main one in the card's inverse, the other on a light fill
    /// (Android's SmallButton).
    private func chip(_ label: String, strong: Bool, busy: Bool, _ act: @escaping () -> Void) -> some View {
        Text(label).phone(.label, (strong ? ink.card : ink.primary).opacity(busy ? 0.5 : 1))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(strong ? ink.primary : ink.onFerb ? Color.white.opacity(0.14) : ink.line, in: Capsule())
            .pressable(busy ? nil : act)
    }
}

/// The review of what FERB learned in a sheet (MEM-485: the day's note's Review; the Mac's Memory page → To check; the
/// redesign's phonemore.sheet.review): rows in their shape while it is read, "Nothing to check right now." with Done
/// once all is answered, else the list, scrolling under a soft fade when long.
struct ReviewSheet: View {
    let model: AppModel
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        if model.review.review == nil {
            PaperSheet(L.s("review_sheet_title"), insets: insets, onDismiss: close) {
                PaperLoader(L.s("review_sheet_reading"))
                PaperSkeletonRows(widths: [220, 180, 240, 160], circle: 22, spacing: 14)
            }
            .onAppear { model.loadMemoryReview() }
        } else if model.review.parts.isEmpty {
            PaperSheet(L.s("review_sheet_title"), insets: insets, onDismiss: close) {
                SheetWords(L.s("review_sheet_empty"))
                Pill(title: L.s("sheet_done"), kind: .grey, height: 48, onClick: close)
            }
        } else {
            LongSheet(L.s("review_sheet_title"), insets: insets, onDismiss: close) {
                ReviewList(model: model, ink: CardInk(false), showHint: true, sheet: true)
            }
        }
    }
}

/// Buttons left to right, wrapping to the next line.
struct ReviewFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            rows[rows.count - 1].width += (rows[rows.count - 1].items.isEmpty ? 0 : spacing) + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            rows[rows.count - 1].items.append(i)
        }
        return rows.filter { !$0.items.isEmpty }
    }
}
