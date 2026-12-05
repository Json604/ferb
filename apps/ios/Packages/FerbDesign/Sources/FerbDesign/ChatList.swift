import SwiftUI

// The chat as a list (kb PHN-627, PHN-628), Android's ChatList.kt: a day's start between days, the "new message" pill
// when the owner scrolled up, and a waiting look while the first page comes. Not from the lab.

/// A day's start in the chat (Kit+PhoneChat.swift `DayCapsule`, APP-1155): one small capsule, the same when it is a
/// divider in the list and when it sticks to the top while scrolling, so the two never look different.
public struct DayDivider: View {
    let text: String
    @Environment(\.ferbSurface) private var surface
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(PhoneInk.caption.font).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 12).frame(minHeight: 26)
            .background(surface.opacity(0.85), in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Over the chat's end when the owner scrolled up and something new arrived: a tap goes down to it.
public struct NewMessagePill: View {
    let text: String
    let onClick: () -> Void
    public init(_ text: String, onClick: @escaping () -> Void) { self.text = text; self.onClick = onClick }
    public var body: some View { JumpPill(text, label: text, onClick: onClick) }
}

/// The way back to the chat's latest messages whenever the owner is not at its end (Kit+PhoneChat.swift
/// `PhoneJumpPill`, APP-1148, kb PHN-662): centred over the composer, FERB's lifted black with a faint edge so it stands
/// apart from the messages under it; a down arrow, with `text` beside it when there is something to say ("New
/// message", the latest messages' day, "Today"), the arrow alone when he is in the same day scrolled up. `label` says
/// what a tap does (the arrow's name when alone).
public struct JumpPill: View {
    let text: String?
    let label: String
    let onClick: () -> Void
    public init(_ text: String?, label: String, onClick: @escaping () -> Void) { self.text = text; self.label = label; self.onClick = onClick }
    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down").font(.system(size: text == nil ? 16 : 13, weight: .bold))
            if let text { Text(text).phone(.label, Ink.white).lineLimit(1) }
        }
        .foregroundStyle(Ink.white)
        .padding(.horizontal, text == nil ? 0 : 16)
        .frame(minWidth: 44, minHeight: 40)
        .background(PhoneTone.ferbLifted, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .frame(minHeight: 44)
        .pressable(onClick, label: text.map { "\($0), \(label)" } ?? label)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// What the chat's jump control shows (kb PHN-662, PHN-698): see `of`.
public enum ChatJump: Equatable, Sendable {
    case none, newMessage, day, latest
    /// In the earlier days' chat: "Today" takes him back to today, from anywhere in it, its end too.
    case today

    /// In the earlier days' chat (`earlier`) always the way back to today, wherever he is in it, its end too (kb
    /// PHN-698). In today's: nothing at the end; "New message" when something arrived while he was away; the latest
    /// messages' day when the day he is looking at (`shownDay`, days since 1970) is before it (`endDay`); else the
    /// arrow alone.
    public static func of(atEnd: Bool, unseen: Bool, shownDay: Int?, endDay: Int?, earlier: Bool = false) -> ChatJump {
        if earlier { return .today }
        if atEnd { return .none }
        if unseen { return .newMessage }
        if let shownDay, let endDay, shownDay < endDay { return .day }
        return .latest
    }
}

/// The day he is looking at, held at the top of the chat while he scrolls through it (kb PHN-663): the same capsule as
/// the day's divider (DayCapsule), so the two never look different.
public struct StickyDay: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { DayDivider(text) }
}

/// How a status line reads (kb PHN-660, PHN-661; Android's StatusTone): `working`, something on its way that clears by
/// itself (the spinner after the words); `info`, a standing fact; `attention`, something that needs him on the Mac's
/// side (amber words and the amber lamp). None is something to tap: what has an action is a card.
public enum StatusTone: Sendable { case working, info, attention }

/// The app's one status line under the tabs (kb PHN-660; the redesign's StatusChip): small words on FERB's compact dark
/// capsule, the mark of its tone after them, so it reads as the app talking about itself, never as a message, an error
/// or a button, at every time of day. A long line wraps and the capsule becomes a rounded block.
public struct StatusLine: View {
    let text: String
    let tone: StatusTone
    public init(_ text: String, tone: StatusTone) { self.text = text; self.tone = tone }
    public var body: some View {
        StatusChip(text, mark: tone == .working ? .working : tone == .attention ? .attention : .info)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// While the first page of the chat comes from the Mac and nothing is stored yet (re.phone.opening): the chat's own
/// shape, bubbles in his white and FERB's dark, with the line and the spinner after its words; never a blank screen
/// and never anything that looks like an error (PHN-625, PHN-750, PHN-816).
public struct ChatWaiting: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        VStack(spacing: 12) {
            ChatShape(owner: true, width: 200, height: 44)
            ChatShape(owner: false, width: 268, height: 96)
            ChatShape(owner: true, width: 150, height: 44)
            ChatShape(owner: false, width: 230, height: 70)
            StatusChip(text, mark: .working).padding(.top, 6)
                .accessibilityAddTraits(.updatesFrequently)
        }
        .padding(16)
    }
}

/// A file waiting in the message box, or riding with a message he sent (kb PHN-690; the redesign's PhoneGivenTile, the
/// owner's choice of 2026-12-03 over PHN-772's chips): a white tile 64 points high (it is his): a picture its picture, a
/// document its kind with its name and `detail` (its size, or "On your Mac"); with `onRemove` its × at the corner takes it
/// out of the box, nothing was sent. Inside his white message (`owner`) it is the paper's grey, the full width.
/// Android: ChatList.kt `AttachmentChip`, the same.
public struct AttachmentChip: View {
    let name: String
    let detail: String
    let thumbnail: Image?
    let removeLabel: String?
    let onRemove: (() -> Void)?
    var owner = false
    /// A video's length ("0:42"): its poster frame is drawn 104 wide with the play disc and the length (re.phone.given).
    var length: String?

    public init(_ name: String, detail: String, thumbnail: Image? = nil, length: String? = nil, removeLabel: String? = nil, owner: Bool = false,
                onRemove: (() -> Void)? = nil) {
        self.name = name
        self.detail = detail
        self.thumbnail = thumbnail
        self.length = length
        self.removeLabel = removeLabel
        self.owner = owner
        self.onRemove = onRemove
    }

    public var body: some View {
        Group {
            if let thumbnail, let length {
                thumbnail.resizable().scaledToFill().frame(width: 104, height: 64)
                    .overlay { Color.black.opacity(0.2) }
                    .overlay {
                        Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white)
                            .frame(width: 28, height: 28).background(.black.opacity(0.45), in: Circle())
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Text(length).font(PhoneInk.caption.font).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: Capsule()).padding(5)
                    }
                    .clipShape(PhoneRadius.shape(PhoneRadius.chip))
            } else if let thumbnail {
                thumbnail.resizable().scaledToFill().frame(width: 64, height: 64)
                    .clipShape(PhoneRadius.shape(PhoneRadius.chip))
            } else {
                HStack(spacing: 12) {
                    // a document as its page with its kind (re.phone.given, PageGlyph; APP-1192 IC-G5)
                    PageGlyph(kind: (name as NSString).pathExtension, paper: owner ? .white : PhoneTone.paperFill)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).phone(.label, .black).lineLimit(1).truncationMode(.middle)
                        Text(detail).phone(.caption, PhoneTone.onPaperDim).monospacedDigit().lineLimit(1)
                    }
                    if owner { Spacer(minLength: 0) }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: owner ? .infinity : 240, minHeight: 64, maxHeight: 64, alignment: .leading)
                .fixedSize(horizontal: !owner, vertical: false)
                .background(owner ? PhoneTone.paperFill : .white, in: PhoneRadius.shape(PhoneRadius.chip))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail.isEmpty ? name : name + ", " + detail)
        .modifier(RemoveCross(onRemove: onRemove, label: removeLabel))
    }
}

