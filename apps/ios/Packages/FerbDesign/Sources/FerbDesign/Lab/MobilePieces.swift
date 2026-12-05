// The pieces the lab draws inside its phone screens, taken out of ~/Desktop/ferb-glass-lab
// Sources/FerbGlassLab/MobileScreens.swift (and Conversation.swift for TypingDots and the cart question's item) at
// 23a0fde (LabSource.commit), so the app can use them on their own: the bubbles, the task card, the progress card,
// the link picture, the pairing code and steps, the exact thing a question is about, the private code's boxes and
// keypad, a sheet's title. Each says which lab view it was; its drawing is that view's, numbers and all. Their data
// and callbacks are parameters (Android's names, kb PHN-509) whose defaults draw the lab's sample.

import SwiftUI
import UIKit

// MARK: The conversation (MobileScreens.swift ChatPage, Conversation.swift)

/// The owner's message (Phone.swift `PhoneOwnerBubble`): white, with its tail at the lower right, 60 points short of
/// the far side.
public struct OwnerBubble: View {
    let text: String
    /// The message this one quotes, inside the bubble above the words under its rule (phonechat.reply, kb APP-1146).
    /// The bubble also swipes to reply and lights up as a quoted message when the row says so (`bubbleReply`).
    var quote: QuoteShown? = nil
    /// Still on its way: the bubble and words dim, the quote keeps its colour (owner, 2026-11-28).
    var dim = false
    /// The words FERB kept from this message, marked in soft grey where he said them, as a reader marks a line (the
    /// redesign's PhoneKeptBubble, re.phone.memory "Marked"); only their first place.
    var mark: String? = nil
    public init(_ text: String, quote: QuoteShown? = nil, dim: Bool = false, mark: String? = nil) {
        self.text = text; self.quote = quote; self.dim = dim; self.mark = mark
    }
    private var words: AttributedString {
        var all = AttributedString(text)
        if let mark, !mark.isEmpty, let r = all.range(of: mark) { all[r].backgroundColor = Color(hex: 0xE2E2E2) }
        return all
    }
    public var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: PhoneRadius.inner, bottomLeadingRadius: PhoneRadius.inner,
                                           bottomTrailingRadius: PhoneRadius.tail, topTrailingRadius: PhoneRadius.inner, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            if let quote { SentQuote(quote) }
            Text(words).phone(.body, .black).lineSpacing(2).opacity(dim ? 0.7 : 1)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(Ink.white.opacity(dim ? 0.7 : 1), in: shape)
        .modifier(Quotable(shape: shape))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 60)
    }
}

/// One thing riding with a message he sent (APP-1189): its name and second line, and what it is; a picture's own small
/// picture from the Mac, else its soft shape.
public struct SentThing: Equatable {
    public let name: String
    public let detail: String
    public let picture: Bool
    public let video: Bool
    public let image: Data?
    public init(name: String, detail: String, picture: Bool = false, video: Bool = false, image: Data? = nil) {
        self.name = name
        self.detail = detail
        self.picture = picture
        self.video = video
        self.image = image
    }
}

/// His message with what he gave (the redesign's PhoneThingBubble, APP-1189): one white bubble 256 wide, his pictures
/// and videos a block (one alone 240 × 160, else squares two across), every other thing a grey tile the bubble's
/// width, then his words. Android: ChatList.kt `SentThingsBubble`.
public struct SentThingsBubble: View {
    let text: String
    let things: [SentThing]
    var pieces: [GivenPiece] = []
    var quote: QuoteShown? = nil
    /// A tap on a thing (by its place in `things`) or a piece (in `pieces`): the chat's viewer (the owner, 2026-12-05).
    var onThing: ((Int) -> Void)? = nil
    var onPiece: ((Int) -> Void)? = nil
    /// Each thing's and piece's mark (`viewerOrigin`), by its place: the viewer grows out of the one tapped.
    var thingOrigin: ((Int) -> String)? = nil
    var pieceOrigin: ((Int) -> String)? = nil
    public init(_ text: String, things: [SentThing], pieces: [GivenPiece] = [], quote: QuoteShown? = nil,
                onThing: ((Int) -> Void)? = nil, onPiece: ((Int) -> Void)? = nil,
                thingOrigin: ((Int) -> String)? = nil, pieceOrigin: ((Int) -> String)? = nil) {
        self.text = text
        self.things = things
        self.pieces = pieces
        self.quote = quote
        self.onThing = onThing
        self.onPiece = onPiece
        self.thingOrigin = thingOrigin
        self.pieceOrigin = pieceOrigin
    }

