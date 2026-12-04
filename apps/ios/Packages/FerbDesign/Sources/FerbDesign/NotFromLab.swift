import SwiftUI

// NOT FROM THE LAB. The glass lab (23a0fde) draws none of these; the app needs them, and Android built the same ones
// (design components/Pairing.kt QrFrame; app ui/Files.kt FolderView, Live.kt LivePage, Settings.kt SettingsSheet,
// Root.kt Message). Each is made only of the lab's own pieces and numbers (Card, CardRow, Divide, RowIcon, Opens,
// Pill, Sheet, SheetTitle, CloseButton, PhoneSwitch, FileIcon, FerbMark, the page margins) until the lab draws one.
// Their words are parameters: the app's strings live in the app, not here.

/// The QR scanner's frame (Android's QrFrame): a white card of 28 corners, an Ink.fill well of 24 corners holding the
/// camera's picture, corner marks, and a hint under it. The well clips the picture to its own rounded square, so a
/// picture of any size or aspect stays inside (kb PHN-618). With `live` (a camera picture under them) the corner
/// marks are white on a soft dark edge, readable on a dark room and on the Mac's white screen alike.
public struct QrFrame<Preview: View>: View {
    let hint: String
    let live: Bool
    let preview: Preview

    public init(hint: String, live: Bool = false, @ViewBuilder preview: () -> Preview) {
        self.hint = hint
        self.live = live
        self.preview = preview()
    }

    public var body: some View {
        Card(padding: 16) {
            ZStack {
                // the picture is laid over the well, never sizes it: a picture of its own size can't push the page
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Ink.fill)
                    .overlay { preview.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                Canvas { g, size in
                    let len = min(size.width, size.height) * 0.18
                    let r: CGFloat = 10
                    func corner(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat) {
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: y + dy * len))
                        p.addLine(to: CGPoint(x: x, y: y + dy * r))
                        p.addQuadCurve(to: CGPoint(x: x + dx * r, y: y), control: CGPoint(x: x, y: y))
                        p.addLine(to: CGPoint(x: x + dx * len, y: y))
                        if live {
                            g.stroke(p, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                            g.stroke(p, with: .color(Ink.white), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        } else {
                            g.stroke(p, with: .color(Ink.black), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        }
                    }
                    corner(0, 0, 1, 1)
                    corner(size.width, 0, -1, 1)
                    corner(0, size.height, 1, -1)
                    corner(size.width, size.height, -1, -1)
                }
                .padding(28)
                .accessibilityHidden(true)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            Text(hint).phone(.note, Ink.detail).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                .padding(.horizontal, 4).padding(.top, 12)
        }
    }
}

public extension QrFrame where Preview == EmptyView {
    init(hint: String) { self.init(hint: hint) { EmptyView() } }
}

/// One entry of a folder on the Mac.
public struct FolderEntry: Equatable, Sendable {
    public var name: String
    public var detail: String?
    public var isFolder: Bool
    /// A key place's entry: it shows its lock and opens only after a fresh Face ID (kb PHN-121).
    public var locked: Bool
    public init(name: String, detail: String? = nil, isFolder: Bool = false, locked: Bool = false) {
        self.name = name
        self.detail = detail
        self.isFolder = isFolder
        self.locked = locked
    }
}

/// An open folder on the Files page (Android's FolderView): its name with a way back, then its entries in one card
/// of the lab's rows (a folder's symbol or the file's icon, a lock for a key place).
public struct FolderList: View {
    @Environment(\.skyInk) private var ink
    let title: String
    let entries: [FolderEntry]
    var locked = false
    /// Shown instead of the card when the folder is empty.
    var emptyText: String?
    /// Shown under the card when the list was cut short.
    var footnote: String?
    var onBack: (() -> Void)?
    var onEntry: ((Int) -> Void)?

    public init(title: String, entries: [FolderEntry], locked: Bool = false, emptyText: String? = nil, footnote: String? = nil,
                onBack: (() -> Void)? = nil, onEntry: ((Int) -> Void)? = nil) {
        self.title = title
        self.entries = entries
        self.locked = locked
        self.emptyText = emptyText
        self.footnote = footnote
        self.onBack = onBack
        self.onEntry = onEntry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).foregroundStyle(ink.top)
                    .frame(width: 28, height: 36)
                    .pressable(onBack, label: "Back")
                Text(title).phone(.strong, ink.low).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if locked { Image(systemName: "lock.fill").font(.system(size: 14)).foregroundStyle(ink.low) }
            }
            .padding(.top, 14)
            if entries.isEmpty {
                if let emptyText { Text(emptyText).phone(.body, ink.low).padding(.leading, 8).padding(.top, 8) }
            } else {
                Card {
                    ForEach(Array(entries.enumerated()), id: \.offset) { i, e in
                        if i > 0 { Divide() }
                        CardRow(title: e.name, detail: e.detail, onClick: onEntry.map { f in { f(i) } }) {
                            if e.isFolder { RowIcon(symbol: "folder") } else { FileIcon(name: e.name, width: 26) }
                        } trailing: {
                            if e.locked { Image(systemName: "lock.fill").font(.system(size: 15)).foregroundStyle(Ink.faint) } else { Opens() }
                        }
                    }
                }
                .padding(.top, 4)
            }
            if let footnote { Text(footnote).phone(.note, ink.low).padding(.leading, 8).padding(.top, 10) }
        }
    }
}

