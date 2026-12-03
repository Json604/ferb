import SwiftUI
import NotchCore
import FerbKit

// Timers that flow like Apple's (owner, 2026-11-06, APP-762): set (in chat) → running (the closed notch's live
// activity) → done (the arrival's alert). Apple's Clock app and Live Activities are the model: the timer's name, a
// large countdown in monospaced digits with a numeric transition, a ring that drains linearly from full to empty over
// the timer's duration, "Ends 10:41" with a bell, and at the end the name large, "Done" in the timer's orange with the
// ring complete and one gentle pulse, and Stop and Repeat. FERB's rules win where they differ: one notification sound,
// never a looping alarm (APP-521, APP-532); no Pause (FERB's timers can't pause). Reduce Motion: no pulse, no
// draining animation, cross-fades only.

extension Palette {
    /// The timer's one accent (APP-763): the kit's orange, for timers only (Lamp.orange).
    static let timer = Lamp.orange
}

/// The ring: a faint track and the timer's orange from the top, clockwise, as long as `fraction` (1 full, 0 empty).
struct TimerRing: View {
    let fraction: Double
    var lineWidth: CGFloat = 5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(Palette.timer.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(Palette.timer, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // one tick a second, drawn as a steady linear drain (Apple's ring)
                .animation(reduceMotion ? nil : .linear(duration: 1), value: fraction)
        }
    }
}

/// A countdown in monospaced digits that changes with a numeric transition.
struct TimerDigits: View {
    let text: String
    var size: CGFloat
    var tint: Color = Palette.ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(tint)
            .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: text)
    }
}

/// The timer's own small label, tinted.
private struct TimerMeta: View {
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "timer").font(.system(size: 10, weight: .semibold))
            Text(text).font(.system(size: Ink.caption.size, weight: .medium))
        }
        .foregroundStyle(Palette.timer)
        .accessibilityElement(children: .combine)
    }
}

/// "Timer set" in chat: the name, a large live countdown inside its draining ring, "Ends 10:41" with a bell, Cancel.
/// What it says after comes from FERB's row (DMN-548, `NotchModel.timerRecords`), whoever changed it: Cancelled for one
/// cancelled anywhere (its card, chat, Settings); a timer that fired shows the one done look (TimerDoneView, APP-769),
/// though its box normally moves to the bottom with its arrival. Another day's chat draws it as a record (APP-769):
/// the name and its end, no countdown, ring, state or Cancel.
struct TimerSetCard: View {
    let card: ResultCard
    @ObservedObject var model: NotchModel
    @Environment(\.cardsLive) private var live

    var body: some View {
        if !live {
            CardSurface { recordContent }
        } else if record?.state == .fired {
            TimerDoneView(set: card, model: model)
        } else {
            CardSurface {
                if let ends = card.timerEnds, ends > Date(), record?.state ?? .running == .running {
                    TimelineView(.periodic(from: Date(), by: 1)) { context in content(now: context.date, ends: ends) }
                } else {
                    content(now: Date(), ends: card.timerEnds)
                }
            }
            .onAppear { model.needTimerState(card.timerID) }
        }
    }

    private var record: TimerRecord? { card.timerID.flatMap { model.timerRecords[$0] } }

