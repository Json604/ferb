import AppKit
import SwiftUI

// The second edition's own parts: "FERB, rethought". Same glass, type, lamps and motion as the rest of the kit.
// What changes is the model: a request is one object, a question is answered where you type, what FERB touched
// and what you gave it are shown as things, and memory is a mark on your own words.

// MARK: - Sites

/// The sites' own icons the app has (APP-1183): asked for once per site through `loader` (FERB.app sets it to the
/// daemon's `sites.icon`; nothing asks without it, as in a test or the lab), kept in memory while the app runs. A site
/// with no icon, or one the daemon couldn't reach, is asked again after `retryAfter`; meanwhile its lettered stand-in.
@MainActor
public final class SiteIcons: ObservableObject {
    public static let shared = SiteIcons()
    public static let retryAfter: TimeInterval = 600

    /// The PNG of a site's icon, or nil when it has none to show now.
    public var loader: ((String) async -> Data?)?
    @Published public private(set) var images: [String: NSImage] = [:]
    private var asked: [String: Date] = [:]

    public init() {}

    /// The site as FERB keeps it: lower case, no scheme or path; nil for what isn't a site's name.
    public nonisolated static func host(_ site: String) -> String? {
        var host = site.trimmingCharacters(in: .whitespaces).lowercased()
        for prefix in ["https://", "http://"] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
        host = String(host.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        guard host.contains("."),
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }) else { return nil }
        return host
    }

    public func image(_ site: String) -> NSImage? {
        Self.host(site).flatMap { images[$0] }
    }

    /// A site's icon FERB brought another way (reading a pasted link's page, `given.link`).
    public func put(_ site: String, png: Data) {
        guard let host = Self.host(site), let image = NSImage(data: png), image.isValid else { return }
        images[host] = image
    }

    /// Asks for a site's icon when it has none and wasn't asked lately.
    public func want(_ site: String, now: Date = Date()) {
        guard let loader, let host = Self.host(site), images[host] == nil else { return }
        if let at = asked[host], now.timeIntervalSince(at) < Self.retryAfter { return }
        asked[host] = now
        Task { @MainActor in
            if let data = await loader(host), let image = NSImage(data: data), image.isValid {
                images[host] = image
            }
        }
    }
}

/// A site's own icon: the icon the site serves (SiteIcons), and until it comes, or when the site has none, a stand-in
/// drawn from its name so every site is told apart at a glance.
public struct Favicon: View {
    public var site: String
    public var size: CGFloat
    @ObservedObject private var icons = SiteIcons.shared

    public init(_ site: String, size: CGFloat = 16) {
        self.site = site
        self.size = size
    }

    private static let inks: [UInt32] = [0xE5484D, 0xF76B15, 0xE2A336, 0x46A758, 0x12A594, 0x3B82F6, 0x6E56CF, 0xD6409F, 0x0E9FB8]

    private var name: String {
        var host = site.lowercased()
        for prefix in ["https://", "http://", "www."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
        return host
    }

    public var body: some View {
        Group {
            if let image = icons.image(site) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                lettered
            }
        }
        .onAppear { icons.want(site) }
    }

