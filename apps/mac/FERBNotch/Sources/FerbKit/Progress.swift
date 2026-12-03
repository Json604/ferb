import AppKit
import QuartzCore
import SwiftUI

// How FERB shows that it is alive and getting somewhere, without a clock.
//
// The owner's rule is firm: no timers, no elapsed seconds, no rotating waiting words (APP-1156). A clock makes
// work feel slower. So progress here is made of things that are true and that move only when the work moves:
//   1. dots at once, in the place where the answer will be;
//   2. one live line in code's words, which changes when the work changes, with a spinner after it;
//   3. from two steps on, a count ("2 of 4") and a short track of steps that fills;
//   4. the step's own glyph turning from waiting, to working, to a tick;
//   5. an end that can be seen: the tick lands, the list folds to "4 steps done", the camera edge glows green.

// MARK: Spinner, tick, dots

/// FERB's one spinner: 70% of a circle with round ends, one turn in 0.9 s (PHN-851). With Reduce Motion it is a
/// still dot (APP-718). A quick spinner makes the same wait feel shorter.
///
/// The arc is a Core Animation layer that the render server turns: a turning spinner costs the main thread nothing per
/// frame. Drawn by SwiftUI at 30 frames a second it redrew its host each time, 0.2 to 0.3 ms of every scroll step while
/// a task ran (2026-12-03). Every spinner keeps one 0.9 s clock, so all of them in view turn together, as before.
public struct Spinner: View {
    public var size: CGFloat
    public var color: Color
    /// Stops turning while the spinner is out of view (a row scrolled away): FERB's row spinner did, and nothing is
    /// drawn again for it then (APP-800). It also stops by itself outside a window and while hidden.
    public var paused: Bool
    @Calm private var calm

    /// One turn, in seconds.
    public static let turn: CFTimeInterval = 0.9

    public init(size: CGFloat = 12, color: Color = Tone.text, paused: Bool = false) {
        self.size = size
        self.color = color
        self.paused = paused
    }

    public var body: some View {
        if calm {
            Circle().fill(color.opacity(0.8)).frame(width: size * 0.45, height: size * 0.45).frame(width: size, height: size)
        } else {
            SpinnerArc(size: size, color: color, paused: paused)
                .frame(width: size, height: size)
                .accessibilityLabel("Working")
        }
    }
}

/// The spinner's arc in a layer of its own, turned by the render server.
private struct SpinnerArc: NSViewRepresentable {
    let size: CGFloat
    let color: Color
    let paused: Bool

    func makeNSView(context: Context) -> SpinnerArcView { SpinnerArcView() }

