import SwiftUI

// Not from the lab (HAND-730, PHN-857, T-1367): Terminal on the phone. The list and one session's terminal are drawn
// as the lab draws Watch live (full screen on black, the title and × at the top, grey pills), with rows on FERB's dark
// fill; New terminal is the lab's white sheet. The terminal itself is the app's (xterm.js in a web view): here a page
// takes it as `screen`, so the pictures draw a still stand-in. Every word is a parameter (the app's catalog); the
// defaults are invented sample words for the gallery and the screenshots. The same on both phones (PHN-416).

/// A key cap as the strip draws it.
public struct KeyCap: Equatable, Sendable {
    public var label: String
    /// Drawn instead of the label (the keyboard key: the experiment's ⌨, a symbol that draws at every size).
    public var symbol: String?
    /// On: the sticky Ctrl armed, the Draft box open, the keyboard up.
    public var on: Bool
    /// Ctrl+C.
    public var danger: Bool
    public init(_ label: String, symbol: String? = nil, on: Bool = false, danger: Bool = false) {
        self.label = label
        self.symbol = symbol
        self.on = on
        self.danger = danger
    }
}

/// One session as the list draws it.
public struct TerminalRowData: Equatable, Sendable {
    /// The Mac's title ("claude · FERB").
    public var title: String
    /// Its folder and where it lives ("~/Desktop/FERB · VS Code").
    public var detail: String
    /// Its size, faint on the right ("120×40").
    public var value: String?
    public init(title: String, detail: String, value: String? = nil) {
        self.title = title
        self.detail = detail
        self.value = value
    }
}

/// Terminals opened before the hook (HAND-730): shown only when there are any.
public struct TerminalBanner: Equatable, Sendable {
    public var title: String
    public var text: String
    /// One line each: the tty, then what runs where ("claude --resume · ~/Desktop/FERB (VS Code)").
    public var rows: [(tty: String, line: String)]
    public init(title: String, text: String, rows: [(tty: String, line: String)]) {
        self.title = title
        self.text = text
        self.rows = rows
    }
    public static func == (a: TerminalBanner, b: TerminalBanner) -> Bool {
        a.title == b.title && a.text == b.text && a.rows.map(\.tty) == b.rows.map(\.tty) && a.rows.map(\.line) == b.rows.map(\.line)
    }
}

/// The terminal's own colours (the owner's experiment's index.html: its xterm theme's background and text), so the
/// page around the web view and the stand-in match what xterm.js draws.
public enum TerminalInk {
    public static let ground = Color(hex: 0x0B0E14)
    public static let text = Color(hex: 0xE6EDF3)
    public static let dim = Color(hex: 0x8B949E)
    /// Ctrl+C on the strip (FERB's red on black).
    public static let danger = Color(hex: 0xFF6B5E)
}

// MARK: The list

public struct TerminalListPage: View {
    var title: String
    var rows: [TerminalRowData]
    var banner: TerminalBanner?
    /// Said where the rows would be when there are none.
    var empty: String
    /// Said under the rows (the Mac's tabs show only once its switch is on), or nil.
    var note: String?
    var newTitle: String
    /// A line over the page (an error while it shows).
    var notice: String?
    var insets: PhoneInsets
    var onClose: (() -> Void)?
    var onRow: ((Int) -> Void)?
    var onMore: ((Int) -> Void)?
    var onNew: (() -> Void)?
    var onDismissBanner: (() -> Void)?