/// A thing's × in the message box (the redesign's PhoneGivenTile `removable`): at its corner, 20 to see and 32 to hit;
/// the thing leaves the box, nothing was sent.
struct RemoveCross: ViewModifier {
    let onRemove: (() -> Void)?
    let label: String?
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if let onRemove {
                    ZStack {
                        Circle().fill(Color(hex: 0x3A3A3C)).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(.black, lineWidth: 2))
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    }
                    .frame(width: 32, height: 32).contentShape(Rectangle())
                    .offset(x: 8, y: -8)
                    .pressable(onRemove, label: label)
                }
            }
            // room for the × above the tile; the row keeps room for the last one's at its end (AttachmentRow)
            .padding(.top, onRemove != nil ? 8 : 0)
    }
}

/// The things in the message box (the redesign's PhoneGivenTray): one row above his words that runs past the edge and
/// fades there, never widening the page; it scrolls sideways. Drawn still (the pictures) it is the row clipped where the
/// box ends. Android: ChatList.kt `AttachmentRow`.
public struct AttachmentRow<Content: View>: View {
    let content: Content
    @Environment(\.stillMotion) private var still
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        // the tiles 10 apart, as the lab's tray; room at the end for the last tile's ×
        let row = HStack(alignment: .bottom, spacing: 10) { content }.padding(.trailing, 8)
        Group {
            if still != nil {
                row.fixedSize(horizontal: true, vertical: false).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped()
            } else {
                ScrollView(.horizontal, showsIndicators: false) { row }
            }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
    }
}

