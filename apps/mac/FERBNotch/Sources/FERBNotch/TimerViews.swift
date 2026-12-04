import SwiftUI
import NotchCore
import FerbKit

// Timers that flow like Apple's (owner, 2026-11-06, APP-762), as the redesign lab draws them (cards.timer,
// cards.timer.closed, APP-1192): set (in chat) → running (the closed notch's live activity) → done (the arrival). One
// box per timer in the chat whose face changes in place: a ring that drains around steady digits, "Ends at 10:41 AM"
// (no bell: the lab's), Cancel; at the end Done in the full orange ring, Stop first and Repeat beside it. FERB's rules
// win where they differ: one notification sound, never a looping alarm (APP-521, APP-532); no Pause (FERB's timers
// can't pause). Reduce Motion: cross-fades only.

extension Palette {
    /// The timer's one accent (APP-763): the kit's orange, for timers only (Lamp.orange).
    static let timer = Lamp.orange
}

/// A countdown in monospaced digits that changes with a numeric transition.
struct TimerDigits: View {
    let text: String
    var size: CGFloat
    var tint: Color = Palette.ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: size, weight: .semibold)).monospacedDigit()
            .foregroundStyle(tint)
            .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
            .animation(reduceMotion ? nil : Motion.quick, value: text)
    }
}

/// A timer's one box in the chat, as the lab's TimerBox draws it (cards.timer, APP-762, APP-769): the ring at the left
/// (draining around steady digits while it runs, full with Done in orange when it ended, empty grey with × when
/// cancelled, empty grey with the timer glyph in another day's chat), then "Timer", its name and when it ends or ended,
/// and at the trailing end Cancel while it runs, Stop and Repeat when it ended. The same box changes face in place.
struct TimerBox: View {
    enum Face: Equatable {
        case running(left: String, fraction: Double, ends: Date)
        /// Ended: Stop and Repeat while its alert is open (`TimerAlertButtons`).
        case done(due: Date?)
        case cancelled(at: Date?)
        /// Another day's chat: what it was, with no live parts.
        case record(ended: Date?)
    }

    let name: String
    let face: Face
    var timerID: String?
    var repeatable = false
    var model: NotchModel?