    public init(title: String = "Terminal", rows: [TerminalRowData] = TerminalSample.rows, banner: TerminalBanner? = TerminalSample.banner,
                empty: String = "No terminals are open. Start one here, or open a terminal on your Mac.", note: String? = nil,
                newTitle: String = "New terminal", notice: String? = nil, insets: PhoneInsets = .lab, onClose: (() -> Void)? = nil,
                onRow: ((Int) -> Void)? = nil, onMore: ((Int) -> Void)? = nil, onNew: (() -> Void)? = nil,
                onDismissBanner: (() -> Void)? = nil) {
        self.title = title
        self.rows = rows
        self.banner = banner
        self.empty = empty
        self.note = note
        self.newTitle = newTitle
        self.notice = notice
        self.insets = insets
        self.onClose = onClose
        self.onRow = onRow
        self.onMore = onMore
        self.onNew = onNew
        self.onDismissBanner = onDismissBanner
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                Text(title).type(22, .semibold, Ink.white).accessibilityAddTraits(.isHeader)
                Spacer()
                CloseButton(onClick: onClose)
            }
            .padding(.horizontal, 16)
            if let notice { TerminalNotice(text: notice).padding(.horizontal, 16).padding(.top, 12) }
            FitOrScroll {
                VStack(alignment: .leading, spacing: 12) {
                    if let banner { TerminalBannerView(banner: banner, onDismiss: onDismissBanner) }
                    if rows.isEmpty {
                        Text(empty).type(15.5, .medium, Ink.onDark).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8).padding(.top, 10)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                                if i > 0 { Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 14) }
                                TerminalRow(row: r, onClick: onRow.map { f in { f(i) } }, onMore: onMore.map { f in { f(i) } })
                            }
                        }
                        .padding(6)
                        .background(Ink.darkFill, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    }
                    if let note {
                        Text(note).type(14, .regular, Ink.onDark).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }
            Pill(title: newTitle, kind: .grey, symbol: "plus", height: 50, onClick: onNew)
                .padding(.horizontal, 16)
                .padding(.top, 8)
        }
        .padding(.top, insets.top + 8)
        .padding(.bottom, insets.bottom + 8)
        .background(Color.black)
        .ignoresSafeArea()
    }
}

/// One session: the terminal's mark, its title and where it is, its size, and a way to its actions.
public struct TerminalRow: View {
    let row: TerminalRowData
    var onClick: (() -> Void)?
    var onMore: (() -> Void)?
    public init(row: TerminalRowData, onClick: (() -> Void)? = nil, onMore: (() -> Void)? = nil) {
        self.row = row
        self.onClick = onClick
        self.onMore = onMore
    }
    public var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "apple.terminal").font(.system(size: 20)).foregroundStyle(Ink.white).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).type(16.5, .semibold, Ink.white).lineLimit(1)
                    Text(row.detail).type(14, .regular, Ink.onDark).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if let value = row.value { Text(value).font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundStyle(Ink.faint) }
            }
            .padding(.leading, 14)
            .padding(.vertical, 13)
            .pressable(onClick)
            .accessibilityElement(children: .combine)
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.onDark)
                .frame(width: 44, height: 44)
                .pressable(onMore, label: "More")
        }
        .padding(.trailing, 2)
    }
}