/// A small action beside status words (Kit+PhoneChat.swift `MiniPill`): Cancel, Remove, Try again. 32 points to see, 44
/// to hit; the way on is white.
public struct MiniPill: View {
    let title: String
    var primary: Bool
    var phase: ActionPhase
    var action: (() -> Void)?
    @Environment(\.ferbSurface) private var surface
    public init(_ title: String, primary: Bool = false, phase: ActionPhase = .idle, action: (() -> Void)? = nil) {
        self.title = title
        self.primary = primary
        self.phase = phase
        self.action = action
    }
    public var body: some View {
        let ink: Color = primary ? .black : .white
        ZStack {
            switch phase {
            case .idle: Text(title).transition(.opacity)
            case .working(let words): HStack(spacing: 6) { Text(words); Spin(size: 11, color: ink) }.transition(.opacity)
            case .done(let words): HStack(spacing: 5) { Tick(size: 11, color: ink); Text(words) }.transition(.opacity)
            case .failed(let words): Text(words).transition(.opacity)
            }
        }
        .font(PhoneInk.label.font)
        .foregroundStyle(ink)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(minHeight: 32)
        .background(primary ? Color.white : surface, in: Capsule())
        .frame(minHeight: PhoneMetric.hitTarget)
        .contentShape(Rectangle())
        .animation(KitMotion.quick, value: phase)
        .pressable(phase == .idle ? action : nil, label: title)
    }
}

/// A message he sent with files, as the chat shows it while it is held on the phone (kb PHN-691; the redesign's
/// PhoneGivenBubble): one white bubble at full colour, a document a tile each, the pictures in a row, his words under
/// them. While it simply goes nothing is said under it (the owner, 2026-12-05): each file still going carries its own
/// ring (`upload`; a tap stops it) and VoiceOver hears `going`. A problem says how it stands on FERB's small capsule
/// (`status`, red-soft when it failed: `bad`) with what he can do (`actions`: a label and its tap; the `quiet` ones,
/// Cancel and Remove, on FERB's grey, the way on in white). Android: Main.kt `WithFilesRow`.
public struct FilesMessage: View {
    /// Its files going to the Mac: how far each is (in `files`' order; nil: already there, no ring), the ring's words
    /// for VoiceOver for a share, and the stop with its label.
    public struct Upload {
        public var fractions: [Double?]
        public var words: (Double) -> String
        public var stopLabel: String
        public var stop: () -> Void
        public init(fractions: [Double?], words: @escaping (Double) -> String, stopLabel: String, stop: @escaping () -> Void) {
            self.fractions = fractions; self.words = words; self.stopLabel = stopLabel; self.stop = stop
        }
    }

    let files: [(name: String, detail: String, thumbnail: Image?)]
    let text: String
    let status: String?
    let bad: Bool
    let actions: [(String, () -> Void)]
    var quiet: Set<String>
    /// The message it quotes (kb APP-1146), drawn above it.
    var quote: QuoteShown? = nil
    var upload: Upload? = nil
    var going: String? = nil
    /// A tap on one of its files (by its place in `files`): the chat's viewer (the owner, 2026-12-05).
    var onFile: ((Int) -> Void)? = nil
    /// Each file's mark (`viewerOrigin`), by its place: the viewer grows out of the one tapped.
    var fileOrigin: ((Int) -> String)? = nil
    @Environment(\.ferbSurface) private var surface