    func updateNSView(_ view: SpinnerArcView, context: Context) {
        view.set(size: size, color: color.resolve(in: context.environment).cgColor, paused: paused)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SpinnerArcView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

/// 70% of a circle with round ends (the stroke 14% of the size, at least 1.4 pt, 7% in from the edge), turning
/// clockwise once in `Spinner.turn` while it is in a window, shown and not paused. Clicks pass through it.
final class SpinnerArcView: NSView {
    private let arc = CAShapeLayer()
    private var size: CGFloat = 0
    private var paused = false
    private static let key = "turn"

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        arc.fillColor = nil
        arc.lineCap = .round
        arc.strokeEnd = 1
        layer?.addSublayer(arc)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether it turns now (tests read it).
    var isTurning: Bool { arc.animation(forKey: Self.key) != nil }

    func set(size: CGFloat, color: CGColor, paused: Bool) {
        Self.quietly {
            if arc.strokeColor.map({ $0 != color }) ?? true { arc.strokeColor = color }
        }
        if self.size != size {
            self.size = size
            needsLayout = true
        }
        if self.paused != paused {
            self.paused = paused
            turn()
        }
    }

    override func layout() {
        super.layout()
        Self.quietly {
            arc.frame = bounds
            arc.lineWidth = max(1.4, size * 0.14)
            let radius = max(0, min(bounds.width, bounds.height) / 2 - max(0.7, size * 0.07))
            let path = CGMutablePath()
            path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius, startAngle: 0,
                        endAngle: -0.7 * 2 * .pi, clockwise: true)
            arc.path = path
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        Self.quietly { arc.contentsScale = window?.backingScaleFactor ?? 2 }
        turn()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        Self.quietly { arc.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    override func viewDidHide() {
        super.viewDidHide()
        turn()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        turn()
    }

    /// Turning while it can be seen; stopped where it is otherwise.
    private func turn() {
        if !paused && window != nil && !isHiddenOrHasHiddenAncestor {
            guard !isTurning else { return }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi                      // clockwise: the layer's y points up
            spin.duration = Spinner.turn
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            // on the one clock every spinner keeps: a spinner that starts mid-turn starts where the others are
            let now = CACurrentMediaTime()
            spin.beginTime = arc.convertTime(now - now.truncatingRemainder(dividingBy: Spinner.turn), from: nil)
            Self.quietly { arc.transform = CATransform3DIdentity }
            arc.add(spin, forKey: Self.key)
        } else if isTurning {
            let angle = (arc.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0
            Self.quietly { arc.transform = CATransform3DMakeRotation(angle, 0, 0, 1) }
            arc.removeAnimation(forKey: Self.key)
        }
    }

    /// Changes to the arc's layer without Core Animation's implicit fades.
    private static func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

private struct TickShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.54))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.80))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.22))
        return path
    }
}

/// A tick that is drawn, not shown: the stroke runs from its start to its end as the thing completes.
public struct Tick: View {
    public var size: CGFloat
    public var color: Color
    /// Draws itself in when it appears. Off for a tick that is simply there, as in a row scrolled into view: a list
    /// of finished things never animates as it scrolls (APP-806).
    public var drawsIn: Bool
    @State private var drawn = false
    @Calm private var calm

    public init(size: CGFloat = 12, color: Color = Tone.text, drawsIn: Bool = true) {
        self.size = size
        self.color = color
        self.drawsIn = drawsIn
    }

    public var body: some View {
        TickShape()
            .trim(from: 0, to: drawn || calm || !drawsIn ? 1 : 0)
            .stroke(color, style: StrokeStyle(lineWidth: max(1.5, size * 0.15), lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .onAppear {
                guard drawsIn else { return }
                withAnimation(Motion.enter.delay(Motion.seconds(0.04))) { drawn = true }
            }
            .accessibilityLabel("Done")
    }
}

/// Three dots where FERB's reply will be, the moment a message is sent. The only thing shown while FERB works
/// out a reply (APP-1156).
public struct TypingDots: View {
    public var color: Color
    @Calm private var calm

    public init(color: Color = Tone.textDim) { self.color = color }

    public var body: some View {
        TimelineView(.animation(paused: calm)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    let wave = calm ? 0.6 : 0.5 + 0.5 * sin((t * 1000 / 1100 - Double(index) * 0.16) * 2 * .pi)
                    Circle().fill(color)
                        .frame(width: 5, height: 5)
                        .opacity(0.35 + 0.65 * wave)
                        .offset(y: calm ? 0 : -1.5 * wave)
                }
            }
        }
        .frame(height: 12)
        .accessibilityLabel("FERB is replying")
    }
}

// MARK: The live line

/// What FERB is doing right now, in code's words ("Checking the result"), with the spinner after the words.
/// When the words change the old line lifts away and the new one rises in, so the line reads as an indicator
/// and never as frozen text (APP-1145). It moves only when the work does.
public struct LiveLine: View {
    public var words: String
    public var working: Bool
    public var tone: InkTone
    /// The light band sweeping across the words (`Shimmer`): on for every live line unless a caller turns it off. A
    /// running step whose glyph already spins passes `working: false` and still sweeps.
    public var shimmers: Bool
    /// Stops the sweep and the spinner while the line is out of view (a row scrolled away, APP-800).
    public var paused: Bool