    private var lettered: some View {
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 }
        return RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(Color(hex: Self.inks[sum % Self.inks.count]))
            .overlay {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The sites FERB visited, as their icons laid over one another, then how many more.
public struct FaviconStack: View {
    public var sites: [String]
    public var size: CGFloat
    public var shown: Int

    public init(_ sites: [String], size: CGFloat = 16, shown: Int = 4) {
        self.sites = sites
        self.size = size
        self.shown = shown
    }

    public var body: some View {
        HStack(spacing: Space.xs) {
            HStack(spacing: -size * 0.3) {
                ForEach(Array(sites.prefix(shown).enumerated()), id: \.offset) { index, site in
                    Favicon(site, size: size)
                        .padding(1.5)
                        .background(Tone.ink2, in: RoundedRectangle(cornerRadius: size * 0.34, style: .continuous))
                        .zIndex(Double(shown - index))
                }
            }
            if sites.count > shown {
                Text("+\(sites.count - shown)").ink(.caption, weight: .medium, .dim).monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sites.count) sites visited")
    }
}

/// One site as a chip: its icon and its name. A click runs `action` (opening the page): the chip is a button of its
/// own, so a button or a tap put around it never gets the click (owner, 2026-12-05: "nothing is happening on clicking
/// on them").
public struct SiteChip: View {
    public var site: String
    public var title: String?
    public var action: () -> Void

    public init(_ site: String, title: String? = nil, action: @escaping () -> Void = {}) {
        self.site = site
        self.title = title
        self.action = action
    }

    public var body: some View {
        Hoverable(radius: Radius.chip, action: action) { _ in
            HStack(spacing: 6) {
                Favicon(site, size: 14)
                Text(title ?? site).ink(.label).lineLimit(1)
            }
            .padding(.horizontal, Space.s)
            .frame(height: Metric.controlCompact + 2)
        }
        .help("Open \(site)")
    }
}

/// One line of the trail: the site, and what FERB took from it.
public struct TrailRow: View {
    public var site: String
    public var took: String
    public var chosen: Bool

    public init(_ site: String, took: String, chosen: Bool = false) {
        self.site = site
        self.took = took
        self.chosen = chosen
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Favicon(site, size: 14).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2.5 }
            VStack(alignment: .leading, spacing: 1) {
                Text(site).ink(.label, chosen ? .primary : .dim)
                Text(took).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.s)
            if chosen { Text("Chosen").ink(.caption, weight: .medium, color: Lamp.green) }
        }
        .padding(.vertical, 5)
    }
}

// MARK: - Pictures the lab draws in place of real ones

/// A stand-in for a photograph or a frame of video: sky, sun and a hill, coloured from a seed.
public struct StandInPicture: View {
    public var seed: Int
    public init(_ seed: Int = 0) { self.seed = seed }

    private static let skies: [(UInt32, UInt32, UInt32)] = [
        (0x6FA8E8, 0xDCEBFA, 0x4E8C6A), (0xF2A65A, 0xF7D9A8, 0x7A4E6E), (0x2B3A67, 0x8E6FA8, 0x1C2440),
        (0x9AD0C2, 0xF1F7E7, 0x2D6A6A), (0xE98074, 0xF6D8C8, 0x8E4A5A),
    ]

    public var body: some View {
        let sky = Self.skies[abs(seed) % Self.skies.count]
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                LinearGradient(colors: [Color(hex: sky.0), Color(hex: sky.1)], startPoint: .top, endPoint: .bottom)
                Circle().fill(.white.opacity(0.85)).frame(width: h * 0.22, height: h * 0.22)
                    .position(x: w * (0.3 + 0.1 * Double(abs(seed) % 4)), y: h * 0.34)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.74))
                    p.addCurve(to: CGPoint(x: w, y: h * 0.62), control1: CGPoint(x: w * 0.35, y: h * 0.5), control2: CGPoint(x: w * 0.65, y: h * 0.86))
                    p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.closeSubpath()
                }
                .fill(Color(hex: sky.2))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Things you give FERB

/// Something pasted, dropped or attached. Each kind is shown as the thing it is, never as its raw text.
public enum Given: Identifiable, Equatable {
    case link(site: String, title: String)
    case image(name: String, seed: Int)
    case video(name: String, length: String, seed: Int)
    /// A document. `kind` is its short type ("PDF", "Numbers"); `detail` its size or page count.
    case file(name: String, kind: String, detail: String)
    case text(first: String, lines: Int)
    case code(first: String, language: String, lines: Int)

    public var id: String {
        switch self {
        case .link(let site, let title): return "link:" + site + title
        case .image(let name, _): return "image:" + name
        case .video(let name, _, _): return "video:" + name
        case .file(let name, _, _): return "file:" + name
        case .text(let first, _): return "text:" + first
        case .code(let first, _, _): return "code:" + first
        }
    }
}

/// One given thing. In the composer it can be taken away again; while it is still arriving it shows how far.
public struct GivenView: View {
    public var given: Given
    public var removable: Bool
    /// 0...1 while the thing is still being read in; nil once it is whole.
    public var progress: Double?
    /// On the owner's blue bubble the tile is white-on-blue instead of light-on-glass.
    public var onBlue: Bool
    @State private var hovered = false

    public init(_ given: Given, removable: Bool = false, progress: Double? = nil, onBlue: Bool = false) {
        self.given = given
        self.removable = removable
        self.progress = progress
        self.onBlue = onBlue
    }

    private var fill: Color { onBlue ? .white.opacity(0.16) : Tone.fill2 }
    private var dim: Color { onBlue ? .white.opacity(0.75) : Tone.textFaint }
    private var ink: Color { onBlue ? .white : Tone.text }