    /// As stored: the timer's name and when it ends or ended.
    private var recordContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            TimerMeta(text: "Timer")
            Text(verbatim: card.what ?? card.title ?? "Timer")
                .font(Ink.strong.font).foregroundStyle(Tone.text)
                .fixedSize(horizontal: false, vertical: true)
            if let ends = card.timerEnds {
                Label((ends > Date() ? "Ends " : "Ended ") + CardTime.time(ends), systemImage: "bell.fill")
                    .font(Ink.caption.font).foregroundStyle(Tone.textDim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func content(now: Date, ends: Date?) -> some View {
        let cancelled = record?.state == .cancelled
        let running = !cancelled && (ends.map { $0 > now } ?? false)
        let left = ends.map { $0.timeIntervalSince(now) } ?? 0
        let fraction: Double? = cancelled ? 0
            : running ? ends.flatMap { TimerClock.remaining(started: card.startedDate, ends: $0, now: now) } : 0
        // ended, but FERB's row doesn't say fired yet (its firing in flight, or an older daemon): neither Done nor a count
        let digits = cancelled ? "–" : running ? TimerClock.countdown(left) : "0:00"
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                TimerMeta(text: cancelled ? "Timer cancelled" : "Timer")
                Text(verbatim: card.what ?? card.title ?? "Timer")
                    .font(Ink.strong.font).foregroundStyle(Tone.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let ends, !cancelled {
                    Label(running ? "Ends " + CardTime.time(ends) : "Ended " + CardTime.time(ends),
                          systemImage: "bell.fill")
                        .font(Ink.caption.font).foregroundStyle(Tone.textDim)
                }
                if running, let id = card.timerID {
                    Button("Cancel") { model.cancelTimer(id) }
                        .buttonStyle(.ferb(.quiet, compact: true))
                        .accessibilityLabel("Cancel the timer")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                if let fraction { TimerRing(fraction: fraction) }
                TimerDigits(text: digits, size: running ? 19 : 15)
            }
            .frame(width: 78, height: 78)
        }
        .accessibilityElement(children: .contain)
    }
}

/// The timer's end, as the arrival's alert (the closed notch's compact arrival grows into it, APP-622) and as its one
/// box in chat (APP-769: the same look whether the set card or the arrival draws it): the name large, "Done" in orange
/// inside the completed ring with one gentle pulse, when it was due, and Stop and Repeat. It stays until handled or the
/// owner hovers, clicks or opens the chat (APP-624). Stop and Repeat show while FERB's row says the timer fired and
/// wasn't repeated and the owner hasn't stopped it (DMN-548, `NotchModel.timerAlertOpen`): the arrival and the card
/// agree, and a relaunch reads the row again. Without a model (another day's chat) it is a record: no buttons.
struct TimerDoneView: View {
    let name: String
    let due: Date?
    let timerID: String?
    /// The timer's start is known: a duration to repeat.
    let repeatable: Bool
    var model: NotchModel?
    var framed = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A timer's arrival (its reminder card).
    init(card: ResultCard, model: NotchModel?, framed: Bool = false) {
        name = card.title ?? "Timer"
        due = card.dueDate
        timerID = card.timerID
        repeatable = card.started != nil
        self.model = model
        self.framed = framed
    }

    /// A timer's set card once it fired: the same box.
    init(set card: ResultCard, model: NotchModel?) {
        name = card.what ?? card.title ?? "Timer"
        due = card.whenDate
        timerID = card.timerID
        repeatable = card.started != nil
        self.model = model
        framed = true
    }

    var body: some View {
        if framed { CardSurface { content } } else { content }
    }

    private var content: some View {
        HStack(alignment: .center, spacing: framed ? 14 : 22) {
            VStack(alignment: .leading, spacing: framed ? 6 : 10) {
                TimerMeta(text: "Timer")
                Text(verbatim: name)
                    .ink(framed ? .heading : .display).fixedSize(horizontal: false, vertical: true)
                if let due {
                    Label("Due " + CardTime.time(due), systemImage: "bell.fill")
                        .font(framed ? Ink.caption.font : Ink.label.font).foregroundStyle(Tone.textDim)
                }
                if let model, let id = timerID {
                    TimerAlertButtons(id: id, repeatable: repeatable, framed: framed, model: model)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                TimerRing(fraction: 1, lineWidth: framed ? 5 : 7)
                VStack(spacing: 2) {
                    TimerDigits(text: "0:00", size: framed ? 17 : 26, tint: Palette.timer)
                    Text("Done").font(.system(size: framed ? Ink.micro.size : Ink.caption.size, weight: .semibold))
                        .foregroundStyle(Palette.timer)
                }
            }
            .frame(width: framed ? 78 : 118, height: framed ? 78 : 118)
            .scaleEffect(pulse ? 1.06 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: framed ? 0 : 118, alignment: .topLeading)
        .onAppear {
            guard let model else { return }                       // a record: no state, no pulse
            model.needTimerState(timerID)
            guard !reduceMotion else { return }                   // Reduce Motion: no pulse
            withAnimation(.spring(response: 0.32, dampingFraction: 0.6)) { pulse = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { pulse = false }
            }
        }
    }
}

/// A fired timer's Stop and Repeat, shown from the model's answer (`timerAlertOpen`), never per-view state.
private struct TimerAlertButtons: View {
    let id: String
    /// The card has the timer's start: a duration to repeat.
    let repeatable: Bool
    let framed: Bool
    @ObservedObject var model: NotchModel

    var body: some View {
        if model.timerAlertOpen(id) {
            // the kit's TimerCard: Repeat, then Stop as the one ivory answer
            HStack(spacing: 6) {
                if repeatable {
                    Button("Repeat") { model.repeatTimer(id) }
                        .buttonStyle(.ferb(.regular))
                        .accessibilityLabel("Repeat the timer")
                }
                Button("Stop") { model.stopTimerAlert(id) }
                    .buttonStyle(.ferb(.primary))
                    .accessibilityLabel("Stop the timer alert")
            }
            .padding(.top, framed ? 2 : 4)
        }
    }
}

/// The closed notch's live activity (APP-762): while a timer runs and FERB is closed, the timer glyph on one side of the
/// camera and the countdown on the other. Docked it is one black shape that grows out of the notch (APP-771, owner
/// 2026-11-06: "this is not a connected notch."): the notch's own silhouette (NotchSurfaceShape, as the compact reminder
/// arrival draws it) across the ears and the housing, black behind the camera too, flush with the housing's bottom edge
/// and rounded only at its outer lower corners; no seam where it meets the housing. On a notchless Mac the two ears sit
/// on either side of the pill, which they lengthen (the middle stays clear). Drawn by a click-through window of its own
/// under the handle, so press, drag, hover and the camera-edge glow reach the handle as before.
struct TimerActivityView: View {
    @ObservedObject var model: NotchModel
    /// The housing's or the pill's width in the middle.
    let gap: CGFloat
    let height: CGFloat
    /// Beside the pill: the outer ends are rounded like the pill's.
    var pill = false

    /// The compact arrival's silhouette (expansion 1), eased only where the housing is too short for its shoulder and
    /// lower corner together.
    static func expansion(height: CGFloat) -> CGFloat { max(0, min(1, (height - 12) / 17)) }
    /// How far the shape's concave top shoulder reaches out on each side, beyond the body.
    static func shoulder(height: CGFloat) -> CGFloat { 10 * expansion(height: height) }
    /// The one connected shape, in a frame as wide as the ears, the housing and both shoulders.
    static func shape(height: CGFloat) -> NotchSurfaceShape {
        NotchSurfaceShape(expansion: expansion(height: height), docked: true)
    }

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { context in
            if model.soonestTimer(now: context.date) == nil, !pill, let ears = model.closedEars {
                // re.notch.closed: FERB at work with the notch closed, the lamp and the count in the same black shape
                HStack(spacing: 0) {
                    // steady, never breathing: the ears show for the whole of a task, and an endless animation there
                    // would draw all day for nothing (APP-504: decorative motion ends within 2 s); the count moves
                    // when the work does
                    LampDot(Lamp.amber, size: 7, glow: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Color.clear.frame(width: gap)
                    Group {
                        if let words = ears.words {
                            Text(words).ink(.caption, weight: .medium, .dim).monospacedDigit().lineLimit(1)
                                .minimumScaleFactor(0.7).contentTransition(.numericText())
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, Self.shoulder(height: height))
                .background { Self.shape(height: height).fill(.black) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ears.asks ? "FERB needs you" : "FERB is working" + (ears.words.map { ", " + $0 } ?? ""))
            } else if let timer = model.soonestTimer(now: context.date) {
                let left = TimerClock.countdown(timer.ends.timeIntervalSince(context.date))
                HStack(spacing: 0) {
                    Image(systemName: "timer")
                        .font(.system(size: min(15, height * 0.5), weight: .semibold)).foregroundStyle(Palette.timer)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(pill ? AnyView(ear(leading: true)) : AnyView(Color.clear))
                    Color.clear.frame(width: gap)
                    TimerDigits(text: left, size: min(14, height * 0.48), tint: Palette.timer)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(pill ? AnyView(ear(leading: false)) : AnyView(Color.clear))
                }
                .padding(.horizontal, pill ? 0 : Self.shoulder(height: height))
                .background { if !pill { Self.shape(height: height).fill(.black) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Timer \(timer.name), \(left) left")
            }
        }
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
    }

    /// Beside the pill, one side's black: square where it meets the pill, rounded at its outer end like the pill's.
    private func ear(leading: Bool) -> some View {
        let r = height / 2
        return UnevenRoundedRectangle(topLeadingRadius: leading ? r : 0, bottomLeadingRadius: leading ? r : 0,
                                      bottomTrailingRadius: leading ? 0 : r, topTrailingRadius: leading ? 0 : r,
                                      style: .continuous)
            .fill(.black)
    }
}