    public init(_ words: String, working: Bool = true, tone: InkTone = .dim, shimmers: Bool = true, paused: Bool = false) {
        self.words = words
        self.working = working
        self.tone = tone
        self.shimmers = shimmers
        self.paused = paused
    }

    public var body: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                ShimmerText(words, .caption, color: tone.color, live: shimmers, paused: paused)
                    .id(words)
                    .transition(.asymmetric(insertion: .modifier(active: Arrives(shown: false, rise: 5, blur: 3), identity: Arrives(shown: true)),
                                            removal: .modifier(active: Arrives(shown: false, rise: -5, blur: 3), identity: Arrives(shown: true))))
            }
            if working { Spinner(size: 9, color: tone.color, paused: paused).transition(.opacity) }
        }
        .animation(Motion.enter, value: words)
        .animation(Motion.quick, value: working)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Steps

public enum StepMark: Equatable {
    /// Not started. May name what it waits for.
    case waiting
    case running
    case done
    /// Couldn't do it.
    case failed
    /// Stopped for the owner.
    case asks
    /// Will not run (an earlier step failed, or the owner stopped it).
    case skipped
}

/// A step's glyph. One small shape that turns from waiting, to working, to done, in place.
public struct StepGlyph: View {
    public var state: StepMark
    public var size: CGFloat
    /// The state it was first drawn in: its tick draws itself in only for a step that ends while it is shown. A step
    /// built already done (a row scrolled into view, a day opened) is simply ticked: a list of finished things never
    /// animates as it scrolls (APP-806), and a tick drawing in on every row built kept a long day's rows laying out
    /// again on every scroll step (2026-12-03).
    @State private var firstState: StepMark

    public init(_ state: StepMark, size: CGFloat = 12) {
        self.state = state
        self.size = size
        _firstState = State(initialValue: state)
    }

    public var body: some View {
        ZStack {
            switch state {
            case .waiting:
                Circle().strokeBorder(Tone.textFaint.opacity(0.7), lineWidth: 1.3).padding(size * 0.14).transition(.swap)
            case .running:
                Spinner(size: size, color: Lamp.amber).transition(.swap)
            case .done:
                Tick(size: size, color: Tone.textDim, drawsIn: firstState != .done).transition(.swap)
            case .failed:
                Image(systemName: "xmark").font(.system(size: size * 0.72, weight: .bold)).foregroundStyle(Lamp.red).transition(.swap)
            case .asks:
                Circle().fill(Lamp.amber).padding(size * 0.22).transition(.swap)
            case .skipped:
                Capsule().fill(Tone.textFaint.opacity(0.7)).frame(width: size * 0.6, height: 1.5).transition(.swap)
            }
        }
        .frame(width: size, height: size)
        .animation(Motion.quick, value: state)
    }
}

/// The count as a shape: one short piece per step. Done pieces are lit, the working one glows amber and
/// breathes, the rest wait. It fills only when a step really ends.
public struct StepTrack: View {
    public var states: [StepMark]
    @Calm private var calm
    @State private var low = false

    public init(_ states: [StepMark]) { self.states = states }

    public var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                Capsule().fill(color(state))
                    .frame(height: 3)
                    .opacity(state == .running && low && !calm ? 0.45 : 1)
            }
        }
        .animation(Motion.progress, value: states)
        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: low)
        .onAppear { low = true }
        .accessibilityLabel("\(states.filter { $0 == .done }.count) of \(states.count) steps done")
    }

    private func color(_ state: StepMark) -> Color {
        switch state {
        case .done: return Tone.text.opacity(0.75)
        case .running, .asks: return Lamp.amber
        case .failed: return Lamp.red
        case .waiting, .skipped: return Tone.fill3
        }
    }
}

public struct Step: Identifiable, Equatable {
    public var id: String { title }
    public var title: String
    public var state: StepMark
    /// Code's words for what this step is doing now, or why it stopped.
    public var line: String?