/// The terminals opened before the hook (HAND-730): what to do, the list, and × to put it away.
public struct TerminalBannerView: View {
    let banner: TerminalBanner
    var onDismiss: (() -> Void)?
    public init(banner: TerminalBanner, onDismiss: (() -> Void)? = nil) {
        self.banner = banner
        self.onDismiss = onDismiss
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(Ink.amber).frame(width: 9, height: 9).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(banner.title).type(16, .semibold, Ink.white).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.onDark)
                    .frame(width: 30, height: 30).background(Color.white.opacity(0.1), in: Circle())
                    .pressable(onDismiss, label: "Close")
            }
            Text(banner.text).type(14, .regular, Ink.onDark).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(banner.rows.enumerated()), id: \.offset) { _, r in
                    HStack(spacing: 8) {
                        Text(r.tty).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Ink.amber)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Ink.amber.opacity(0.16), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        Text(r.line).type(13.5, .regular, Ink.white).lineLimit(1).truncationMode(.middle)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 2)
        }
        .padding(16)
        .background(Ink.darkFill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// A line over a Terminal page: the lab's white card, as the app's notes.
public struct TerminalNotice: View {
    let text: String
    public init(text: String) { self.text = text }
    public var body: some View {
        Text(text).type(15, .regular, Ink.black).frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Ink.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: New terminal

/// New terminal (the owner's experiment's sheet): a folder on the Mac (a place, then into folders), an optional command
/// (empty by default; claude, codex and agy one tap away), Start.
public struct NewTerminalSheet<Field: View>: View {
    var title: String
    var folderLabel: String
    /// The places (Home, Desktop, Documents, Downloads) and which one the folder is in, if any.
    var places: [String]
    var place: Int?
    /// The folder as the Mac names it ("~/Desktop/FERB").
    var folder: String
    var upTitle: String
    var canGoUp: Bool
    var folders: [String]
    /// Said instead of the folders while they load, when there are none, or why they couldn't be read.
    var status: String?
    var commandLabel: String
    var commands: [String]
    var command: String?
    var startTitle: String
    var starting: Bool
    var problem: String?
    var insets: PhoneInsets
    var field: Field
    var onClose: (() -> Void)?
    var onPlace: ((Int) -> Void)?
    var onUp: (() -> Void)?
    var onFolder: ((Int) -> Void)?
    var onCommand: ((Int) -> Void)?
    var onStart: (() -> Void)?

    public init(title: String = "New terminal", folderLabel: String = "Folder on your Mac",
                places: [String] = ["Home", "Desktop", "Documents", "Downloads"], place: Int? = 1, folder: String = "~/Desktop",
                upTitle: String = "Up", canGoUp: Bool = true, folders: [String] = TerminalSample.folders, status: String? = nil,
                commandLabel: String = "Command (optional)", commands: [String] = ["claude", "codex", "agy"], command: String? = nil,
                startTitle: String = "Start terminal", starting: Bool = false, problem: String? = nil, insets: PhoneInsets = .lab,
                onClose: (() -> Void)? = nil, onPlace: ((Int) -> Void)? = nil, onUp: (() -> Void)? = nil,
                onFolder: ((Int) -> Void)? = nil, onCommand: ((Int) -> Void)? = nil, onStart: (() -> Void)? = nil,
                @ViewBuilder field: () -> Field) {
        self.title = title
        self.folderLabel = folderLabel
        self.places = places
        self.place = place
        self.folder = folder
        self.upTitle = upTitle
        self.canGoUp = canGoUp
        self.folders = folders
        self.status = status
        self.commandLabel = commandLabel
        self.commands = commands
        self.command = command
        self.startTitle = startTitle
        self.starting = starting
        self.problem = problem
        self.insets = insets
        self.field = field()
        self.onClose = onClose
        self.onPlace = onPlace
        self.onUp = onUp
        self.onFolder = onFolder
        self.onCommand = onCommand
        self.onStart = onStart
    }

    public var body: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: onClose) {
            SheetTitle(title, onClose: onClose)
            Text(folderLabel).type(15, .semibold, Ink.detail).padding(.top, 14).accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                ForEach(Array(places.enumerated()), id: \.offset) { i, p in
                    TermChip(title: p, on: place == i, onClick: onPlace.map { f in { f(i) } })
                }
            }
            .padding(.top, 8)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").font(.system(size: 16)).foregroundStyle(Ink.black)
                    Text(folder).font(.system(size: 14, weight: .medium, design: .monospaced)).foregroundStyle(Ink.black)
                        .lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 8)
                    if canGoUp {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold))
                            Text(upTitle).font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(Ink.black)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Ink.white, in: Capsule())
                        .pressable(onUp)
                    }
                }
                .padding(.horizontal, 14).frame(height: 48)
                Rectangle().fill(Ink.line).frame(height: 1)
                FitOrScroll {
                    VStack(spacing: 0) {
                        if let status {
                            Text(status).type(14.5, .regular, Ink.detail).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14).padding(.vertical, 12)
                        } else {
                            ForEach(Array(folders.enumerated()), id: \.offset) { i, name in
                                HStack(spacing: 10) {
                                    Image(systemName: "folder").font(.system(size: 16)).foregroundStyle(Ink.detail).frame(width: 22)
                                    Text(name).type(15.5, .regular, Ink.black).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.faint)
                                }
                                .padding(.horizontal, 14).frame(height: 42)
                                .pressable(onFolder.map { f in { f(i) } })
                            }
                        }
                    }
                }
                .frame(maxHeight: 210)
                .fixedSize(horizontal: false, vertical: true)
            }
            .background(Ink.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.top, 10)
            Text(commandLabel).type(15, .semibold, Ink.detail).padding(.top, 18).accessibilityAddTraits(.isHeader)
            field
                .padding(.horizontal, 14).frame(height: 48)
                .background(Ink.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.top, 8)
            HStack(spacing: 6) {
                ForEach(Array(commands.enumerated()), id: \.offset) { i, c in
                    TermChip(title: c, on: command == c, mono: true, onClick: onCommand.map { f in { f(i) } })
                }
            }
            .padding(.top, 8)
            if let problem {
                Text(problem).type(14, .medium, Ink.red).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            }
            Pill(title: startTitle, kind: .black, symbol: "apple.terminal", onClick: starting ? nil : onStart)
                .opacity(starting ? 0.6 : 1)
                .padding(.top, 16)
        }
    }
}