/// Watch live (the redesign's phonemore.live, FullScreen.swift `livePage`): the task's window on the Mac on black, the
/// title at the phone's title size with its close button, the picture in a 16:10 well in the middle of the page, FERB's
/// running mark and line under it, and at the foot Close and Stop. Waiting shows the spinner after its words; every
/// ending shows its own calm symbol over the same well, and its way on: Watch again (Unlock when the phone must be
/// unlocked) and Close, never Stop.
public struct LivePage: View {
    var title: String
    var frame: Image?
    var placeholder: String?
    var line: String?
    var closeTitle: String
    var stopTitle: String
    var insets: PhoneInsets
    var onClose: (() -> Void)?
    var onStop: (() -> Void)?
    /// The app's screenshot shield around the frame (kb PHN-811, by the owner's switch); nil draws it plainly (the default).
    var shieldFrame: ((AnyView) -> AnyView)?
    /// The placeholder is the wait for the first picture (the spinner after it).
    var waiting: Bool
    /// Stop was pressed: it says so with the spinner until the task stopped.
    var stopping: Bool
    /// The Mac confirmed the stop.
    var stopped: Bool
    var words: StopWords
    /// It ended: the placeholder says why, under `endSymbol`; the foot offers `again` (Watch again, or Unlock) and Close.
    var ended: Bool
    var endSymbol: String?
    var again: (title: String, symbol: String)?
    var onAgain: (() -> Void)?
    /// Stop asks first, on the page itself (phonemore.live: the same words as the task's short view).
    @State private var asking: Bool

    public init(title: String = "Watch live", frame: Image? = nil, placeholder: String? = nil, line: String? = nil,
                closeTitle: String, stopTitle: String = "Stop", insets: PhoneInsets = .lab,
                onClose: (() -> Void)? = nil, onStop: (() -> Void)? = nil, shieldFrame: ((AnyView) -> AnyView)? = nil,
                waiting: Bool = false, stopping: Bool = false, stopped: Bool = false, asking: Bool = false, words: StopWords = StopWords(),
                ended: Bool = false, endSymbol: String? = nil, again: (title: String, symbol: String)? = nil, onAgain: (() -> Void)? = nil) {
        self.waiting = waiting
        self.stopping = stopping
        self.stopped = stopped
        self.words = words
        _asking = State(initialValue: asking)
        self.title = title
        self.frame = frame
        self.placeholder = placeholder
        self.line = line
        self.closeTitle = closeTitle
        self.stopTitle = stopTitle
        self.insets = insets
        self.onClose = onClose
        self.onStop = onStop
        self.shieldFrame = shieldFrame
        self.ended = ended
        self.endSymbol = endSymbol
        self.again = again
        self.onAgain = onAgain
    }

    public var body: some View {
        VStack(spacing: 0) {
            DarkHead(title, onClose: onClose)
            Spacer()
            ZStack {
                PhoneRadius.shape(PhoneRadius.inner).fill(DarkWell.fill)
                if let frame, !ended {
                    let picture = frame.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    Group { if let shieldFrame { shieldFrame(AnyView(picture)) } else { picture } }
                        .clipShape(PhoneRadius.shape(PhoneRadius.inner))
                        .transition(.opacity)
                } else if let placeholder {
                    WellWords(placeholder, spinner: waiting && !ended, symbol: ended ? endSymbol : nil)
                }
            }
            .aspectRatio(16 / 10, contentMode: .fit)
            .animation(KitMotion.move, value: frame == nil)
            .padding(.horizontal, 12)
            if !ended, let line, !line.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    TaskMark(kind: TaskMark.Kind.running, size: 22).padding(.top, 1)
                    Text(line).phone(.body, .white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24).padding(.top, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer()
            // Stop: soft red words on a deep red wash, so on the dark page it reads as a warning, not a light; it asks
            // first, then says it is at work, then that it stopped
            VStack(spacing: 10) {
                if ended {
                    if let again { PhonePill(again.title, symbol: again.symbol, look: .white, height: 48, action: onAgain) }
                    DarkPill(closeTitle, action: onClose)
                } else if stopped {
                    PhonePill(words.yes, look: .redOnFerb, phase: .done(words.stopped), height: 48)
                } else if stopping {
                    PhonePill(words.yes, look: .redOnFerb, phase: .working(words.stopping), height: 48)
                } else if asking {
                    Text(words.ask).phone(.body, .white).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                    HStack(spacing: 8) {
                        DarkPill(words.keep) { asking = false }
                        PhonePill(words.yes, symbol: "stop.fill", look: .redOnFerb, height: 48, action: onStop.map { f in { asking = false; f() } })
                    }
                } else {
                    HStack(spacing: 8) {
                        DarkPill(closeTitle, action: onClose)
                        PhonePill(stopTitle, symbol: "stop.fill", look: .redOnFerb, height: 48, action: onStop.map { _ in { asking = true } })
                    }
                }
            }
            .animation(KitMotion.move, value: asking)
            .sensoryFeedback(.warning, trigger: asking) { _, new in new }
            .padding(.horizontal, 20).padding(.bottom, 12)
        }
        .padding(.top, insets.top)
        .padding(.bottom, insets.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black)
        .ignoresSafeArea()
    }
}

/// One of FERB's settings on the phone (Android's SettingsSheet rows): a switch, a list shown as it is, or a value that
/// opens.
public enum SettingRow {
    case toggle(title: String, symbol: String, on: Bool, onChange: ((Bool) -> Void)?)
    case list(title: String, symbol: String, detail: String)
    case value(title: String, value: String?, onClick: (() -> Void)?)
}

/// FERB's settings from the Mac page (Android's SettingsSheet): ProfileSheet's layout, the rows reaching the sheet's
/// edges, an optional second group under its heading, and a note.
public struct SettingsSheet: View {
    let title: String
    let rows: [SettingRow]
    var groupTitle: String?
    var groupRows: [SettingRow]
    var note: String?
    /// Shown instead of the rows while they load.
    var loading: String?
    var insets: PhoneInsets
    var onClose: (() -> Void)?