    public var body: some View {
        tile
            .frame(height: 52)
            .background(fill, in: Radius.shape(Radius.inner))
            .clipShape(Radius.shape(Radius.inner))
            .overlay(alignment: .bottom) {
                if let progress {
                    ProgressBar(progress, tint: ink, height: 2).padding(.horizontal, Space.s).padding(.bottom, 4)
                }
            }
            .opacity(progress == nil ? 1 : 0.7)
            .overlay(alignment: .topTrailing) {
                if removable && hovered {
                    Image(systemName: "xmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(.black)
                        .frame(width: 15, height: 15).background(Tone.text, in: Circle())
                        .offset(x: 5, y: -5).transition(.opacity)
                        .accessibilityLabel("Remove")
                }
            }
            .ferbHover { hovered = $0 }
            .animation(Motion.hover, value: hovered)
            .animation(Motion.progress, value: progress)
    }

    @ViewBuilder private var tile: some View {
        switch given {
        case .link(let site, let title):
            HStack(spacing: Space.s) {
                Favicon(site, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).ink(.label, color: ink).lineLimit(1)
                    Text(site).ink(.caption, color: dim).lineLimit(1)
                }
            }
            .padding(.horizontal, Space.s)
            .frame(maxWidth: 210, alignment: .leading)
        case .image(_, let seed):
            StandInPicture(seed).frame(width: 52)
        case .video(_, let length, let seed):
            StandInPicture(seed).frame(width: 84)
                .overlay { Color.black.opacity(0.22) }
                .overlay {
                    Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(.black.opacity(0.45), in: Circle())
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(length).font(.system(size: 9, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1.5)
                        .background(.black.opacity(0.55), in: Capsule()).padding(4)
                }
        case .file(let name, let kind, let detail):
            HStack(spacing: Space.s) {
                page(kind)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).ink(.label, color: ink).lineLimit(1).truncationMode(.middle)
                    Text(detail).ink(.caption, color: dim).lineLimit(1)
                }
            }
            .padding(.horizontal, Space.s)
            .frame(maxWidth: 190, alignment: .leading)
        case .text(let first, let lines):
            VStack(alignment: .leading, spacing: 3) {
                Text(first).ink(.caption, color: ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("Pasted text · \(lines) lines").ink(.micro, color: dim)
            }
            .padding(.horizontal, Space.s)
            .frame(width: 176, alignment: .leading)
        case .code(let first, let language, let lines):
            VStack(alignment: .leading, spacing: 4) {
                Text(first).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(ink).lineLimit(1)
                Text("\(language) · \(lines) lines").ink(.micro, color: dim)
            }
            .padding(.horizontal, Space.s)
            .frame(width: 176, alignment: .leading)
        }
    }

    /// A sheet of paper with its kind written on it.
    private func page(_ kind: String) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(onBlue ? .white : Tone.text)
            .frame(width: 26, height: 34)
            .overlay(alignment: .bottom) {
                Text(kind.uppercased().prefix(4)).font(.system(size: 7, weight: .heavy)).foregroundStyle(.black.opacity(0.7)).padding(.bottom, 4)
            }
            .overlay(alignment: .top) {
                VStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { _ in Capsule().fill(.black.opacity(0.18)).frame(height: 1.5) }
                }
                .padding(.horizontal, 5).padding(.top, 6)
            }
    }
}

/// The things waiting to go with a message, in one row above the words.
public struct GivenTray: View {
    public var things: [Given]
    public var removable: Bool
    public var arriving: [String: Double]
    public var onBlue: Bool

    public init(_ things: [Given], removable: Bool = true, arriving: [String: Double] = [:], onBlue: Bool = false) {
        self.things = things
        self.removable = removable
        self.arriving = arriving
        self.onBlue = onBlue
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(things) { thing in
                GivenView(thing, removable: removable, progress: arriving[thing.id], onBlue: onBlue).transition(.arrive)
            }
        }
        .animation(Motion.move, value: things)
    }
}

/// The composer with things on it: what you pasted or dropped sits above your words as objects.
public struct GivenComposer: View {
    public var things: [Given]
    public var typed: String?
    public var arriving: [String: Double]
    public var placeholder: String