    public var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: PhoneRadius.inner, bottomLeadingRadius: PhoneRadius.inner,
                                           bottomTrailingRadius: PhoneRadius.tail, topTrailingRadius: PhoneRadius.inner, style: .continuous)
        let all = Array(things.enumerated())
        let pictures = all.filter { $0.element.picture || $0.element.video }
        let others = all.filter { !$0.element.picture && !$0.element.video }
        VStack(alignment: .trailing, spacing: 4) {
            VStack(alignment: .leading, spacing: 8) {
                if let quote { SentQuote(quote).padding(.horizontal, 6).padding(.top, 3) }
                if !pictures.isEmpty {
                    let alone = pictures.count == 1
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(alone ? 240 : 117), spacing: 6), count: alone ? 1 : 2),
                              alignment: .leading, spacing: 6) {
                        ForEach(pictures, id: \.offset) { i, p in
                            SentPicture(thing: p).frame(width: alone ? 240 : 117, height: alone ? 160 : 117)
                                .clipShape(PhoneRadius.shape(PhoneRadius.chip))
                                .viewerOrigin(thingOrigin?(i), radius: PhoneRadius.chip)
                                .pressable(onThing.map { o in { o(i) } }, label: p.name)
                        }
                    }
                }
                // an address or a paste before the documents, as the lab's "Several things" lists them
                ForEach(Array(pieces.enumerated()), id: \.offset) { i, p in
                    GivenPieceTile(piece: p).viewerOrigin(pieceOrigin?(i), radius: PhoneRadius.chip).pressable(onPiece.map { o in { o(i) } })
                }
                ForEach(others, id: \.offset) { i, o in
                    AttachmentChip(o.name, detail: o.detail, owner: true).viewerOrigin(thingOrigin?(i), radius: PhoneRadius.chip)
                        .pressable(onThing.map { t in { t(i) } }, label: o.name)
                }
                if !text.isEmpty {
                    Text(text).phone(.body, .black).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).padding(.bottom, 3)
                }
            }
            .padding(8)
            .frame(width: 256, alignment: .leading)
            .background(Ink.white, in: shape)
            .modifier(Quotable(shape: shape))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// A paste or an address he gave inside his words (e3 §10d `OwnerWords.given`, the redesign's re.given.phone and
/// re.phone.given): drawn as a tile in his message, its words taken out of the text under it.
public enum GivenPiece: Equatable, Sendable {
    /// A pasted address: its site's icon, the page's name and its site. `reading`: the page is still being read (the
    /// lab's grey square and bar); `first` nil shows the site alone, `second` "" nothing under it.
    case link(site: String, first: String?, second: String, reading: Bool)
    /// A long paste: its first words and "Pasted text · N lines".
    case paste(first: String, detail: String)
}