    public init(title: String, rows: [SettingRow], groupTitle: String? = nil, groupRows: [SettingRow] = [], note: String? = nil,
                loading: String? = nil, insets: PhoneInsets = .lab, onClose: (() -> Void)? = nil) {
        self.title = title
        self.rows = rows
        self.groupTitle = groupTitle
        self.groupRows = groupRows
        self.note = note
        self.loading = loading
        self.insets = insets
        self.onClose = onClose
    }

    public var body: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: onClose) {
            SheetTitle(title, onClose: onClose)
            if let loading {
                PaperLoading(loading, rows: 4).padding(.top, 10)
            } else {
                FitOrScroll {
                    VStack(spacing: 0) {
                        lines(rows)
                        if !groupRows.isEmpty {
                            if let groupTitle {
                                Text(groupTitle).phone(.strong, Ink.detail).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14).padding(.top, 18).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                            }
                            lines(groupRows)
                        }
                    }
                }
                .frame(maxHeight: 560)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, -14)
                .padding(.top, 8)
            }
            if let note { Text(note).phone(.note, Ink.detail).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
        }
    }

    @ViewBuilder private func lines(_ list: [SettingRow]) -> some View {
        ForEach(Array(list.enumerated()), id: \.offset) { i, row in
            if i > 0 { Divide() }
            switch row {
            case let .toggle(title, symbol, on, onChange):
                CardRow(title: title) { RowIcon(symbol: symbol) } trailing: { PhoneSwitch(on: on, onChange: onChange, label: title) }
            case let .list(title, symbol, detail):
                CardRow(title: title, detail: detail) { RowIcon(symbol: symbol) }
            case let .value(title, value, onClick):
                CardRow(title: title, onClick: onClick) { EmptyView() } trailing: { Opens(value: value) }
            }
        }
    }
}

/// UnlockPage's layout for the app's other plain messages before anything of FERB's shows (Android's Message): the
/// mark, a title, and a card with the words and one button.
/// A page that says something before the app (the redesign's phone.gates and phone.removed): the mark (its dot red when
/// FERB couldn't start) and the title in one place on the sky, whatever the card says; the white card with the words,
/// the way on (its own progress while it works) and, where there is one, a second way on.
public struct MessagePage: View {
    let title: String
    let text: String
    let action: String
    var insets: PhoneInsets
    /// A second way on under the action (the removed page's "Use another account", kb PHN-842).
    var other: AnyView?
    var onAction: (() -> Void)?
    var phase: ActionPhase
    var dot: Color?
    var symbol: String?
    /// The way on fades while the second way works (the removed page's Pair again while signing out).
    var actionUnavailable: Bool

    public init(title: String, text: String, action: String, insets: PhoneInsets = .lab, other: AnyView? = nil,
                onAction: (() -> Void)? = nil, phase: ActionPhase = .idle, dot: Color? = nil, symbol: String? = nil,
                actionUnavailable: Bool = false) {
        self.actionUnavailable = actionUnavailable
        self.title = title
        self.text = text
        self.action = action
        self.insets = insets
        self.other = other
        self.onAction = onAction
        self.phase = phase
        self.dot = dot
        self.symbol = symbol
    }

    public var body: some View {
        GatePage(insets: insets) {
            SkyHero(title, dot: dot)
        } card: {
            Text(text).phone(.body, PhoneTone.onPaperDim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            PhonePill(action, symbol: symbol, phase: phase, action: onAction)
                .unavailable(actionUnavailable)
            if let other { other }
        }
    }
}
