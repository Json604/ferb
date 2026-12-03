import SwiftUI

// The conversation: what the owner said, what FERB said, the line that shows work, and the place to type.

// MARK: Bubbles

/// Where the owner's message is on its way to FERB.
public enum SendState: Equatable {
    /// Shown the instant Return is pressed, before FERB has it: the bubble is there at once, a little dim.
    case sending
    case sent
    /// Couldn't be sent. Says why underneath, with Try again.
    case failed(String)
}

/// The owner's message: compact, blue, on the right (APP-576).
public struct OwnerBubble: View {
    public var text: String
    public var state: SendState
    public var quote: String?

    public init(_ text: String, state: SendState = .sent, quote: String? = nil) {
        self.text = text
        self.state = state
        self.quote = quote
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: Space.xs) {
            VStack(alignment: .leading, spacing: 6) {
                if let quote {
                    Text(quote).ink(.caption, color: .white.opacity(0.75)).lineLimit(2)
                        .padding(.leading, Space.s)
                        .overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.5)).frame(width: 2) }
                }
                Text(text).ink(.body, color: .white).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .background(Lamp.blue, in: Radius.shape(Radius.surface))
            .opacity(state == .sending ? 0.6 : 1)
            if case .failed(let why) = state {
                HStack(spacing: Space.s) {
                    Text(why).ink(.caption, color: Lamp.redSoft)
                    Button("Try again") {}.buttonStyle(.ferb(.regular, compact: true))
                }
                .transition(.arrive)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 56)
        .animation(Motion.quick, value: state)
    }
}

/// FERB's message: neutral and frosted, on the left. Never empty (APP-768).
public struct FerbBubble<Content: View>: View {
    public var verified: Bool
    @ViewBuilder public var content: Content

    public init(verified: Bool = false, @ViewBuilder content: () -> Content) {
        self.verified = verified
        self.content = content()
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            VStack(alignment: .leading, spacing: Space.s) { content }
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .background(Tone.fill2, in: Radius.shape(Radius.surface))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 40)
    }
}

public extension FerbBubble where Content == AnyView {
    init(_ text: String, verified: Bool = false) {
        self.init(verified: verified) {
            AnyView(Text(text).ink(.body).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true))
        }
    }
}