/// One paste or address as its tile (the redesign's PhoneThing on the paper's grey, 64 high, the bubble's width). In the
/// message box (`onRemove`) it is white with its × (re.phone.given's PhoneGivenTile): an address at most 250 wide, a paste
/// 220.
public struct GivenPieceTile: View {
    let piece: GivenPiece
    var onRemove: (() -> Void)?
    var removeLabel: String?
    public init(piece: GivenPiece, removeLabel: String? = nil, onRemove: (() -> Void)? = nil) {
        self.piece = piece
        self.removeLabel = removeLabel
        self.onRemove = onRemove
    }
    private var inBox: Bool { onRemove != nil }
    private var width: CGFloat? {
        guard inBox else { return nil }
        if case .paste = piece { return 220 }
        return nil
    }
    public var body: some View {
        Group {
            switch piece {
            case .link(let site, let first, let second, let reading):
                HStack(spacing: 10) {
                    if reading {
                        PhoneRadius.shape(9).fill(Color(hex: 0xE6E6E6)).frame(width: 34, height: 34)
                    } else {
                        Favicon(site, size: 34)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if reading { Capsule().fill(Color(hex: 0xE6E6E6)).frame(width: 130, height: 11).padding(.vertical, 3) }
                        if let first { Text(first).phone(.label, .black).lineLimit(1) }
                        if !second.isEmpty { Text(second).phone(.caption, PhoneTone.onPaperDim).lineLimit(1) }
                    }
                    if !inBox { Spacer(minLength: 0) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([first, second.isEmpty ? site : second].compactMap { $0 }.joined(separator: ", "))
            case .paste(let first, let detail):
                VStack(alignment: .leading, spacing: 3) {
                    Text(first).phone(.caption, .black).lineLimit(2)
                    Text(detail).phone(.caption, PhoneTone.onPaperDim)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: inBox ? (width ?? 250) : .infinity, minHeight: 64, maxHeight: 64, alignment: .leading)
        .fixedSize(horizontal: inBox, vertical: false)
        .background(inBox ? Color.white : PhoneTone.paperFill, in: PhoneRadius.shape(PhoneRadius.chip))
        .modifier(RemoveCross(onRemove: onRemove, label: removeLabel))
    }
}

/// The pictures FERB shows in its answer, under its words inside its bubble (e3 §10c `AnswerShown.pictures`, the
/// redesign's re.given.phone "In FERB’s answer"): each the bubble's width, 170 high, on a chip's corners. Only pictures
/// whose bytes are in hand; one that can't come is not drawn.
public struct AnswerPictures: View {
    let pictures: [(id: String, image: UIImage, name: String)]
    /// A tap on a picture (by its id): the chat's viewer (the owner, 2026-12-05).
    var onTap: ((String) -> Void)?
    public init(_ pictures: [(id: String, data: Data, name: String)], onTap: ((String) -> Void)? = nil) {
        self.pictures = pictures.compactMap { p in UIImage(data: p.data).map { (p.id, $0, p.name) } }
        self.onTap = onTap
    }
    public var body: some View {
        ForEach(pictures, id: \.id) { p in
            Color.clear.frame(maxWidth: .infinity).frame(height: 170)
                .overlay { Image(uiImage: p.image).resizable().scaledToFill() }
                .clipShape(PhoneRadius.shape(PhoneRadius.chip))
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel(p.name)
                .pressable(onTap.map { t in { t(p.id) } }, label: p.name)
        }
    }
}

/// A picture or a video in his message: its own small picture, else a soft shape; a video has its play mark.
private struct SentPicture: View {
    let thing: SentThing
    var body: some View {
        ZStack {
            PhoneTone.paperFill
            if let data = thing.image, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            }
            if thing.video {
                Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(.black.opacity(0.45), in: Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(thing.name)
    }
}

/// FERB's message (Phone.swift `PhoneFerbBubble`): FERB's dark surface, tail at the lower left, 50 points short of the
/// far side. `maxWidth` keeps a short line from running wide where a page asks for it (Home's line).
public struct FerbBubble: View {
    let text: String
    var maxWidth: CGFloat?
    @Environment(\.ferbSurface) private var surface
    public init(_ text: String, maxWidth: CGFloat? = nil) { self.text = text; self.maxWidth = maxWidth }
    public var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: PhoneRadius.inner, bottomLeadingRadius: PhoneRadius.tail,
                                           bottomTrailingRadius: PhoneRadius.inner, topTrailingRadius: PhoneRadius.inner, style: .continuous)
        Text(text).phone(.body, .white).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(surface, in: shape)
            .modifier(Quotable(shape: shape))
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 50)
    }
}

/// FERB writing (the redesign's `PhoneTyping`): three dots in FERB's bubble, rising one after another.
public struct TypingDots: View {
    public init() {}
    public var body: some View { PhoneTyping() }
}

/// One part of a task: its mark, its title and what it is doing.
public struct PlanPart: Equatable, Sendable {
    public var kind: MarkKind
    public var title: String
    public var detail: String?
    /// Not from the lab (kb PHN-733; FERB.app's CardRowView): the part's own answer in rich text, folded past 8 lines
    /// to 3 with "Show more"; the colour its plain words take; its lines under them ("Couldn't confirm", "Updated", "You
    /// chose"); whether it was updated; its key (where its fold is kept).
    public var rich: [RichBlock]? = nil
    public var tone: PartTone = .dim
    public var notes: [PartNote] = []
    public var updated = false
    public var key = ""
    /// The steps a waiting part waits on that no part answers (APP-895), each its own line under it.
    public var sub: [PlanPart] = []
    /// What the row shows now (FERB.app's RowDisplay: "failed", "wontRun", "stopped", "paused", "needsYou", ...): the
    /// slip's part draws its glyph and line by it (the redesign's PhonePart.State).
    public var display: String = ""
    public init(kind: MarkKind, title: String, detail: String? = nil, rich: [RichBlock]? = nil, tone: PartTone = .dim, notes: [PartNote] = [],
                updated: Bool = false, key: String = "", sub: [PlanPart] = [], display: String = "") {
        self.kind = kind; self.title = title; self.detail = detail
        self.rich = rich; self.tone = tone; self.notes = notes; self.updated = updated; self.key = key; self.sub = sub
        self.display = display
    }
}

/// The colour a part's words take (FERB.app's row content: red for a failure, amber when it needs you, the quieter
/// grey otherwise).
public enum PartTone: Sendable { case dim, red, amber, blue }

/// A line under a part's words: a label in its tone ("Couldn't confirm: ") and the words after it.
public struct PartNote: Equatable, Sendable {
    public var label: String?, text: String, tone: PartTone
    public init(label: String? = nil, text: String, tone: PartTone = .dim) { self.label = label; self.text = text; self.tone = tone }
}

extension PartTone {
    func color(_ onFerb: Bool) -> Color {
        let ink = CardInk(onFerb)
        switch self {
        case .dim: return ink.secondary
        case .red: return ink.red
        case .amber: return ink.amberText
        case .blue: return ink.link
        }
    }
}

/// ChatPage.task: the plan line and its count, the parts (a running one on a grey fill), and Watch live and Stop
/// while anything runs or asks (Conversation.swift's rule; the lab's still chat always runs).
public struct TaskCard: View {
    let headline: String
    let progress: String
    let parts: [PlanPart]
    var watchTitle = "Watch live"
    var stopTitle = "Stop"
    var onWatch: (() -> Void)?
    var onStop: (() -> Void)?
    /// Not from the lab (kb PHN-726): FERB.app's running status line, and once ended its footer and code's lines.
    var status: String? = nil
    var footer: String? = nil
    var footerLines: [String] = []
    /// Not from the lab (kb PHN-726): which parts show their own live picture (FERB.app's RowPreview), its picture once
    /// one came, and what a tap on it does.
    var watching: [Bool] = []
    var pictures: [UIImage?] = []
    var onPicture: ((Int) -> Void)? = nil
    @Environment(\.onFerb) private var onFerb

    public init(headline: String, progress: String, parts: [PlanPart], watchTitle: String = "Watch live", stopTitle: String = "Stop",
                onWatch: (() -> Void)? = nil, onStop: (() -> Void)? = nil, status: String? = nil, footer: String? = nil, footerLines: [String] = [],
                watching: [Bool] = [], pictures: [UIImage?] = [], onPicture: ((Int) -> Void)? = nil) {
        self.watching = watching
        self.pictures = pictures
        self.onPicture = onPicture
        self.status = status
        self.footer = footer
        self.footerLines = footerLines
        self.headline = headline
        self.progress = progress
        self.parts = parts
        self.watchTitle = watchTitle
        self.stopTitle = stopTitle
        self.onWatch = onWatch
        self.onStop = onStop
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(headline).phone(.note, CardInk(onFerb).secondary)
                Spacer()
                Text(progress).phone(.note, CardInk(onFerb).secondary).monospacedDigit()
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                part(p, watching: i < watching.count && watching[i], picture: i < pictures.count ? pictures[i] : nil, index: i)
                    .background(p.kind == .running ? CardInk(onFerb).fill : .clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            if let status {
                Text(status).phone(.note, CardInk(onFerb).secondary).lineLimit(1).padding(.horizontal, 10).padding(.top, 6)
            }
            if footer != nil || !footerLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    if let footer { Text(footer).phone(.label, CardInk(onFerb).primary) }
                    ForEach(footerLines, id: \.self) { Text($0).phone(.note, CardInk(onFerb).secondary) }
                }
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
            }
            if parts.contains(where: { $0.kind == .running || $0.kind == .asking }) {
                HStack(spacing: 8) {
                    Pill(title: watchTitle, kind: .grey, symbol: "eye", height: 46, onClick: onWatch)
                    Pill(title: stopTitle, kind: .black, symbol: "stop.fill", height: 46, onClick: onStop)
                }
                .padding(.top, 6).padding(.horizontal, 2)
            }
        }
        .padding(8)
        .background(CardInk(onFerb).card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func part(_ p: PlanPart, watching: Bool = false, picture: UIImage? = nil, index: Int = 0) -> some View {
        let (kind, title) = (p.kind, p.title)
        return HStack(alignment: .top, spacing: 12) {
            Mark(kind: kind)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(title).phone(kind == .waiting ? .body : .strong, kind == .waiting ? CardInk(onFerb).faint : CardInk(onFerb).primary)
                    if p.updated {
                        Text("UPDATED").font(.system(size: 10, weight: .bold)).tracking(0.5).foregroundStyle(.white)
                            .padding(.horizontal, 5).background(Color(hex: 0x1F6FEB), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                if let detail = p.detail { Text(detail).phone(.note, p.tone.color(onFerb)) }
                if let rich = p.rich {
                    // the part's own answer as FERB.app's row shows it: rich text, past 8 lines folded to 3
                    let look = RichLook(size: 14.5, ink: CardInk(onFerb).primary, dim: CardInk(onFerb).secondary, link: CardInk(onFerb).link, codeFill: CardInk(onFerb).fill)
                    RichWords(richText(rich, look), look: look,
                              key: p.key, fold: .row, more: "Show more", width: 250)
                }
                ForEach(Array(p.notes.enumerated()), id: \.offset) { _, n in
                    (Text(n.label ?? "").fontWeight(.semibold).foregroundColor(n.tone.color(onFerb)) + Text(n.text).foregroundColor(n.label == nil ? n.tone.color(onFerb) : CardInk(onFerb).secondary))
                        .font(.system(size: 13.5))
                }
            }
            Spacer(minLength: 0)
            if watching {
                // the row's own live picture (FERB.app's RowPreview: 22 points, the amber ring, no dot)
                Button { onPicture?(index) } label: {
                    Group { if let picture { Image(uiImage: picture).resizable().scaledToFill() } else { Ink.darkFill } }
                        .frame(width: 26, height: 26).clipShape(Circle())
                        .overlay(Circle().stroke(Ink.amber.opacity(0.65), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Live preview of \(title)")
            }
        }
        .padding(10)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Files (MobileScreens.swift PhoneFilesPage; the redesign's phonemore.files.transfers)

/// How a measured amount stands (Kit+PhoneMore.swift `BarLook`): it greys when paused and turns red when it failed, so
/// the state reads from across the room.
public enum BarLook: Sendable { case running, paused, failed, done }

/// Kit+PhoneMore.swift `PaperBar`: a measured amount on white (bytes, files). It glides to each new value and never jumps.
public struct PaperBar: View {
    let value: Double
    var look: BarLook
    var height: CGFloat
    public init(value: Double, look: BarLook = .running, height: CGFloat = 6) { self.value = value; self.look = look; self.height = height }
    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PhoneTone.paperLine)
                Capsule().fill(fill).frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(KitMotion.progress, value: value)
        .animation(KitMotion.quick, value: look)
        .accessibilityHidden(true)
    }
    private var fill: Color {
        switch look {
        case .running, .done: return PhoneTone.onPaper
        case .paused: return PhoneTone.chevron
        case .failed: return PhoneTone.red
        }
    }
}

/// A transfer's card (phonemore.files.transfers): what is going, how far in words on the right, the bar in its state's
/// look, the app's line under it and its buttons. `value` is the words on the right (the percentage by default).
public struct TransferCard<Actions: View>: View {
    /// Where the transfer is (Files.swift `TransferStage`): waiting for a better path is its own, never paused.
    public enum Stage: Sendable { case running, paused, failed, waitingPath, done }
    public struct Words: Sendable {
        public var paused: String, waiting: String, stopped: String
        public init(paused: String = "Paused", waiting: String = "Waiting", stopped: String = "Stopped") {
            self.paused = paused; self.waiting = waiting; self.stopped = stopped
        }
    }
    let title: String
    let fraction: Double
    var stage: Stage
    var count: String?
    var notes: [String]
    var problem: String?
    var name: String?
    var folder: Bool
    var words: Words
    var actions: Actions

    /// Files.swift `TransferCard`: the file's icon (or the black folder; once done the black tick disc) before its whole
    /// title; under the bar the amount in words and the state's word; the notes, a problem in red, then the buttons.
    public init(title: String, fraction: Double, stage: Stage = .running, count: String? = nil, notes: [String] = [], problem: String? = nil,
                name: String? = nil, folder: Bool = false, words: Words = Words(), @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.fraction = fraction
        self.stage = stage
        self.count = count
        self.notes = notes
        self.problem = problem
        self.name = name
        self.folder = folder
        self.words = words
        self.actions = actions()
    }

    private var look: BarLook {
        switch stage {
        case .running: return .running
        case .paused, .waitingPath: return .paused
        case .failed: return .failed
        case .done: return .done
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if stage == .done {
                    TaskMark(kind: TaskMark.Kind.done, size: 26).transition(.opacity)
                } else if folder {
                    PhoneFolderIcon()
                } else if let name {
                    FileIcon(name: name, width: 21).frame(width: 26, height: 26)
                }
                Text(title).phone(.strong, stage == .paused ? PhoneTone.onPaperDim : .black).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if stage != .done {
                VStack(alignment: .leading, spacing: 7) {
                    PaperBar(value: fraction, look: look)
                    HStack {
                        if let count { Text(count).phone(.caption, PhoneTone.onPaperDim).monospacedDigit().contentTransition(.numericText()) }
                        Spacer()
                        switch stage {
                        case .paused: Text(words.paused).font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.onPaperDim)
                        case .waitingPath: Text(words.waiting).phone(.caption, PhoneTone.onPaperDim)
                        case .failed: Text(words.stopped).phone(.caption, PhoneTone.red)
                        default: EmptyView()
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
            ForEach(notes, id: \.self) { Text($0).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true) }
            if let problem { Text(problem).phone(.note, PhoneTone.red).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) { actions }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
        .animation(KitMotion.quick, value: stage == .done)
    }
}

public extension TransferCard where Actions == EmptyView {
    init(title: String, fraction: Double, stage: Stage = .running, count: String? = nil, name: String? = nil) {
        self.init(title: title, fraction: fraction, stage: stage, count: count, name: name, actions: { EmptyView() })
    }
}

// MARK: The link (Kit+PhoneMore.swift LinkPicture, Kit+Phone.swift LinkPicture)

/// How the phone reaches the Mac, as the link picture draws it: `search` is not paired yet (the pairing pages);
/// `connecting` and `reaching` travel a light along the way (a loader, never an error, PHN-750); `offline` keeps the Mac
/// he paired, dimmed, with an amber mark (never the dashed "not paired yet" outline).
public enum LinkKind: Sendable { case direct, relay, ownRelay, connecting, offline, search, reaching }

/// The phone, the way between, and the Mac (the redesign's LinkPicture): the way is solid dots when direct, broken by a
/// cloud on the shared relay and a server on his own; while connecting one dot travels along it. The Mac's name and how
/// it is reached underneath.
public struct LinkPicture: View {
    @Environment(\.skyInk) private var ink
    @Environment(\.ferbSurface) private var surface
    public typealias Kind = LinkKind
    let kind: Kind
    var macName = "MacBook Pro"
    /// The words under the name when the app has its own (its own relay, a Mac it can't reach).
    var status: String?
    /// The name to show instead (\"Your Mac\" while not paired).
    var name: String?
    var onClick: (() -> Void)?
    /// Smaller, for a page whose cards need the room (the lab's `compact`: the Mac tab with its cards).
    var compact: Bool
    /// The Mac just said yes (the redesign's phone.codes, Matched): the way fills and the Mac's disc turns white with a
    /// green tick.
    var paired = false

    public init(kind: Kind, macName: String = "MacBook Pro", status: String? = nil, name: String? = nil, compact: Bool = false,
                paired: Bool = false, onClick: (() -> Void)? = nil) {
        self.paired = paired
        self.kind = kind
        self.compact = compact
        self.macName = macName
        self.status = status
        self.name = name
        self.onClick = onClick
    }

    private var dim: Color { ink.low.opacity(ink.low == .black ? 0.62 : 0.72) }
    private var moving: Bool { !paired && (kind == .connecting || kind == .reaching) }

    public var body: some View {
        VStack(spacing: compact ? 8 : 14) {
            HStack(spacing: 10) {
                Image(systemName: "iphone").font(.system(size: compact ? 17 : 22, weight: .medium)).foregroundStyle(.white)
                    .frame(width: compact ? 40 : 56, height: compact ? 40 : 56)
                    .background(surface, in: Circle())
                    .shadow(color: .white.opacity(ink.low == .black ? 0 : 0.10), radius: 10)
                way
                mac
            }
            .accessibilityHidden(true)
            VStack(spacing: 3) {
                Text(name ?? (!paired && (kind == .search || kind == .reaching) ? "Your Mac" : macName)).phone(compact ? .strong : .heading, ink.low)
                HStack(spacing: 7) {
                    if moving { Spin(size: 12, color: dim) }
                    Text(status ?? defaultStatus).phone(.label, dim).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
        .pressable(onClick)
    }

    private var defaultStatus: String {
        switch kind {
        case .search, .reaching: return "Not paired yet"
        case .relay: return "Through the shared relay"
        case .ownRelay: return "Through your own relay"
        case .connecting: return "Connecting to your Mac…"
        case .offline: return "Can’t reach your Mac"
        case .direct: return "Connected directly"
        }
    }

    private var macSize: CGFloat { compact ? 52 : 74 }
    private var dots: Int { compact ? 4 : 6 }

    @ViewBuilder private var mac: some View {
        if paired {
            Image(systemName: "laptopcomputer").font(.system(size: compact ? 20 : 28, weight: .medium)).foregroundStyle(.black)
                .frame(width: macSize, height: macSize)
                .background(Color.white, in: Circle())
                .overlay(alignment: .bottomTrailing) {
                    Tick(size: 12, color: .black).frame(width: 24, height: 24).background(Lamp.green, in: Circle()).offset(x: 2, y: 2)
                }
        } else {
            macDisc
        }
    }

    @ViewBuilder private var macDisc: some View {
        switch kind {
        case .search, .reaching:
            Image(systemName: "laptopcomputer").font(.system(size: compact ? 20 : 28, weight: .medium)).foregroundStyle(dim)
                .frame(width: macSize, height: macSize)
                .overlay(Circle().strokeBorder(dim, style: StrokeStyle(lineWidth: 1.5, dash: [4, 5])))
        case .offline:
            Image(systemName: "laptopcomputer").font(.system(size: compact ? 20 : 28, weight: .medium)).foregroundStyle(.black.opacity(0.45))
                .frame(width: macSize, height: macSize)
                .background(Color.white.opacity(0.55), in: Circle())
                .overlay(alignment: .topTrailing) {
                    Text("!").font(.system(size: 13, weight: .heavy)).foregroundStyle(.black)
                        .frame(width: 22, height: 22).background(PhoneTone.amber, in: Circle())
                        .overlay(Circle().stroke(surface, lineWidth: 2.5))
                }
        default:
            Image(systemName: "laptopcomputer").font(.system(size: compact ? 20 : 28, weight: .medium)).foregroundStyle(.black)
                .frame(width: macSize, height: macSize)
                .background(Color.white, in: Circle())
        }
    }

    @ViewBuilder private var way: some View {
        if paired { dotRow(6) } else { wayOf }
    }

    @ViewBuilder private var wayOf: some View {
        switch kind {
        case .relay, .ownRelay:
            HStack(spacing: 6) {
                dotRow(dots / 2)
                Image(systemName: kind == .relay ? "cloud.fill" : "server.rack")
                    .font(.system(size: compact ? 13 : 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: compact ? 30 : 36, height: compact ? 30 : 36).background(surface, in: Circle())
                dotRow(dots / 2)
            }
        case .connecting, .reaching:
            MotionClock { t in
                let lit = Int((t / 0.22).truncatingRemainder(dividingBy: Double(dots + 2))) - 1
                HStack(spacing: 7) {
                    ForEach(0..<dots, id: \.self) { index in
                        Circle().fill(ink.low.opacity(index == lit ? 1 : 0.35)).frame(width: 5, height: 5)
                    }
                }
            }
        case .offline, .search:
            HStack(spacing: 7) {
                ForEach(0..<dots, id: \.self) { _ in Circle().fill(ink.low.opacity(0.25)).frame(width: 5, height: 5) }
            }
        case .direct:
            dotRow(dots)
        }
    }

    private func dotRow(_ count: Int) -> some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { _ in Circle().fill(ink.low.opacity(0.85)).frame(width: 5, height: 5) }
        }
    }
}

// MARK: Pairing (Kit+Phone.swift PairingCode, PairStep, SmallAction)

/// The six digits both screens show, in three pairs, large in their own boxes. They are compared, never typed. On FERB's
/// dark surface (`onFerb`) the boxes are its quiet fill and the digits white.
public struct PairingCode: View {
    let code: String
    @Environment(\.onFerb) private var onFerb
    public init(_ code: String) { self.code = code }

    public var body: some View {
        let digits = Array(code.filter(\.isNumber))
        let pairs = stride(from: 0, to: digits.count, by: 2).map { String(digits[$0..<min($0 + 2, digits.count)]) }
        HStack(spacing: 10) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                Text(pair).font(.system(size: PhoneInk.greeting.size, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(onFerb ? Ink.white : Ink.black)
                    .frame(width: 84, height: 84)
                    .background(onFerb ? PhoneTone.ferbFill : PhoneTone.paperFill, in: PhoneRadius.shape(PhoneRadius.inner))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(digits.map(String.init).joined(separator: " ")))
    }
}

/// A numbered step on the pairing page.
public struct PairStep: View {
    let number: Int
    let text: String
    public init(_ number: Int, _ text: String) { self.number = number; self.text = text }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(PhoneInk.caption.font.weight(.bold)).foregroundStyle(.black)
                .frame(width: 26, height: 26).background(PhoneTone.paperFill, in: Circle())
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 8 }
            Text(text).phone(.body, .black).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A small action under a white card's main button (Kit+Phone.swift `SmallAction`): a symbol over its name. All of them
/// share one baseline.
public struct PairAction: View {
    let symbol: String
    let title: String
    var onClick: (() -> Void)?
    public init(symbol: String, title: String, onClick: (() -> Void)? = nil) { self.symbol = symbol; self.title = title; self.onClick = onClick }
    public var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(height: 22)
            Text(title).phone(.caption, PhoneTone.onPaperDim)
        }
        .foregroundStyle(.black)
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Rectangle())
        .pressable(onClick)
    }
}

// MARK: Questions

/// The exact thing a question is about, in a fixed-width face (GATE-513): on a sheet, on black.
public struct ExactCommand: View {
    let command: String
    public init(_ command: String) { self.command = command }
    public var body: some View {
        Text(command)
            .font(.system(size: 13, design: .monospaced)).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.black, in: PhoneRadius.shape(PhoneRadius.chip))
    }
}

/// The exact thing on black, with its price.
public struct ExactItem: View {
    let title: String
    let detail: String
    let value: String
    public init(title: String, detail: String, value: String) { self.title = title; self.detail = detail; self.value = value }
    public var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).phone(.strong, .white)
                Text(detail).phone(.note, Ink.onDark)
            }
            Spacer()
            Text(value).phone(.heading, .white)
        }
        .padding(15)
        .background(Ink.black, in: PhoneRadius.shape(PhoneRadius.chip))
        .accessibilityElement(children: .combine)
    }
}

/// What a Yes will ask for (Android's FingerprintNote): the phone's own unlock, with its symbol.
public struct BiometricNote: View {
    var text = "Yes asks for Face ID."
    var symbol = "faceid"
    @Environment(\.onFerb) private var onFerb
    public init(_ text: String = "Yes asks for Face ID.", symbol: String = "faceid") { self.text = text; self.symbol = symbol }
    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text)
        }
        .phone(.note, onFerb ? CardTint.asking.phoneInkDim : Ink.detail)
        .accessibilityElement(children: .combine)
    }
}

/// A private code's boxes: `filled` of them hold a dot and the next one is ringed with the caret. The digits themselves
/// are never drawn. In FERB's question box (`onFerb`) they are the card's white ink on quiet washes.
public struct SecretCodeBoxes: View {
    let filled: Int
    var length = 6
    @Environment(\.onFerb) private var onFerb
    public init(filled: Int, length: Int = 6) { self.filled = filled; self.length = length }
    public var body: some View {
        let ink: Color = onFerb ? .white : .black
        HStack(spacing: 8) {
            ForEach(0..<length, id: \.self) { i in
                ZStack {
                    PhoneRadius.shape(PhoneRadius.chip).fill(onFerb ? Color.white.opacity(i == filled ? 0.2 : 0.1) : (i == filled ? Ink.white : Ink.fill))
                        .overlay { if i == filled { PhoneRadius.shape(PhoneRadius.chip).strokeBorder(ink, lineWidth: 2) } }
                    if i < filled { Circle().fill(ink).frame(width: 11, height: 11) }
                    if i == filled { Rectangle().fill(ink).frame(width: 2, height: 22) }
                }
                .frame(height: 54)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(filled) of \(length)"))
    }
}

/// A private code's keypad: digits with their letters. On a sheet, white keys over iOS's grey; in FERB's question box
/// (`onFerb`), the card's white ink on quiet washes, so it belongs to the box (phonechat.question.private).
public struct SecretKeypad: View {
    var bottomInset: CGFloat = PhoneInsets.lab.bottom
    var onKey: ((String) -> Void)?
    @Environment(\.onFerb) private var onFerb
    private let keys: [(String, String)] = [("1", ""), ("2", "ABC"), ("3", "DEF"), ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
                                            ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"), ("", ""), ("0", ""), ("⌫", "")]

    public init(bottomInset: CGFloat = PhoneInsets.lab.bottom, onKey: ((String) -> Void)? = nil) {
        self.bottomInset = bottomInset
        self.onKey = onKey
    }

    public var body: some View {
        let ink: Color = onFerb ? .white : .black
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
            ForEach(keys.indices, id: \.self) { i in
                let key = keys[i]
                VStack(spacing: -2) {
                    if key.0 == "⌫" { Image(systemName: "delete.left").font(.system(size: 20)) }
                    else {
                        Text(key.0).font(.system(size: 25))
                        if !key.1.isEmpty {
                            Text(key.1).font(.system(size: 9, weight: .bold)).tracking(1.6)
                                .foregroundStyle(onFerb ? CardTint.asking.phoneInkDim : Ink.detail)
                        }
                    }
                }
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background {
                    if !key.0.isEmpty, key.0 != "⌫" {
                        PhoneRadius.shape(PhoneRadius.chip).fill(onFerb ? Color.white.opacity(0.12) : .white)
                    }
                }
                .pressable(key.0.isEmpty ? nil : onKey.map { f in { f(key.0) } }, label: key.0 == "⌫" ? "Delete" : nil)
            }
        }
        .padding(.horizontal, onFerb ? 0 : 6).padding(.top, onFerb ? 0 : 8).padding(.bottom, onFerb ? 0 : bottomInset + 10)
        .background(onFerb ? Color.clear : LabColors.keypad)
    }
}

/// A sheet's head (Phone.swift `PhoneSheet`'s title): the title, and a close button only where a page asks for one (the
/// redesign's sheets close by their grabber, a drag down or a tap on the dimmed page).
public struct SheetTitle: View {
    let title: String
    var onClose: (() -> Void)?
    var showsClose = false
    public init(_ title: String, showsClose: Bool = false, onClose: (() -> Void)? = nil) {
        self.title = title
        self.showsClose = showsClose
        self.onClose = onClose
    }
    public var body: some View {
        HStack(alignment: .top) {
            Text(title).phone(.title, .black).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Spacer()
            if showsClose { CloseButton(onClick: onClose) }
        }
        .padding(.bottom, 4)
    }
}