/// The command field as the pictures draw it (the app passes its own text field in its place).
public struct CommandFieldLook: View {
    let text: String
    let placeholder: String
    public init(text: String, placeholder: String) {
        self.text = text
        self.placeholder = placeholder
    }
    public var body: some View {
        Text(text.isEmpty ? placeholder : text)
            .font(.system(size: 15, design: text.isEmpty ? .default : .monospaced))
            .foregroundStyle(text.isEmpty ? Ink.faint : Ink.black)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small choice: a place, a command.
struct TermChip: View {
    let title: String
    let on: Bool
    var mono = false
    var onClick: (() -> Void)?
    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold, design: mono ? .monospaced : .default))
            .foregroundStyle(on ? Ink.white : Ink.black)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 12).frame(height: 34)
            .background(on ? Ink.black : Ink.fill, in: Capsule())
            .pressable(onClick)
            .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: One terminal

/// One session's terminal, full screen: a way back, its title and where it is, the fit, the text size and its actions
/// over the terminal; the quick keys and the Draft box under it, above the keyboard.
public struct TerminalPage<Screen: View, Draft: View>: View {
    var title: String
    /// Its folder and size ("~/Desktop/FERB · 57×42"), or that it is reconnecting.
    var detail: String
    var connected: Bool
    var fit: String
    var keys: [KeyCap]
    /// The strip scrolls sideways; the pictures draw it unscrolled (ImageRenderer leaves scroll views out).
    var scrolls: Bool
    var notice: String?
    var insets: PhoneInsets
    var showsDraft: Bool
    var screen: Screen
    var draft: Draft
    var onBack: (() -> Void)?
    var onFit: (() -> Void)?
    var onSmaller: (() -> Void)?
    var onBigger: (() -> Void)?
    var onMore: (() -> Void)?
    var onKey: ((Int) -> Void)?

    public init(title: String = "claude · FERB", detail: String = "~/Desktop/FERB · 53×38", connected: Bool = true, fit: String = "Auto Fit",
                keys: [KeyCap] = TerminalSample.keys, scrolls: Bool = true, notice: String? = nil, insets: PhoneInsets = .lab,
                showsDraft: Bool = false, onBack: (() -> Void)? = nil, onFit: (() -> Void)? = nil, onSmaller: (() -> Void)? = nil,
                onBigger: (() -> Void)? = nil, onMore: (() -> Void)? = nil, onKey: ((Int) -> Void)? = nil,
                @ViewBuilder screen: () -> Screen, @ViewBuilder draft: () -> Draft) {
        self.title = title
        self.detail = detail
        self.connected = connected
        self.fit = fit
        self.keys = keys
        self.scrolls = scrolls
        self.notice = notice
        self.insets = insets
        self.showsDraft = showsDraft
        self.screen = screen()
        self.draft = draft()
        self.onBack = onBack
        self.onFit = onFit
        self.onSmaller = onSmaller
        self.onBigger = onBigger
        self.onMore = onMore
        self.onKey = onKey
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.white)
                    .frame(width: 34, height: 44)
                    .pressable(onBack, label: "Back")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle().fill(connected ? Ink.white : Ink.amber).frame(width: 7, height: 7)
                        Text(title).type(15, .semibold, Ink.white).lineLimit(1)
                    }
                    Text(detail).font(.system(size: 11, weight: .regular, design: .monospaced)).foregroundStyle(Ink.onDark).lineLimit(1)
                        .truncationMode(.head)
                }
                .layoutPriority(1)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 2)
                Text(fit).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.white).lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Ink.darkFill, in: Capsule())
                    .pressable(onFit)
                RoundKey(label: "A−", onClick: onSmaller, spoken: "Smaller text")
                RoundKey(label: "A+", onClick: onBigger, spoken: "Larger text")
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.white)
                    .frame(width: 30, height: 32)
                    .pressable(onMore, label: "More")
            }
            .padding(.leading, 4).padding(.trailing, 10).padding(.bottom, 6)
            ZStack(alignment: .top) {
                screen.frame(maxWidth: .infinity, maxHeight: .infinity)
                if let notice { TerminalNotice(text: notice).padding(.horizontal, 12).padding(.top, 8) }
            }
            QuickKeys(keys: keys, scrolls: scrolls, onKey: onKey)
            if showsDraft { draft.padding(.horizontal, 10).padding(.bottom, 8) }
        }
        .padding(.top, insets.top)
        .padding(.bottom, insets.bottom)
        .background(TerminalInk.ground)
        .ignoresSafeArea()
    }
}