/// FERB working out a reply: dots in a bubble, where the answer will be.
public struct TypingBubble: View {
    public init() {}
    public var body: some View {
        TypingDots()
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .background(Tone.fill2, in: Radius.shape(Radius.surface))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One grey line in the chat, outside any bubble: what FERB is doing, or a plain remark (APP-1153: one at a time).
public struct ChatLine: View {
    public var words: String
    public var working: Bool
    public init(_ words: String, working: Bool = false) {
        self.words = words
        self.working = working
    }
    public var body: some View {
        LiveLine(words, working: working, tone: .faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Space.xs)
    }
}

/// "Not done:" and "Couldn’t confirm:" (APP-977): the label small and bold amber, the reason in the dim ink.
public struct Caveat: View {
    public var label: String
    public var reason: String
    public init(_ label: String, _ reason: String) {
        self.label = label
        self.reason = reason
    }
    public var body: some View {
        (Text(label + " ").font(.system(size: 12, weight: .bold)).foregroundColor(Lamp.amber)
            + Text(reason).font(.system(size: 12)).foregroundColor(Tone.textDim))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The day a stretch of chat belongs to (APP-1155).
public struct DayMark: View {
    public var day: String
    public init(_ day: String) { self.day = day }
    public var body: some View {
        Text(day).ink(.caption, .faint).frame(maxWidth: .infinity).padding(.vertical, Space.xs)
    }
}

/// Back to the newest message, centred above the composer whenever the owner has scrolled up (APP-1148).
public struct JumpPill: View {
    public var words: String?
    @State private var hovered = false
    public init(_ words: String? = nil) { self.words = words }
    public var body: some View {
        HStack(spacing: 5) {
            if let words { Text(words).font(.system(size: 11, weight: .medium)) }
            Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(Tone.text)
        .padding(.horizontal, words == nil ? 0 : Space.m)
        .frame(minWidth: 26, minHeight: 26)
        .background(hovered ? Tone.ink4 : Tone.floating, in: Capsule())
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .ferbHover(pointing: true) { hovered = $0 }
        .animation(Motion.hover, value: hovered)
    }
}

// MARK: Composer

public enum ComposerState: Equatable {
    case empty
    case typed(String)
    /// FERB is working: the send button is Stop.
    case working
    /// Listening to the owner's voice, with the level it hears (0…1).
    case listening(Double)
    /// Getting the microphone ready.
    case readying
}

/// The one place to type (APP-572): a compact field that grows to four lines.
public struct Composer: View {
    public var state: ComposerState
    public var placeholder: String
    /// Files waiting to go with the message.
    public var chips: [String]

    public init(_ state: ComposerState = .empty, placeholder: String = "Ask anything…", chips: [String] = []) {
        self.state = state
        self.placeholder = placeholder
        self.chips = chips
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if !chips.isEmpty {
                HStack(spacing: 6) {
                    ForEach(chips, id: \.self) { FileChip($0, removable: true) }
                }
                .transition(.arrive)
            }
            HStack(alignment: .bottom, spacing: Space.s) {
                Group {
                    switch state {
                    case .empty, .working:
                        Text(placeholder).ink(.body, .faint)
                    case .typed(let text):
                        Text(text).ink(.body).fixedSize(horizontal: false, vertical: true)
                    case .readying:
                        LiveLine("Getting the microphone ready", tone: .faint)
                    case .listening(let level):
                        HStack(spacing: Space.s) {
                            VoiceBars(level)
                            Text("Listening").ink(.body, .dim)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .padding(.bottom, 2)
                trailing
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Tone.fill1, in: Radius.shape(Radius.surface))
        .animation(Motion.move, value: state)
    }

    @ViewBuilder private var trailing: some View {
        ZStack {
            switch state {
            case .typed:
                IconButton("arrow.up", label: "Send", filled: true, tint: Tone.text).transition(.swap)
            case .working:
                IconButton("stop.fill", label: "Stop", filled: true).transition(.swap)
            case .listening, .readying:
                IconButton("mic.fill", label: "Stop listening", filled: true, tint: Lamp.amber).transition(.swap)
            case .empty:
                IconButton("mic", label: "Hold right Command and Option to talk").transition(.swap)
            }
        }
        .animation(Motion.quick, value: state)
    }
}

/// The owner's voice as FERB hears it: five bars that follow the level. Shown only while listening.
public struct VoiceBars: View {
    public var level: Double
    public init(_ level: Double) { self.level = level }
    public var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { index in
                let shape = [0.45, 0.8, 1, 0.7, 0.4][index]
                Capsule().fill(Lamp.amber)
                    .frame(width: 2.5, height: 4 + 12 * level * shape)
            }
        }
        .frame(height: 16)
        .animation(Motion.quick, value: level)
        .accessibilityHidden(true)
    }
}

// MARK: Files and sites

/// A file as an object (APP-573): a click reveals it, Space looks at it, it can be dragged out.
public struct FileChip: View {
    public var name: String
    public var removable: Bool
    /// 0…1 while it is still arriving; nil when it is here.
    public var progress: Double?

    public init(_ name: String, removable: Bool = false, progress: Double? = nil) {
        self.name = name
        self.removable = removable
        self.progress = progress
    }

    private var symbol: String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext"
        case "png", "jpg", "jpeg", "heic": return "photo"
        case "csv", "xlsx", "numbers": return "tablecells"
        case "zip": return "doc.zipper"
        case "": return "folder"
        default: return "doc.text"
        }
    }

    public var body: some View {
        Hoverable(radius: Radius.control) { hovered in
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.textDim)
                Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(hovered ? .white : Tone.text).lineLimit(1).truncationMode(.middle)
                if removable {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                }
            }
            .padding(.horizontal, Space.s)
            .frame(minHeight: Metric.control)
            .overlay(alignment: .bottom) {
                if let progress { ProgressBar(progress, height: 2).padding(.horizontal, Space.s).padding(.bottom, 3) }
            }
        }
    }
}

/// The sites FERB used, as one site and "+N" in its own small box (APP-700, APP-753). One hover target.
public struct SitesChip: View {
    public var site: String
    public var more: Int
    public init(_ site: String, more: Int = 0) {
        self.site = site
        self.more = more
    }
    public var body: some View {
        Hoverable(radius: Radius.control) { hovered in
            HStack(spacing: 6) {
                Favicon(site, size: 14)
                Text(site).font(.system(size: 12, weight: .medium)).foregroundStyle(hovered ? .white : Tone.text).lineLimit(1)
                if more > 0 {
                    Text("+\(more)").font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(Tone.textDim)
                        .padding(.horizontal, 5).frame(minHeight: 16)
                        .background(Tone.fill2, in: Radius.shape(5))
                }
            }
            .padding(.horizontal, Space.s)
            .frame(minHeight: Metric.control)
        }
    }
}