    public init(_ things: [Given], typed: String? = nil, arriving: [String: Double] = [:], placeholder: String = "Ask anything…") {
        self.things = things
        self.typed = typed
        self.arriving = arriving
        self.placeholder = placeholder
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if !things.isEmpty {
                GivenTray(things, arriving: arriving).padding(.top, 4)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.92), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
            }
            HStack(alignment: .bottom, spacing: Space.s) {
                Group {
                    if let typed { Text(typed).ink(.body).fixedSize(horizontal: false, vertical: true) }
                    else { Text(things.isEmpty ? placeholder : "Say what to do with \(things.count == 1 ? "this" : "these")…").ink(.body, .faint) }
                }
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .padding(.bottom, 2)
                if typed != nil || !things.isEmpty {
                    IconButton("arrow.up", label: "Send", filled: true, tint: Tone.text)
                } else {
                    IconButton("mic", label: "Hold right Command and Option to talk")
                }
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Tone.fill1, in: Radius.shape(Radius.surface))
        .animation(Motion.move, value: things)
    }
}

/// Your message with the things you gave: the same objects, now on your blue.
public struct GivenBubble: View {
    public var text: String?
    public var things: [Given]
    public var state: SendState

    public init(_ text: String? = nil, things: [Given], state: SendState = .sent) {
        self.text = text
        self.things = things
        self.state = state
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            GivenTray(things, removable: false, onBlue: true)
            if let text { Text(text).ink(.body, color: .white).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(Space.s)
        .padding(.horizontal, text == nil ? 0 : 2)
        .background(Lamp.blue, in: Radius.shape(Radius.surface))
        .opacity(state == .sending ? 0.6 : 1)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
        .animation(Motion.quick, value: state)
    }
}

// MARK: - A request is one object

/// Where a request stands.
public enum SlipState: Equatable {
    /// At work on step `step` (1-based) of `of`. The head counts the steps done, “1 of 4” while the second runs, as
    /// FERB's checklist does (PHN-856, StepChecklist.count); the track lights the running one.
    case working(step: Int, of: Int, line: String)
    /// Waiting for the owner. The words name what it waits for; the answer is given in the composer.
    case asks(String)
    /// FERB set the task down where it is, its work kept, until the owner says how to go on (ORCH-308). The words
    /// are why, as the task said it. Blue: the owner's colour, because the next move is his.
    case paused(String)
    case done
    /// Done, and its result changed afterwards: the words say why (APP-300's “Updated” row, APP-719: the line stays
    /// in sight). The outcome shown is the new one. Blue, like a paused slip.
    case updated(String)
    case failed(String)
    /// Stopped by the owner (ORCH-613): his decision, never a failure, so neutral and never red. The words say what
    /// stopping left, when there is something to say; the outcome keeps whatever was already done.
    case stopped(String?)
    /// Ended without finishing and without anyone stopping it (FERB quit, the Mac restarted): “Not finished”, neutral,
    /// with what was done kept. Seen on a past day and in History.
    case unfinished(String?)

    /// The word at the slip's right while it is not counting steps; nil while it works or when it ended well.
    public var word: String? {
        switch self {
        case .working, .done: return nil
        case .asks: return "Waiting for you"
        case .paused: return "Paused"
        case .updated: return "Updated"
        case .failed: return "Couldn’t finish"
        case .stopped: return "Stopped"
        case .unfinished: return "Not finished"
        }
    }

    /// The whole slip's colour (APP-621): red only for a request that failed as a whole, blue while it is paused or
    /// once it was updated, neutral otherwise. A waiting slip stays neutral: the question at the composer carries
    /// the amber, one amber surface at a time.
    public var tint: CardTint {
        switch self {
        case .failed: return .failed
        case .paused, .updated: return .paused
        default: return .none
        }
    }

    /// The colour of `word` on the Mac.
    public var wordColor: Color {
        switch self {
        case .asks: return Lamp.amber
        case .paused, .updated: return Lamp.blue
        case .failed: return Lamp.redSoft
        default: return Tone.textDim
        }
    }