    public init(files: [(name: String, detail: String, thumbnail: Image?)], text: String, status: String?, bad: Bool, actions: [(String, () -> Void)],
                quiet: Set<String> = [], quote: QuoteShown? = nil, upload: Upload? = nil, going: String? = nil,
                onFile: ((Int) -> Void)? = nil, fileOrigin: ((Int) -> String)? = nil) {
        self.onFile = onFile
        self.fileOrigin = fileOrigin
        self.quote = quote
        self.files = files
        self.text = text
        self.status = status
        self.bad = bad
        self.actions = actions
        self.quiet = quiet
        self.upload = upload
        self.going = going
    }

    /// The `i`th file's ring, when it is still going.
    @ViewBuilder private func ring(_ i: Int, picture: Bool) -> some View {
        if let upload, i < upload.fractions.count, let f = upload.fractions[i] {
            if picture {
                UploadRing(f, label: upload.words(f), stopLabel: upload.stopLabel, stop: upload.stop)
            } else {
                UploadRing(f, label: upload.words(f), stopLabel: upload.stopLabel, onPicture: false, stop: upload.stop)
                    .padding(.trailing, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
        }
    }

    private static func isPicture(_ name: String) -> Bool {
        ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp"].contains((name as NSString).pathExtension.lowercased())
    }

    public var body: some View {
        let shown = Array(files.prefix(4).enumerated())
        // a picture is drawn as one once its small picture is read; till then (or if it can't be) it is a page on its own
        // line like a document, its ring at the line's end clear of its name (Android: Main.kt WithFilesRow, the same)
        let pictures = shown.filter { Self.isPicture($0.element.name) && $0.element.thumbnail != nil }
        let documents = shown.filter { !(Self.isPicture($0.element.name) && $0.element.thumbnail != nil) }
        let shape = UnevenRoundedRectangle(topLeadingRadius: PhoneRadius.inner, bottomLeadingRadius: PhoneRadius.inner,
                                           bottomTrailingRadius: PhoneRadius.tail, topTrailingRadius: PhoneRadius.inner, style: .continuous)
        VStack(alignment: .trailing, spacing: 6) {
            VStack(alignment: .leading, spacing: 8) {
                // the quote inside the bubble above what goes with it (phonechat.reply)
                if let quote { SentQuote(quote).padding(.horizontal, 8).padding(.top, 3) }
                ForEach(documents, id: \.offset) { i, f in
                    AttachmentChip(f.name, detail: f.detail, owner: true).viewerOrigin(fileOrigin?(i), radius: PhoneRadius.chip)
                        .pressable(onFile.map { o in { o(i) } }, label: f.name)
                        .overlay { ring(i, picture: false) }
                }
                if !pictures.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(pictures, id: \.offset) { i, f in
                            AttachmentChip(f.name, detail: f.detail, thumbnail: f.thumbnail, owner: true).viewerOrigin(fileOrigin?(i), radius: PhoneRadius.chip)
                                .pressable(onFile.map { o in { o(i) } }, label: f.name)
                                .overlay { ring(i, picture: f.thumbnail != nil) }
                        }
                    }
                }
                if files.count > 4 { Text("+\(files.count - 4)").phone(.label, PhoneTone.onPaperDim).padding(.horizontal, 8) }
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(text).phone(.body, .black).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 4)
                }
            }
            .padding(8)
            .background(Ink.white, in: shape)
            .modifier(GoingValue(going: going))
            .frame(maxWidth: .infinity, alignment: .trailing)
            // a problem, as the lab's PhoneSendingBubble marks it: not sent in amber with its lamp, waiting plain
            // (re.phone.given, Files waiting / not sent)
            if let status {
                StatusChip(status, mark: bad ? .attention : .info)
                    .frame(maxWidth: 300, alignment: .trailing)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("sending-status")
            }
            if !actions.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, a in
                        VerbPill(a.0, look: quiet.contains(a.0) ? .quiet : .main, action: a.1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
    }
}

/// The way to earlier days (Kit+RPhoneGaps.swift `EarlierDays`; kb PHN-626, PHN-698, APP-806): an up arrow and `text`
/// ("Earlier messages") in the sky's ink on a faint capsule of FERB's surface, centred. On Home under the tabs, and at
/// the top of today's chat for VoiceOver (the others pull and hold there: `HoldPullMark`).
public struct EarlierLink: View {
    let text: String
    let onClick: (() -> Void)?
    @Environment(\.skyInk) private var ink
    @Environment(\.ferbSurface) private var surface
    public init(_ text: String, onClick: (() -> Void)?) { self.text = text; self.onClick = onClick }
    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold))
            Text(text).font(PhoneInk.label.font)
        }
        .foregroundStyle(ink.low)
        .padding(.horizontal, 16)
        .frame(minHeight: 40)
        .background(surface.opacity(0.35), in: Capsule())
        .pressable(onClick, label: text)
        .frame(maxWidth: .infinity)
    }
}