/// A–/A+.
private struct RoundKey: View {
    let label: String
    var onClick: (() -> Void)?
    let spoken: String
    var body: some View {
        Text(label).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Ink.white)
            .frame(width: 30, height: 30)
            .background(Ink.darkFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .pressable(onClick, label: spoken)
    }
}

/// The quick keys (the experiment's strip, in its order): caps on the dark fill, the armed ones white, Ctrl+C red.
public struct QuickKeys: View {
    let keys: [KeyCap]
    var scrolls = true
    var onKey: ((Int) -> Void)?
    public init(keys: [KeyCap], scrolls: Bool = true, onKey: ((Int) -> Void)? = nil) {
        self.keys = keys
        self.scrolls = scrolls
        self.onKey = onKey
    }
    public var body: some View {
        Group {
            if scrolls {
                ScrollView(.horizontal, showsIndicators: false) { row }
            } else {
                row.fixedSize(horizontal: true, vertical: false).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped()
            }
        }
        .frame(height: 48)
        .background(Color.black)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
    }
    private var row: some View {
        HStack(spacing: 6) {
            ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                Group {
                    if let symbol = k.symbol { Image(systemName: symbol).font(.system(size: 15, weight: .medium)) } else { Text(k.label) }
                }
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(k.on ? Ink.black : (k.danger ? TerminalInk.danger : Ink.white))
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 11).frame(height: 34)
                    .background(k.on ? Ink.white : Ink.darkFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .pressable(onKey.map { f in { f(i) } }, label: k.label)
                    .accessibilityAddTraits(k.on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
    }
}

/// The Draft box: a message written first and sent as one (a paste and Enter).
public struct TerminalDraft<Field: View>: View {
    var field: Field
    var empty: Bool
    var onSend: (() -> Void)?
    public init(empty: Bool, onSend: (() -> Void)? = nil, @ViewBuilder field: () -> Field) {
        self.field = field()
        self.empty = empty
        self.onSend = onSend
    }
    public var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            field
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(Ink.darkFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Image(systemName: empty ? "return" : "arrow.up").font(.system(size: 17, weight: .bold)).foregroundStyle(Ink.black)
                .frame(width: 44, height: 44).background(Ink.white, in: Circle())
                .pressable(onSend, label: "Send")
        }
        .padding(.top, 8)
    }
}

/// What the pictures draw in place of xterm.js: a few lines of an invented session in the experiment's colours.
public struct TerminalStandIn: View {
    var lines: [String]
    public init(lines: [String] = TerminalSample.screen) { self.lines = lines }
    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                Text(l).font(.system(size: 12, design: .monospaced)).foregroundStyle(TerminalInk.text).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TerminalInk.ground)
    }
}

// MARK: Sample (invented)

public enum TerminalSample {
    public static let rows = [
        TerminalRowData(title: "claude · FERB", detail: "~/Desktop/FERB · VS Code", value: "120×40"),
        TerminalRowData(title: "codex · garden-app", detail: "~/Projects/garden-app · from your phone", value: "53×38"),
        TerminalRowData(title: "Downloads (zsh)", detail: "~/Downloads · Terminal", value: "80×24"),
    ]
    public static let banner = TerminalBanner(
        title: "Reopen these to use them here",
        text: "They were open before Terminal sessions on your phone was turned on. Close and reopen each one, or type exec zsh in it.",
        rows: [(tty: "ttys002", line: "claude --resume · ~/Desktop/FERB (VS Code)"),
               (tty: "ttys005", line: "zsh · ~ (Terminal)")])
    public static let folders = ["FERB", "garden-app", "Invoices", "Screenshots"]
    public static let keys: [KeyCap] = ["⌨", "Esc", "⇧Tab", "Tab", "Ctrl+C", "↑", "↓", "←", "→", "Ctrl+O", "Ctrl", "Paste", "/", "@", "F2",
                                        "Ctrl+D", "Draft"].map { KeyCap($0, symbol: $0 == "⌨" ? "keyboard" : nil, danger: $0 == "Ctrl+C") }
    public static let screen = [
        "╭──────────────────────────────────────────╮",
        "│ ✻ Welcome to the garden-app session      │",
        "╰──────────────────────────────────────────╯",
        "",
        "> add a watering reminder to the plan",
        "",
        "⏺ I'll add the reminder to plan.md.",
        "  ⎿  Updated plan.md with 3 additions",
        "",
        "╭──────────────────────────────────────────╮",
        "│ >                                        │",
        "╰──────────────────────────────────────────╯",
        "  ⏵⏵ auto mode on (shift+tab to cycle)",
    ]
}