    /// The slip shows what it came to (its outcome) in this state: when done or updated, and when stopped (what
    /// was done before the stop stays).
    public var showsOutcome: Bool {
        switch self {
        case .done, .updated, .stopped, .unfinished: return true
        default: return false
        }
    }
}

/// How a long outcome is shown (APP-719, APP-725): only one taller than about eight lines folds, to its first
/// three, with Show more under a fade; opened, it reads in full with Show less. The same text either way.
public enum Fold: Equatable {
    case folded, open
}

/// One request and everything it becomes: its name, its live state, then its outcome, changing in place. What
/// FERB touched to get there is at its foot.
public struct Slip<Outcome: View>: View {
    public var title: String
    public var state: SlipState
    public var sites: [String]
    public var steps: Int
    public var picture: Bool
    /// A long outcome's fold; nil when it is short enough to show whole.
    public var fold: Fold?
    /// The outcome's height while folded: three lines of body text by default.
    public var foldHeight: CGFloat
    @ViewBuilder public var outcome: Outcome

    public init(_ title: String, state: SlipState, sites: [String] = [], steps: Int = 0, picture: Bool = false,
                fold: Fold? = nil, foldHeight: CGFloat = 54, @ViewBuilder outcome: () -> Outcome) {
        self.title = title
        self.state = state
        self.sites = sites
        self.steps = steps
        self.picture = picture
        self.fold = fold
        self.foldHeight = foldHeight
        self.outcome = outcome()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(title).ink(.strong).lineLimit(1)
                Spacer(minLength: Space.s)
                ZStack(alignment: .trailing) {
                    switch state {
                    case .working(let step, let of, _):
                        HStack(spacing: Space.s) {
                            StepTrack((0..<of).map { $0 < step - 1 ? .done : ($0 == step - 1 ? .running : .waiting) }).frame(width: CGFloat(of) * 14)
                            Text("\(step - 1) of \(of)").ink(.caption, .dim).monospacedDigit()
                        }
                        .transition(.swap)
                    case .done: Tick(size: 12, color: Lamp.green).transition(.swap)
                    default:
                        if let word = state.word {
                            Text(word).ink(.caption, weight: .medium, color: state.wordColor).transition(.swap)
                        }
                    }
                }
            }
            switch state {
            case .working(_, _, let line):
                HStack(spacing: Space.s) {
                    LiveLine(line, working: true)
                    Spacer(minLength: 0)
                    if picture { PreviewCircle { MiniPage() } }
                }
                .transition(.arrive)
            case .asks(let waits):
                Text(waits).ink(.note, .dim).fixedSize(horizontal: false, vertical: true).transition(.arrive)
            case .paused(let why):
                Text(why).ink(.note).fixedSize(horizontal: false, vertical: true).transition(.arrive)
            case .failed(let why):
                Text(why).ink(.note, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true).transition(.arrive)
            case .stopped(let left), .unfinished(let left):
                if let left { Text(left).ink(.note, .dim).fixedSize(horizontal: false, vertical: true).transition(.arrive) }
                folding
            case .done:
                folding
            case .updated(let why):
                folding
                SlipUpdated(why).transition(.arrive)
            }
            if !sites.isEmpty || steps > 0 {
                HStack(spacing: Space.s) {
                    if !sites.isEmpty {
                        FaviconStack(sites, size: 14)
                        Text(sites.count == 1 ? sites[0] : "\(sites.count) sites").ink(.caption, .faint)
                    }
                    Spacer(minLength: 0)
                    if steps > 0 {
                        HStack(spacing: 3) {
                            Text("\(steps) steps").ink(.caption, .faint)
                            Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).foregroundStyle(Tone.textFaint)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .card(state.tint)
        .animation(Motion.move, value: state)
        .animation(Motion.move, value: fold)
    }

    @ViewBuilder private var folding: some View {
        if let fold {
            Folded(open: fold == .open, shown: foldHeight) { outcome }.transition(.arrive)
        } else {
            outcome.transition(.arrive)
        }
    }
}

/// The line under an updated result: why it changed, in the owner's blue, and never folded away (APP-719).
public struct SlipUpdated: View {
    public var why: String
    public init(_ why: String) { self.why = why }
    public var body: some View {
        Text(why.hasPrefix("Updated") ? why : "Updated: " + why)
            .ink(.note, color: Lamp.blue).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Long text, folded

/// Long text shown in part (APP-725): the first lines, fading out, and Show more that opens it in place
/// (APP-1147): the top stays where it is and the text grows downward. One pair of words for every fold.
public struct Folded<Content: View>: View {
    public var open: Bool
    /// The height shown while folded.
    public var shown: CGFloat
    @ViewBuilder public var content: Content

    public init(open: Bool, shown: CGFloat, @ViewBuilder content: () -> Content) {
        self.open = open
        self.shown = shown
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: open ? nil : shown, alignment: .top)
                .clipped()
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: open ? 1 : 0.55),
                                           .init(color: open ? .black : .black.opacity(0.0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            FoldControl(open: open)
        }
        .animation(Motion.move, value: open)
    }
}

/// Show more / Show less: a quiet control with a chevron that turns.
public struct FoldControl: View {
    public var open: Bool
    /// Drawn under the pointer, for a still picture.
    public var hovered: Bool
    public init(open: Bool, hovered: Bool = false) {
        self.open = open
        self.hovered = hovered
    }
    public var body: some View {
        Hoverable(radius: Radius.chip, rest: hovered ? Tone.fill3 : .clear) { hover in
            HStack(spacing: 4) {
                Text(open ? "Show less" : "Show more").ink(.label, hover || hovered ? .primary : .dim)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.horizontal, 6)
            .frame(height: 20)
        }
        .padding(.leading, -6)
    }
}

// MARK: - The question is answered where you type

/// The composer when FERB needs an answer: the question sits on top of the field, its choices are the field's
/// own buttons, and typing instead tells FERB what to do. One place for everything the owner says.
///
/// Built from a `Question` it draws every line the gateway sends, in the shared order, with each answer's key: Esc
/// is always the safe answer, and Return never answers a hard-to-undo question (see `Question.key(for:)`).
public struct AskComposer: View {
    public var question: String
    public var why: String?
    /// The exact thing FERB will do, to the letter: an amount, an address, a command.
    public var exact: String?
    /// The choices, the recommended one first.
    public var options: [String]
    /// Which of several waiting questions this is, e.g. (1, 2).
    public var count: (Int, Int)?
    public var typed: String?
    public var phase: AnswerPhase
    /// The whole question, when the composer was built from one.
    public var asked: Question?
    public var basisShown: Bool
    public var evidenceOpen: Bool
    /// The page's picture, for a question whose page was captured (a payment, GATE-579).
    public var picture: AnyView?

    public init(_ question: String, why: String? = nil, exact: String? = nil, options: [String] = ["Yes", "No"],
                count: (Int, Int)? = nil, typed: String? = nil, phase: AnswerPhase = .waiting) {
        self.question = question
        self.why = why
        self.exact = exact
        self.options = options
        self.count = count
        self.typed = typed
        self.phase = phase
        self.asked = nil
        self.basisShown = false
        self.evidenceOpen = false
        self.picture = nil
    }

    /// Every line of `asked`, its keys and its field.
    public init(_ asked: Question, count: (Int, Int)? = nil, typed: String? = nil, phase: AnswerPhase = .waiting,
                basisShown: Bool = false, evidenceOpen: Bool = false, picture: AnyView? = nil) {
        self.question = asked.question
        self.why = asked.reasonLine
        self.exact = asked.exact
        self.options = asked.options
        self.count = count
        self.typed = typed
        self.phase = phase
        self.asked = asked
        self.basisShown = basisShown
        self.evidenceOpen = evidenceOpen
        self.picture = picture
    }

    private var answered: String? {
        if case .answered(let words) = phase { return words }
        return nil
    }

    private var head: String { asked?.head.words ?? "FERB needs your answer" }
    private var hint: String? { asked == nil ? "Or tell FERB what to do instead…" : asked?.field.hint }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Text(answered == nil ? head : "You answered").ink(.caption, weight: .medium, color: answered == nil ? Lamp.amber : Tone.textDim)
                    Spacer(minLength: 0)
                    if let count, answered == nil { Text("\(count.0) of \(count.1)").ink(.caption, .dim).monospacedDigit() }
                }
                if let answered {
                    Text(question).ink(.strong).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Tick(size: 11, color: Lamp.green)
                        Text(answered).ink(.note, .dim)
                    }
                    .transition(.arrive)
                } else {
                    if let asked {
                        QuestionBody(asked, basisShown: basisShown, evidenceOpen: evidenceOpen) { if let picture { picture } }
                    } else {
                        Text(question).ink(.strong).fixedSize(horizontal: false, vertical: true)
                        if let why { Text(why).ink(.note, .dim).fixedSize(horizontal: false, vertical: true) }
                        if let exact { CodeBox(exact) }
                    }
                    if !options.isEmpty {
                        HStack(spacing: Space.s) {
                            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                                if index == 0, case .sending(let words) = phase {
                                    ActionButton(option, phase: .working(words), rank: .primary)
                                } else {
                                    let key = asked?.key(for: index)
                                    Button {} label: {
                                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                                            Text(option)
                                            if let key { KeyHint(key, onIvory: index == 0) }
                                        }
                                    }
                                    .buttonStyle(.ferb(index == 0 ? .primary : .regular))
                                    .disabled(phase != .waiting)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                    if let note = asked?.note { AnswerNote(note) }
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(answered == nil ? CardTint.asks.fill : Tone.fill1)
            if answered == nil, let hint {
                HStack(alignment: .bottom, spacing: Space.s) {
                    Group {
                        if let typed { Text(typed).ink(.body).fixedSize(horizontal: false, vertical: true) }
                        else { Text(hint).ink(.body, .faint) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                    .padding(.bottom, 2)
                    if typed != nil { IconButton("arrow.up", label: "Send", filled: true, tint: Tone.text) }
                    else { IconButton("mic", label: "Hold right Command and Option to talk") }
                }
                .padding(.leading, Space.m)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background(Tone.fill1)
            }
        }
        .clipShape(Radius.shape(Radius.surface))
        .animation(Motion.move, value: phase)
    }
}

// MARK: - Memory is a mark on your own words

/// A message with the part FERB kept marked in it, the way a reader marks a line worth keeping.
public struct KeptText: View {
    public var before: String
    public var kept: String
    public var after: String
    /// The mark is drawn. Off, the words read as any others.
    public var marked: Bool

    public init(_ before: String, kept: String, _ after: String = "", marked: Bool = true) {
        self.before = before
        self.kept = kept
        self.after = after
        self.marked = marked
    }

    public var body: some View {
        var words = AttributedString(kept)
        if marked {
            words.backgroundColor = .white.opacity(0.26)   // a highlighter's mark; no underline, which would read as a link
        }
        return Text(AttributedString(before) + words + AttributedString(after))
            .ink(.body, color: .white)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The owner's bubble with a kept part marked in it, and under it the quiet word that says so.
public struct KeptBubble: View {
    public var before: String
    public var kept: String
    public var after: String
    public var marked: Bool
    /// The line under the bubble: what was kept, in FERB's words, when they differ from the owner's. Nil for "Kept".
    public var note: String?
    public var undone: Bool

    public init(_ before: String, kept: String, _ after: String = "", marked: Bool = true, note: String? = nil, undone: Bool = false) {
        self.before = before
        self.kept = kept
        self.after = after
        self.marked = marked
        self.note = note
        self.undone = undone
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: Space.xs) {
            KeptText(before, kept: kept, after, marked: marked && !undone)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .background(Lamp.blue, in: Radius.shape(Radius.surface))
            if marked {
                HStack(spacing: Space.s) {
                    Text(undone ? "Not kept" : (note ?? "Kept for next time")).ink(.caption, .faint)
                    if !undone { Button("Undo") {}.buttonStyle(.ferb(.quiet, compact: true)) }
                }
                .transition(.arrive)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 56)
        .animation(Motion.enter, value: marked)
        .animation(Motion.quick, value: undone)
    }
}

/// Under an answer that used something FERB remembers: the memory, named, so the owner sees it pay off and can
/// correct it on the spot.
public struct FromMemory: View {
    public var words: String
    public init(_ words: String) { self.words = words }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            (Text("Because you said ").foregroundColor(Tone.textFaint) + Text("“\(words)”").foregroundColor(Tone.textDim))
                .font(Ink.caption.font).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Change") {}.buttonStyle(.ferb(.quiet, compact: true))
        }
        .padding(.leading, Space.m)
    }
}

// MARK: - The closed notch at the size the news deserves

/// A small black surface grown out of the camera housing: enough for one question or one result, no more.
public struct Peek<Content: View>: View {
    public var width: CGFloat
    public var housing: CGSize
    @ViewBuilder public var content: Content

    public init(width: CGFloat = 360, housing: CGSize = CGSize(width: 185, height: 32), @ViewBuilder content: () -> Content) {
        self.width = width
        self.housing = housing
        self.content = content()
    }

    public var body: some View {
        content
            .padding(.horizontal, Space.l)
            .padding(.top, housing.height + Space.s)
            .padding(.bottom, Space.m)
            .frame(width: width, alignment: .leading)
            .background(.black, in: NotchShape(shoulder: 8, bottom: 20))
            .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
    }
}