// MARK: The chat's list, shared (kb PHN-826)

/// Where the owner is in a following list (`FollowingList`): at its end (its last point in view: then it is followed),
/// something new arrived while he was scrolled up (`unseen`), and the row at the top of what he sees (`topKey`).
public struct ListScroll: Equatable, Sendable {
    public var atEnd = true
    public var unseen = false
    public var topKey: String?
    public init(atEnd: Bool = true, unseen: Bool = false, topKey: String? = nil) { self.atEnd = atEnd; self.unseen = unseen; self.topKey = topKey }
}

/// The list's last row as the follow rule reads it: its key (a new key is a new row), whether it is the owner's own
/// (`mine`: he sent it, so the list goes to it wherever he was), and its value (a reply that grows as it streams changes
/// it without a new key).
public struct ListEnd<Value: Equatable>: Equatable {
    public var key: String
    public var mine: Bool
    public var value: Value
    public init(key: String, mine: Bool, value: Value) { self.key = key; self.mine = mine; self.value = value }
}

/// The jump control a following list shows over its foot (`JumpPill`): its words (nil: the arrow alone), what a tap
/// does said for VoiceOver, and the tap (nil: to the list's end).
public struct ListJump {
    public var text: String?
    public var label: String
    public var action: (() -> Void)?
    public var id: String
    public init(text: String?, label: String, id: String = "chat-jump", action: (() -> Void)? = nil) {
        self.text = text; self.label = label; self.action = action; self.id = id
    }
}

/// A row to bring into view (a question's box), each new `n` once.
public struct ListReveal: Equatable, Sendable {
    public var id: String
    public var n: Int
    public init(id: String, n: Int) { self.id = id; self.n = n }
}

/// The main chat's list, shared by every conversation the phone shows (the chat, the temporary chat; kb PHN-628,
/// PHN-662, PHN-826): rows that rise in, opened at the end; followed while the owner is at the end (a new row, a reply
/// growing, his own message wherever he was); scrolled up, a new row brings `jump`'s "New message" and nothing moves; the
/// jump control whenever he is not at the end; the keyboard goes as he drags down; `toEnd` (a change) goes to the end
/// and `reveal` brings a row into view. `fade` dissolves rows under what sits above the list instead of cutting them at
/// its edge. `still` draws the rows' end without a scroll view (a still picture: the screenshots cannot draw one).
/// `pull`: a pull past the top held until its ring fills does what it says (`HoldPull`; today's chat: the earlier days).
public struct FollowingList<Value: Equatable, Rows: View, Over: View>: View {
    let end: ListEnd<Value>?
    let keys: [String]
    var spacing: CGFloat
    var padding: EdgeInsets
    var toEnd: Int
    var reveal: ListReveal?
    var fade: CGFloat
    var still: Bool
    /// Room at the end for what floats over the list's foot (an alert's toast, kb APP-1152): at the end the list goes
    /// with it, so the last rows rise above it as it comes and come back down as it goes.
    var room: CGFloat
    /// The hold pull at the top and its words (nil: the top is only the list's own edge).
    var pull: (state: HoldPullState, text: String, holding: String, letGo: String)?
    let jump: (ListScroll) -> ListJump?
    let over: (ListScroll) -> Over
    let rows: Rows
    @State private var scroll = ListScroll()
    static var endId: String { "list-end" }

    public init(end: ListEnd<Value>?, keys: [String], spacing: CGFloat = 12, padding: EdgeInsets, toEnd: Int = 0, reveal: ListReveal? = nil,
                fade: CGFloat = 0, still: Bool = false, room: CGFloat = 0, pull: (state: HoldPullState, text: String, holding: String, letGo: String)? = nil,
                jump: @escaping (ListScroll) -> ListJump?,
                @ViewBuilder over: @escaping (ListScroll) -> Over, @ViewBuilder rows: () -> Rows) {
        self.end = end
        self.keys = keys
        self.spacing = spacing
        self.padding = padding
        self.toEnd = toEnd
        self.reveal = reveal
        self.fade = fade
        self.still = still
        self.room = room
        self.pull = pull
        self.jump = jump
        self.over = over
        self.rows = rows()
    }