    public init(_ title: String, _ state: StepMark = .waiting, line: String? = nil) {
        self.title = title
        self.state = state
        self.line = line
    }
}

/// A single ask with two or more steps (APP-1159): the count, the track, each step with its glyph, the running
/// step's live line. When everything is done it folds to one line, "4 steps done", that opens again on a click.
public struct StepList: View {
    public var steps: [Step]
    @State private var open = false

    public init(_ steps: [Step]) { self.steps = steps }

    private var finished: Bool { steps.allSatisfy { $0.state == .done } }
    private var doneCount: Int { steps.filter { $0.state == .done }.count }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if finished {
                Button { withAnimation(Motion.move) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Tick(size: 11, color: Lamp.green)
                        Text("\(steps.count) steps done").ink(.caption, .dim)
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHand()
                .transition(.arrive)
            } else {
                HStack(spacing: Space.s) {
                    Text("\(doneCount) of \(steps.count)").ink(.caption, .dim).monospacedDigit()
                        .contentTransition(.numericText())
                    StepTrack(steps.map(\.state)).frame(maxWidth: 120)
                }
                .transition(.opacity)
            }
            if !finished || open {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(steps) { step in
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            StepGlyph(step.state, size: 11).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1.5 }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.title).ink(.note, step.state == .waiting || step.state == .skipped ? .faint : (step.state == .done ? .dim : .primary))
                                if let line = step.line, step.state != .done {
                                    if step.state == .running {
                                        LiveLine(line, working: false)
                                    } else {
                                        Text(line).ink(.caption, color: step.state == .failed ? Lamp.redSoft : (step.state == .asks ? Lamp.amber : Tone.textFaint))
                                    }
                                }
                            }
                        }
                    }
                }
                .transition(.arrive)
            }
        }
        .animation(Motion.move, value: steps)
    }
}

// MARK: Measured progress

/// A measured amount: bytes moved, memories read. It glides to each new value and never jumps.
public struct ProgressBar: View {
    public var value: Double
    public var tint: Color
    public var height: CGFloat

    public init(_ value: Double, tint: Color = Tone.text, height: CGFloat = 4) {
        self.value = value
        self.tint = tint
        self.height = height
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Tone.fill2)
                Capsule().fill(tint).frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(Motion.progress, value: value)
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}

/// A ring that fills or drains: a timer, a secret's thirty seconds.
public struct ProgressRing: View {
    public var value: Double
    public var tint: Color
    public var line: CGFloat

    public init(_ value: Double, tint: Color = Lamp.orange, line: CGFloat = 3) {
        self.value = value
        self.tint = tint
        self.line = line
    }

    public var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.2), lineWidth: line)
            Circle().trim(from: 0, to: min(max(value, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(line / 2)
        .animation(Motion.progress, value: value)
    }
}

// MARK: Loading

/// A placeholder in the shape of what is coming. A page that is still loading shows these, never "Nothing yet"
/// and never an error (PHN-750, PHN-816).
public struct Skeleton: View {
    public var width: CGFloat?
    public var height: CGFloat
    public var radius: CGFloat
    @State private var low = false
    @Calm private var calm

    public init(width: CGFloat? = nil, height: CGFloat = 10, radius: CGFloat = 5) {
        self.width = width
        self.height = height
        self.radius = radius
    }

    public var body: some View {
        Radius.shape(radius).fill(Tone.fill2)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            .opacity(low && !calm ? 0.45 : 1)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: low)
            .onAppear { low = true }
            .accessibilityHidden(true)
    }
}

/// A loading row: a title and a line, as most of FERB's rows are.
public struct SkeletonRow: View {
    public var title: CGFloat
    public var line: CGFloat
    public init(title: CGFloat = 160, line: CGFloat = 240) {
        self.title = title
        self.line = line
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Skeleton(width: title, height: 11)
            Skeleton(width: line, height: 9)
        }
        .padding(.vertical, 3)
    }
}