    var body: some View {
        CardSurface {
            HStack(spacing: Space.m) {
                ring
                VStack(alignment: .leading, spacing: Space.xxs) {
                    KindLine("timer", "Timer", color: isLive ? Palette.timer : Tone.textFaint)
                    Text(verbatim: name).ink(.strong).fixedSize(horizontal: false, vertical: true)
                    if let line { Text(line).ink(.caption, .faint) }
                    if let id = timerID, let model, model.timerCancelFailed.contains(id), case .running = face {
                        Text("FERB couldn’t cancel this timer. Try again.").ink(.caption, color: Lamp.redSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Space.s)
                actions
            }
        }
        .animation(Motion.move, value: face)
        .accessibilityElement(children: .contain)
    }

    private var isLive: Bool {
        switch face {
        case .running, .done: return true
        case .cancelled, .record: return false
        }
    }

    private var line: String? {
        switch face {
        case .running(_, _, let ends): return "Ends at " + CardTime.time(ends)
        case .done(let due): return due.map { "Ended at " + CardTime.time($0) }
        case .cancelled(let at): return at.map { "Cancelled at " + CardTime.time($0) }
        case .record(let ended): return ended.map { "Ended at " + CardTime.time($0) }
        }
    }

    private var ring: some View {
        ZStack {
            switch face {
            case .running(let left, let fraction, _):
                ProgressRing(fraction, tint: Palette.timer, line: 4)
                TimerDigits(text: left, size: Ink.heading.size, tint: Tone.text)
            case .done:
                ProgressRing(1, tint: Palette.timer, line: 4)
                Text("Done").font(.system(size: Ink.label.size, weight: .semibold)).foregroundStyle(Palette.timer)
                    .transition(.swap)
            case .cancelled:
                ProgressRing(0, tint: Tone.textFaint, line: 4)
                Image(systemName: "xmark").font(.system(size: Ink.label.size, weight: .semibold))
                    .foregroundStyle(Tone.textFaint)
            case .record:
                ProgressRing(0, tint: Tone.textFaint, line: 4)
                Image(systemName: "timer").font(.system(size: Ink.body.size, weight: .semibold))
                    .foregroundStyle(Tone.textFaint)
            }
        }
        .frame(width: 64, height: 64)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var actions: some View {
        switch face {
        case .running:
            if let id = timerID, let model {
                Button("Cancel") { model.cancelTimer(id) }
                    .buttonStyle(.ferb(.quiet, compact: true))
                    .accessibilityLabel("Cancel the timer")
            }
        case .done:
            if let id = timerID, let model {
                TimerAlertButtons(id: id, repeatable: repeatable, model: model)
                    .transition(.arrive)
            }
        case .cancelled, .record:
            EmptyView()
        }
    }
}

/// "Timer set" in chat (APP-762): one TimerBox whose face follows FERB's row (DMN-548, `NotchModel.timerRecords`),
/// whoever changed it: Cancelled for one cancelled anywhere (its card, chat, Settings); ended once it fired, with Stop
/// and Repeat while its alert is open (APP-769: its box moves to the bottom with its arrival). Another day's chat draws
/// it as a record (APP-769): its name and its end, no countdown or Cancel.
struct TimerSetCard: View {
    let card: ResultCard
    @ObservedObject var model: NotchModel
    @Environment(\.cardsLive) private var live

    var body: some View {
        if !live {
            TimerBox(name: name, face: .record(ended: card.timerEnds))
        } else {
            Group {
                if let ends = card.timerEnds, ends > Date(), record?.state ?? .running == .running {
                    TimelineView(.periodic(from: Date(), by: 1)) { context in box(now: context.date) }
                } else {
                    box(now: Date())
                }
            }
            .onAppear { model.needTimerState(card.timerID) }
        }
    }

    private var name: String { card.what ?? card.title ?? "Timer" }
    private var record: TimerRecord? { card.timerID.flatMap { model.timerRecords[$0] } }

    private func box(now: Date) -> some View {
        TimerBox(name: name, face: face(now: now), timerID: card.timerID, repeatable: card.started != nil, model: model)
    }

    private func face(now: Date) -> TimerBox.Face {
        if record?.state == .cancelled { return .cancelled(at: record?.cancelledAt) }
        if record?.state != .fired, let ends = card.timerEnds, ends > now {
            let fraction = TimerClock.remaining(started: card.startedDate, ends: ends, now: now) ?? 1
            return .running(left: TimerClock.countdown(ends.timeIntervalSince(now)), fraction: fraction, ends: ends)
        }
        return .done(due: card.timerEnds ?? card.whenDate)
    }
}

/// The timer's end out of the notch (cards.timer.closed, Ended; the lab's TimerEnded): the ring full and orange with
/// Done at the left, "Timer" in orange, the name large, when it ended, Stop then Repeat. It comes out of the notch like a
/// reminder and stays until handled or the owner hovers, clicks or opens the chat (APP-624). Stop and Repeat show while
/// FERB's row says the timer fired and wasn't repeated and the owner hasn't stopped it (DMN-548,
/// `NotchModel.timerAlertOpen`). Without a model (another day's chat) it is a record: no buttons.
struct TimerDoneView: View {
    let name: String
    let due: Date?
    let timerID: String?
    /// The timer's start is known: a duration to repeat.
    let repeatable: Bool
    var model: NotchModel?
    var framed = false

    /// A timer's arrival (its reminder card).
    init(card: ResultCard, model: NotchModel?, framed: Bool = false) {
        name = card.title ?? "Timer"
        due = card.dueDate
        timerID = card.timerID
        repeatable = card.started != nil
        self.model = model
        self.framed = framed
    }

    var body: some View {
        if framed {
            // its one box in the chat (APP-769): the same TimerBox as its set card, ended
            TimerBox(name: name, face: model == nil ? .record(ended: due) : .done(due: due), timerID: timerID,
                     repeatable: repeatable, model: model)
                .onAppear { model?.needTimerState(timerID) }
        } else {
            ended
        }
    }

    private var ended: some View {
        HStack(alignment: .center, spacing: Space.xl) {
            ZStack {
                ProgressRing(1, tint: Palette.timer, line: 7)
                Text("Done").font(.system(size: Ink.heading.size, weight: .semibold)).foregroundStyle(Palette.timer)
            }
            .frame(width: 104, height: 104)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.s) {
                KindLine("timer", "Timer", color: Palette.timer)
                Text(verbatim: name).ink(.display).fixedSize(horizontal: false, vertical: true)
                if let due { Text("Ended at " + CardTime.time(due) + ".").ink(.body, .dim) }
                if let model, let id = timerID {
                    TimerAlertButtons(id: id, repeatable: repeatable, model: model).padding(.top, Space.xs)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear { model?.needTimerState(timerID) }
    }
}

/// A fired timer's Stop and Repeat, shown from the model's answer (`timerAlertOpen`), never per-view state: Stop is the
/// solid button and comes first, Repeat beside it (cards.timer).
private struct TimerAlertButtons: View {
    let id: String
    /// The card has the timer's start: a duration to repeat.
    let repeatable: Bool
    @ObservedObject var model: NotchModel

    var body: some View {
        if model.timerAlertOpen(id) {
            HStack(spacing: 6) {
                Button("Stop") { model.stopTimerAlert(id) }
                    .buttonStyle(.ferb(.primary))
                    .accessibilityLabel("Stop the timer alert")
                if repeatable {
                    Button("Repeat") { model.repeatTimer(id) }
                        .buttonStyle(.ferb(.regular))
                        .accessibilityLabel("Repeat the timer")
                }
            }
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
            // no ears while FERB works or a question waits with the notch closed (the owner, 2026-12-04, APP-1184)
            if let timer = model.soonestTimer(now: context.date) {
                let left = TimerClock.countdown(timer.ends.timeIntervalSince(context.date))
                let running = model.runningTimers.filter { $0.ends > context.date }.count
                HStack(spacing: 0) {
                    // with two or more running, a small count beside the glyph (cards.timer.closed, Two timers)
                    HStack(spacing: 3) {
                        Image(systemName: "timer").font(.system(size: min(Ink.body.size, height * 0.5), weight: .semibold))
                        if running > 1 {
                            Text(verbatim: "\(running)").font(.system(size: Ink.micro.size, weight: .bold)).monospacedDigit()
                        }
                    }
                    .foregroundStyle(Palette.timer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(pill ? AnyView(ear(leading: true)) : AnyView(Color.clear))
                    Color.clear.frame(width: gap)
                    // a long countdown widens the ear (PanelCoordinator.timerEar), never shrinks its digits
                    TimerDigits(text: left, size: min(Ink.body.size, height * 0.48), tint: Palette.timer)
                        .lineLimit(1).fixedSize()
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