    public var body: some View {
        if still {
            // its own height (every row whole), its end at the bottom, what is above cut off (or dissolved)
            VStack(spacing: spacing) { rows }.padding(padding).padding(.bottom, room).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .bottom).clipped()
                .mask(ListFade(top: fade))
        } else {
            live
        }
    }

    private var live: some View {
        let shown = jump(scroll)
        return ScrollViewReader { reader in
            ZStack(alignment: .bottom) {
                // a pull past the top: its mark in the room the rows leave, just above the first row
                if let pull { HoldPullMark(pull.state, text: pull.text, holding: pull.holding, letGo: pull.letGo, rest: padding.top) }
                ScrollView {
                    LazyVStack(spacing: spacing) {
                        rows
                        // the room for what floats over the foot sits above the end, so the end in view shows it
                        if room > 0 { Color.clear.frame(height: room).accessibilityHidden(true) }
                        // the end of the list: in view means he is at the end, and it is followed (PHN-628)
                        Color.clear.frame(height: 1).id(Self.endId)
                            .onAppear { scroll.atEnd = true; scroll.unseen = false }
                            .onDisappear { scroll.atEnd = false }
                    }
                    .scrollTargetLayout()
                    .modifier(PullProbe(state: pull?.state))
                    .animation(FerbMotion.item.animation, value: keys)
                    .animation(FerbMotion.item.animation, value: room)
                    .padding(padding)
                }
                .scrollPosition(id: $scroll.topKey, anchor: .top)
                .modifier(StartsAtTopOpensAtEnd())
                .scrollDismissesKeyboard(.interactively)
                .mask(ListFade(top: fade))
                // follow the end while he is at it: a new row, a reply that grows as it streams, his own message always;
                // scrolled up, the jump control says something new arrived (PHN-628)
                .onChange(of: end, initial: true) { old, new in
                    guard let new else { return }
                    let newRow = old?.key != new.key
                    if scroll.atEnd || (newRow && new.mine) || old == nil {
                        if newRow { withAnimation(FerbMotion.item.animation) { reader.scrollTo(Self.endId, anchor: .bottom) } }
                        else { reader.scrollTo(Self.endId, anchor: .bottom) }
                    } else if newRow {
                        withAnimation(FerbMotion.item.animation) { scroll.unseen = true }
                    }
                }
                // the way back to the latest whenever he is not at the end (kb PHN-662)
                if let shown {
                    JumpPill(shown.text, label: shown.label) {
                        if let action = shown.action { action() } else { toEndNow(reader) }
                    }
                    .padding(.bottom, 10)
                    .transition(.motionItem)
                    .accessibilityIdentifier(shown.id)
                }
                over(scroll)
            }
            .animation(FerbMotion.item.animation, value: shown.map { "\($0.text ?? ""):\($0.label)" })
            .onChange(of: toEnd) { toEndNow(reader) }
            // the room at the end came or went (kb APP-1152): at the end, the list goes with it; scrolled up, nothing moves
            .onChange(of: room) { if scroll.atEnd { withAnimation(FerbMotion.item.animation) { reader.scrollTo(Self.endId, anchor: .bottom) } } }
            .onChange(of: reveal) { _, r in
                guard let r else { return }
                withAnimation(FerbMotion.item.animation) { reader.scrollTo(r.id, anchor: .center) }
            }
        }
    }

    private func toEndNow(_ reader: ScrollViewProxy) {
        scroll.unseen = false
        withAnimation(FerbMotion.item.animation) { reader.scrollTo(Self.endId, anchor: .bottom) }
    }
}

/// The mask that dissolves a list's rows over its top `top` points (nothing when 0).
struct ListFade: View {
    let top: CGFloat
    var body: some View {
        if top <= 0 {
            Color.black
        } else {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: top)
                Color.black
            }
        }
    }
}

/// The list's content tells a hold pull where its scroll view is, when there is one.
private struct PullProbe: ViewModifier {
    let state: HoldPullState?
    func body(content: Content) -> some View {
        if let state { content.holdPull(state) } else { content }
    }
}

/// A chat shorter than its screen starts at the top, as before the redesign (the owner, 2026-12-04: "why not just
/// normal like before", PHN-866); a longer one still opens at its end and keeps it in view as it grows. iOS 17 has only
/// the one anchor for both, and keeps the end.
private struct StartsAtTopOpensAtEnd: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content
                .defaultScrollAnchor(.top, for: .alignment)
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}