/// Earlier messages loading as the owner scrolls up: a small loader, no button (APP-806).
public struct LoadingEarlier: View {
    public init() {}
    public var body: some View {
        HStack(spacing: 6) {
            Text("Loading earlier messages").ink(.caption, .faint)
            Spinner(size: 9, color: Tone.textFaint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.s)
    }
}

// MARK: Watching work

/// The round live picture of a running task (APP-900): 27 points, an amber outline and a small amber dot.
/// Before the first frame it is a black disc with a small spinner. There is no revolving line.
public struct PreviewCircle<Picture: View>: View {
    public var loaded: Bool
    public var size: CGFloat
    @ViewBuilder public var picture: Picture

    public init(loaded: Bool = true, size: CGFloat = Metric.previewCircle, @ViewBuilder picture: () -> Picture) {
        self.loaded = loaded
        self.size = size
        self.picture = picture()
    }

    public var body: some View {
        ZStack {
            Circle().fill(.black)
            if loaded {
                picture.frame(width: size, height: size).clipShape(Circle()).transition(.opacity)
            } else {
                Spinner(size: size * 0.4, color: Tone.textDim).transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Lamp.amber, lineWidth: 1.5))
        .overlay(alignment: .bottomTrailing) {
            Circle().fill(Lamp.amber).frame(width: 6, height: 6)
                .overlay(Circle().stroke(.black, lineWidth: 1.5))
        }
        .animation(Motion.enter, value: loaded)
        .accessibilityLabel("Live picture of the task")
    }
}

/// A stand-in page for a live picture: something that reads as a web page at 27 points.
public struct MiniPage: View {
    public var tint: Color
    public init(tint: Color = Color(hex: 0x3D9BFF)) { self.tint = tint }
    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Rectangle().fill(tint).frame(height: 6)
            Rectangle().fill(.black.opacity(0.5)).frame(width: 12, height: 2)
            Rectangle().fill(.black.opacity(0.25)).frame(width: 16, height: 2)
            Rectangle().fill(.black.opacity(0.25)).frame(width: 10, height: 2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .padding(.top, 4)
        .background(Color(hex: 0xF4F4F6))
    }
}

/// The camera edge lighting up. Amber and steady while a question waits (APP-586); two soft green pulses when
/// a task finishes, then dark (APP-564); with Reduce Motion one glow that fades.
public struct CameraLamp: View {
    public var mood: Mood
    public var width: CGFloat
    @State private var level: Double = 0
    @Calm private var calm

    public init(_ mood: Mood, width: CGFloat = 185) {
        self.mood = mood
        self.width = width
    }

    public var body: some View {
        Capsule()
            .fill(mood.lamp)
            .frame(width: width * 0.86, height: 5)
            .blur(radius: 7)
            .opacity(level)
            .allowsHitTesting(false)
            .task(id: mood) { await play() }
    }

    private func play() async {
        switch mood {
        case .asks, .failed:
            withAnimation(Motion.enter) { level = 0.9 }
        case .done:
            if calm {
                withAnimation(Motion.enter) { level = 0.8 }
                try? await Task.sleep(for: .seconds(Motion.seconds(1.6)))
                withAnimation(.easeOut(duration: Motion.seconds(0.6))) { level = 0 }
                return
            }
            for _ in 0..<2 {
                withAnimation(.easeOut(duration: Motion.seconds(0.5))) { level = 0.95 }
                try? await Task.sleep(for: .seconds(Motion.seconds(0.6)))
                withAnimation(.easeInOut(duration: Motion.seconds(1.1))) { level = 0.12 }
                try? await Task.sleep(for: .seconds(Motion.seconds(1.2)))
            }
            withAnimation(.easeOut(duration: Motion.seconds(0.4))) { level = 0 }
        default:
            withAnimation(Motion.exit) { level = 0 }
        }
    }
}
