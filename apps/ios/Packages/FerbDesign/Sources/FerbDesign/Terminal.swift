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

/// What a screen reader says for the marks that carry no words (the app passes its catalog's, Android's names:
/// terminal_back, terminal_more, terminal_smaller, terminal_larger, terminal_send); the defaults are the sample's.
public struct TerminalSpoken: Equatable, Sendable {
    public var back: String
    public var more: String
    public var smaller: String
    public var larger: String
    public var send: String
    public init(back: String = "Back", more: String = "More", smaller: String = "Smaller text", larger: String = "Larger text",
                send: String = "Send") {
        self.back = back
        self.more = more
        self.smaller = smaller
        self.larger = larger
        self.send = send
    }
}

/// The terminal's colours: FERB's black ground (as Watch live's page and Android's), the experiment's text, so the page
/// around the web view and the stand-in match what xterm.js draws (Resources/terminal/index.html has the same).
public enum TerminalInk {
    public static let ground = Color.black
    public static let text = Color(hex: 0xE6EDF3)
    public static let dim = Color(hex: 0x8B949E)
    /// Ctrl+C on the strip, Close terminal in the menu (FERB's red on black).
    public static let danger = Color(hex: 0xFF6B5E)
    /// The lines between the bar, the terminal and the strip (FERB's line on black).
    public static let line = Color.white.opacity(0.12)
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
    /// Said with the turning mark over the rows while the list comes again ("Reconnecting…"), or nil.
    var waiting: String?
    var newTitle: String
    /// A line over the page (an error while it shows); a tap puts it away.
    var notice: String?
    /// The list's first answer is on its way ("Opening…" in `waiting`): no rows or empty words yet, New terminal dimmed.
    var opening: Bool
    var insets: PhoneInsets
    var spoken: TerminalSpoken
    var onClose: (() -> Void)?
    var onRow: ((Int) -> Void)?
    var onMore: ((Int) -> Void)?
    var onNew: (() -> Void)?
    var onDismissBanner: (() -> Void)?
    var onNotice: (() -> Void)?

    public init(title: String = "Terminal", rows: [TerminalRowData] = TerminalSample.rows, banner: TerminalBanner? = TerminalSample.banner,
                empty: String = "No terminals are open. Start one here, or open a terminal on your Mac.", note: String? = nil,
                waiting: String? = nil, newTitle: String = "New terminal", notice: String? = nil, opening: Bool = false, insets: PhoneInsets = .lab,
                spoken: TerminalSpoken = TerminalSpoken(), onClose: (() -> Void)? = nil,
                onRow: ((Int) -> Void)? = nil, onMore: ((Int) -> Void)? = nil, onNew: (() -> Void)? = nil,
                onDismissBanner: (() -> Void)? = nil, onNotice: (() -> Void)? = nil) {
        self.title = title
        self.rows = rows
        self.banner = banner
        self.empty = empty
        self.note = note
        self.waiting = waiting
        self.newTitle = newTitle
        self.notice = notice
        self.opening = opening
        self.insets = insets
        self.spoken = spoken
        self.onClose = onClose
        self.onRow = onRow
        self.onMore = onMore
        self.onNew = onNew
        self.onDismissBanner = onDismissBanner
        self.onNotice = onNotice
    }

    public var body: some View {
        VStack(spacing: 0) {
            // the dark page's title at the phone's size, with its ×, as Watch live's (phonemore.terminal.list)
            DarkHead(title, onClose: onClose)
            FitOrScroll {
                VStack(alignment: .leading, spacing: 12) {
                    if let waiting { TerminalWaiting(text: waiting) }
                    if let banner { TerminalBannerView(banner: banner, onDismiss: onDismissBanner) }
                    // the list's first answer still coming: "Opening…" alone, no rows yet
                    if opening {
                        EmptyView()
                    } else if rows.isEmpty {
                        Text(empty).phone(.body, Ink.onDark).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8).padding(.top, 10)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                                if i > 0 { Rectangle().fill(TerminalInk.line).frame(height: 1).padding(.horizontal, 14) }
                                TerminalRow(row: r, moreLabel: spoken.more, onClick: onRow.map { f in { f(i) } }, onMore: onMore.map { f in { f(i) } })
                            }
                        }
                        .padding(6)
                        .background(Ink.darkFill, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                        // while the list comes again its rows step back (phonemore.terminal.list, Reconnecting)
                        .opacity(waiting != nil ? 0.55 : 1)
                        .animation(KitMotion.quick, value: waiting != nil)
                    }
                    if let note {
                        Text(note).phone(.note, Ink.onDark).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8)
                    }
                }
                .padding(.horizontal, 14).padding(.top, 16)
            }
            // the lab's grey pill, as Watch live's; dimmed while the list opens
            PhonePill(newTitle, symbol: "plus", look: .grey, height: 50, action: opening ? nil : onNew)
                .opacity(opening ? 0.45 : 1)
                .padding(.horizontal, 20).padding(.bottom, 12)
        }
        .padding(.top, insets.top)
        .padding(.bottom, insets.bottom)
        .background(Color.black)
        .overlay(alignment: .top) {
            if let notice { TerminalNotice(text: notice, onClick: onNotice).padding(.top, insets.top + 56) }
        }
        .ignoresSafeArea()
    }
}

/// The list coming (again): the turning mark, then its words (FullScreen.swift `TermWaiting`), on black.
struct TerminalWaiting: View {
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            Spin(size: 15, color: .white.opacity(0.6))
            Text(text).phone(.label, .white.opacity(0.6)).accessibilityAddTraits(.updatesFrequently)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
    }
}

/// One session: the terminal's mark, its title and where it is, its size, and a way to its actions.
public struct TerminalRow: View {
    let row: TerminalRowData
    var moreLabel: String
    var onClick: (() -> Void)?
    var onMore: (() -> Void)?
    public init(row: TerminalRowData, moreLabel: String = "More", onClick: (() -> Void)? = nil, onMore: (() -> Void)? = nil) {
        self.row = row
        self.moreLabel = moreLabel
        self.onClick = onClick
        self.onMore = onMore
    }
    public var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "apple.terminal").font(.system(size: 20)).foregroundStyle(Ink.white).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    // the whole title and folder, wrapping (phonemore.terminal.list)
                    Text(row.title).phone(.strong, Ink.white).fixedSize(horizontal: false, vertical: true)
                    Text(row.detail).phone(.note, .white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if let value = row.value {
                    Text(value).font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.4)).fixedSize()
                }
            }
            .padding(.leading, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .pressable(onClick)
            .accessibilityElement(children: .combine)
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
                .frame(width: 36, height: 44)
                .pressable(onMore, label: moreLabel)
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
                Text(banner.title).phone(.strong, Ink.white).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.onDark)
                    .frame(width: 30, height: 30).background(Color.white.opacity(0.1), in: Circle())
                    .pressable(onDismiss, label: "Close")
            }
            Text(banner.text).phone(.note, Ink.onDark).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(banner.rows.enumerated()), id: \.offset) { _, r in
                    HStack(spacing: 8) {
                        Text(r.tty).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Ink.amber)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Ink.amber.opacity(0.16), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        Text(r.line).phone(.note, Ink.white).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 2)
        }
        .padding(16)
        .background(Ink.darkFill, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

/// A line over a Terminal page: the app's note (the lab's white card, under the page's top), put away with a tap.
public struct TerminalNotice: View {
    let text: String
    var onClick: (() -> Void)?
    public init(text: String, onClick: (() -> Void)? = nil) {
        self.text = text
        self.onClick = onClick
    }
    public var body: some View {
        Card(padding: 14) {
            Text(text).phone(.body, Ink.black).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .onTapGesture { onClick?() }
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: New terminal

/// New terminal (the owner's experiment's sheet): a folder on the Mac (a place, then into folders, a page at a time; a key
/// place with a lock), an optional command (empty by default; claude, codex and agy one tap away), Start. Android draws
/// the same sheet (PHN-416).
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
    /// The folders that are the Mac's key places (drawn with a lock; going in asks for Face ID / Touch ID, PHN-121).
    var locked: Set<Int>
    /// More folders: the listing has another page.
    var moreTitle: String
    var canMore: Bool
    /// Said under the folders while they load, when there are none, or why they couldn't be read.
    var status: String?
    /// The status is the folders being read (the spinner after the words).
    var statusWorking = false
    /// The status is why the folder couldn't be read: in red, with Try again.
    var statusProblem = false
    var retryTitle = "Try again"
    var onRetry: (() -> Void)?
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
    var onMoreFolders: (() -> Void)?
    var onCommand: ((Int) -> Void)?
    var onStart: (() -> Void)?

    public init(title: String = "New terminal", folderLabel: String = "Folder on your Mac",
                places: [String] = ["Home", "Desktop", "Documents", "Downloads"], place: Int? = 1, folder: String = "~/Desktop",
                upTitle: String = "Up", canGoUp: Bool = true, folders: [String] = TerminalSample.folders, locked: Set<Int> = [],
                moreTitle: String = "More folders", canMore: Bool = false, status: String? = nil,
                statusWorking: Bool = false, statusProblem: Bool = false, retryTitle: String = "Try again", onRetry: (() -> Void)? = nil,
                commandLabel: String = "Command (optional)", commands: [String] = ["claude", "codex", "agy"], command: String? = nil,
                startTitle: String = "Start terminal", starting: Bool = false, problem: String? = nil, insets: PhoneInsets = .lab,
                onClose: (() -> Void)? = nil, onPlace: ((Int) -> Void)? = nil, onUp: (() -> Void)? = nil,
                onFolder: ((Int) -> Void)? = nil, onMoreFolders: (() -> Void)? = nil, onCommand: ((Int) -> Void)? = nil,
                onStart: (() -> Void)? = nil, @ViewBuilder field: () -> Field) {
        self.title = title
        self.folderLabel = folderLabel
        self.places = places
        self.place = place
        self.folder = folder
        self.upTitle = upTitle
        self.canGoUp = canGoUp
        self.folders = folders
        self.locked = locked
        self.moreTitle = moreTitle
        self.canMore = canMore
        self.status = status
        self.statusWorking = statusWorking
        self.statusProblem = statusProblem
        self.retryTitle = retryTitle
        self.onRetry = onRetry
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
        self.onMoreFolders = onMoreFolders
        self.onCommand = onCommand
        self.onStart = onStart
    }

    public var body: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: onClose) {
            SheetTitle(title, onClose: onClose)
            Text(folderLabel).phone(.label, PhoneTone.onPaperDim).padding(.top, 14).accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                ForEach(Array(places.enumerated()), id: \.offset) { i, p in
                    TermChip(title: p, on: place == i, onClick: onPlace.map { f in { f(i) } })
                }
            }
            .padding(.top, 8)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").font(.system(size: 16)).foregroundStyle(Ink.black)
                    // the whole path, wrapping (phonemore.terminal.new)
                    Text(folder).font(.system(size: 14, weight: .medium, design: .monospaced)).foregroundStyle(Ink.black)
                        .fixedSize(horizontal: false, vertical: true)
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
                .padding(.horizontal, 14).frame(minHeight: 48)
                Rectangle().fill(Ink.line).frame(height: 1)
                FitOrScroll {
                    VStack(spacing: 0) {
                        ForEach(Array(folders.enumerated()), id: \.offset) { i, name in
                            FolderRow(name: name, symbol: locked.contains(i) ? "lock" : "folder", onClick: onFolder.map { f in { f(i) } })
                        }
                        if canMore {
                            FolderRow(name: moreTitle, symbol: "chevron.down", chevron: false, onClick: onMoreFolders)
                        }
                        if let status {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(status).phone(.note, statusProblem ? PhoneTone.red : PhoneTone.onPaperDim)
                                    .fixedSize(horizontal: false, vertical: true)
                                if statusWorking { Spin(size: 12, color: PhoneTone.onPaperDim) }
                                Spacer(minLength: 8)
                                if statusProblem, let onRetry {
                                    Text(retryTitle).phone(.label, .black)
                                        .padding(.horizontal, 12).frame(height: 30)
                                        .background(Ink.white, in: Capsule())
                                        .pressable(onRetry)
                                }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .accessibilityAddTraits(.updatesFrequently)
                        }
                    }
                }
                .frame(maxHeight: 210)
                .fixedSize(horizontal: false, vertical: true)
            }
            .background(Ink.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.top, 10)
            Text(commandLabel).phone(.label, PhoneTone.onPaperDim).padding(.top, 18).accessibilityAddTraits(.isHeader)
            // the lab's PaperField: 54 high, the chip's radius and 2
            field
                .padding(.horizontal, 14).frame(height: 54)
                .background(Ink.fill, in: RoundedRectangle(cornerRadius: PhoneRadius.chip + 2, style: .continuous))
                .padding(.top, 8)
            HStack(spacing: 6) {
                ForEach(Array(commands.enumerated()), id: \.offset) { i, c in
                    TermChip(title: c, on: command == c, mono: true, onClick: onCommand.map { f in { f(i) } })
                }
            }
            .padding(.top, 8)
            // a start that failed says why right above Start, where the finger was
            if let problem {
                PaperLine(problem, .problem).padding(.top, 12).transition(.opacity)
            }
            PhonePill(startTitle, symbol: starting ? nil : "apple.terminal", look: .black,
                      phase: starting ? .working(startTitle.trimmingCharacters(in: CharacterSet(charactersIn: "…."))) : .idle,
                      action: starting ? nil : onStart)
                .padding(.top, 16)
        }
    }
}

/// A folder inside the one shown (a lock on a key place), or More folders.
private struct FolderRow: View {
    let name: String
    let symbol: String
    var chevron = true
    var onClick: (() -> Void)?
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(Ink.detail).frame(width: 22)
            Text(name).phone(.body, Ink.black).lineLimit(1)
            Spacer(minLength: 8)
            if chevron { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.faint) }
        }
        .padding(.horizontal, 14).frame(height: 42)
        .pressable(onClick, label: name)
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

/// The session's More menu: its words (the app's catalog; the defaults are the sample's).
public struct TerminalMenu: Equatable, Sendable {
    public var scrollEnd: String
    public var close: String
    public init(scrollEnd: String = "Scroll to the end", close: String = "Close terminal") {
        self.scrollEnd = scrollEnd
        self.close = close
    }
}

/// One session's terminal, full screen: a way back, its title and where it is, the fit, the text size and its actions
/// over the terminal; the quick keys and the Draft box under it, above the keyboard. Android draws the same bar, strip,
/// menu and box (PHN-416).
public struct TerminalPage<Screen: View, Draft: View>: View {
    var title: String
    /// Its folder ("~/Desktop/FERB") and size ("57×42"): the folder gives way, so the size always shows.
    var place: String
    var size: String
    /// Said instead of the folder and size while the terminal comes back ("Reconnecting…"), or nil.
    var status: String?
    /// The terminal is drawn (a quiet white dot); otherwise the turning mark.
    var connected: Bool
    var fit: String
    /// A change of fit is under way (the pill's words go quiet).
    var fitting: Bool
    var keys: [KeyCap]
    /// The strip scrolls sideways; the pictures draw it unscrolled (ImageRenderer leaves scroll views out).
    var scrolls: Bool
    var notice: String?
    /// What he typed may not have reached the Mac (terminal_input_lost): the line above the keys with its amber dot,
    /// until the keys reach it again (phonemore.terminal.session).
    var lost: String?
    var insets: PhoneInsets
    var showsDraft: Bool
    var menu: TerminalMenu
    var menuOpen: Bool
    var spoken: TerminalSpoken
    var screen: Screen
    var draft: Draft
    var onBack: (() -> Void)?
    var onFit: (() -> Void)?
    var onSmaller: (() -> Void)?
    var onBigger: (() -> Void)?
    var onMore: (() -> Void)?
    var onKey: ((Int) -> Void)?
    var onScrollEnd: (() -> Void)?
    var onCloseTerminal: (() -> Void)?
    var onNotice: (() -> Void)?

    public init(title: String = "claude · FERB", place: String = "~/Desktop/FERB", size: String = "57×42", status: String? = nil,
                connected: Bool = true, fit: String = "Auto Fit", fitting: Bool = false,
                keys: [KeyCap] = TerminalSample.keys, scrolls: Bool = true, notice: String? = nil, lost: String? = nil, insets: PhoneInsets = .lab,
                showsDraft: Bool = false, menu: TerminalMenu = TerminalMenu(), menuOpen: Bool = false,
                spoken: TerminalSpoken = TerminalSpoken(), onBack: (() -> Void)? = nil, onFit: (() -> Void)? = nil,
                onSmaller: (() -> Void)? = nil, onBigger: (() -> Void)? = nil, onMore: (() -> Void)? = nil, onKey: ((Int) -> Void)? = nil,
                onScrollEnd: (() -> Void)? = nil, onCloseTerminal: (() -> Void)? = nil, onNotice: (() -> Void)? = nil,
                @ViewBuilder screen: () -> Screen, @ViewBuilder draft: () -> Draft) {
        self.title = title
        self.place = place
        self.size = size
        self.status = status
        self.connected = connected
        self.fit = fit
        self.fitting = fitting
        self.keys = keys
        self.scrolls = scrolls
        self.notice = notice
        self.lost = lost
        self.insets = insets
        self.showsDraft = showsDraft
        self.menu = menu
        self.menuOpen = menuOpen
        self.spoken = spoken
        self.screen = screen()
        self.draft = draft()
        self.onBack = onBack
        self.onFit = onFit
        self.onSmaller = onSmaller
        self.onBigger = onBigger
        self.onMore = onMore
        self.onKey = onKey
        self.onScrollEnd = onScrollEnd
        self.onCloseTerminal = onCloseTerminal
        self.onNotice = onNotice
    }

    public var body: some View {
        VStack(spacing: 0) {
            bar
            ZStack(alignment: .topTrailing) {
                // while it comes back the screen dims under the bar's words, so nothing seems lost
                screen.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(status == nil ? 1 : 0.45)
                    .animation(KitMotion.quick, value: status == nil)
                if menuOpen {
                    // a tap anywhere else puts the menu away (the top bar's menu does the same)
                    Color.black.opacity(0.001).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onTapGesture { onMore?() }
                        .accessibilityHidden(true)
                    TerminalMenuPanel(menu: menu, onScrollEnd: onScrollEnd, onClose: onCloseTerminal)
                        .padding(.top, 6).padding(.trailing, 8)
                }
            }
            if let lost {
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(PhoneTone.amber).frame(width: 8, height: 8).padding(.top, 6)
                    Text(lost).phone(.body, Ink.white).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Ink.darkFill, in: PhoneRadius.shape(PhoneRadius.inner))
                .padding(.horizontal, 10).padding(.bottom, 8)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .transition(.opacity)
            }
            QuickKeys(keys: keys, scrolls: scrolls, onKey: onKey)
            if showsDraft { draft.padding(.horizontal, 10).padding(.bottom, 8) }
        }
        .animation(KitMotion.move, value: lost)
        .sensoryFeedback(.warning, trigger: lost != nil) { _, new in new }
        .padding(.top, insets.top)
        .padding(.bottom, insets.bottom)
        .background(TerminalInk.ground)
        .overlay(alignment: .top) {
            if let notice { TerminalNotice(text: notice, onClick: onNotice).padding(.top, insets.top + 56) }
        }
        .ignoresSafeArea()
    }

    private var bar: some View {
        HStack(spacing: 6) {
            RoundKey(symbol: "chevron.left", spoken: spoken.back, onClick: onBack)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    // drawn: a quiet white dot; attaching or reconnecting: the turning mark (Android's RunningArc(11, 1.8))
                    if connected && status == nil {
                        Circle().fill(Ink.white).frame(width: 7, height: 7)
                    } else {
                        RunningArc(color: Ink.onDark, width: 1.8).frame(width: 7.2, height: 7.2).padding(1.9)
                    }
                    Text(title).phone(.strong, Ink.white).lineLimit(1)
                }
                Group {
                    if let status {
                        Text(status).lineLimit(1)
                    } else {
                        HStack(spacing: 0) {
                            Text(place).lineLimit(1)
                            Text(" · \(size)").lineLimit(1).fixedSize()
                        }
                    }
                }
                .font(.system(size: 11.5, weight: .regular, design: .monospaced)).foregroundStyle(Ink.onDark)
            }
            .padding(.leading, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            SmallKey(label: fit, ink: fitting ? Ink.onDark : Ink.white, onClick: onFit)
            SmallKey(label: "A−", ink: Ink.white, spoken: spoken.smaller, onClick: onSmaller)
            SmallKey(label: "A+", ink: Ink.white, spoken: spoken.larger, onClick: onBigger)
            RoundKey(symbol: "ellipsis", spoken: spoken.more, onClick: onMore)
        }
        .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(TerminalInk.line).frame(height: 1) }
    }
}

/// Back and More: a 36 circle on the dark fill (the top bar's round buttons).
private struct RoundKey: View {
    let symbol: String
    let spoken: String
    var onClick: (() -> Void)?
    var body: some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.white)
            .frame(width: 36, height: 36)
            .background(Ink.darkFill, in: Circle())
            .pressable(onClick, label: spoken)
    }
}

/// The fit, A− and A+: words on the dark fill, 30 high.
private struct SmallKey: View {
    let label: String
    let ink: Color
    var spoken: String?
    var onClick: (() -> Void)?
    var body: some View {
        Text(label).phone(.caption, ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 9).frame(height: 30)
            .background(Ink.darkFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .pressable(onClick, label: spoken ?? label)
    }
}

/// The session's menu: to the end, and Close terminal (asked first). FERB's own dark panel, as the top bar's menu.
public struct TerminalMenuPanel: View {
    let menu: TerminalMenu
    var onScrollEnd: (() -> Void)?
    var onClose: (() -> Void)?
    public init(menu: TerminalMenu, onScrollEnd: (() -> Void)? = nil, onClose: (() -> Void)? = nil) {
        self.menu = menu
        self.onScrollEnd = onScrollEnd
        self.onClose = onClose
    }
    public var body: some View {
        VStack(spacing: 0) {
            row(menu.scrollEnd, Ink.white, onScrollEnd)
            Rectangle().fill(TerminalInk.line).frame(height: 1).padding(.horizontal, 12)
            row(menu.close, TerminalInk.danger, onClose)
        }
        .padding(6)
        .frame(width: 240)
        .background(Ink.darkFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    private func row(_ title: String, _ ink: Color, _ action: (() -> Void)?) -> some View {
        Text(title).phone(.body, ink).lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .pressable(action, label: title)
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
        // the strip fades at its edges where more keys wait, never cut through a key
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.03),
                                     .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .frame(height: 48)
        .background(TerminalInk.ground)
        .overlay(alignment: .top) { Rectangle().fill(TerminalInk.line).frame(height: 1) }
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
                    .padding(.horizontal, 11)
                    .frame(minWidth: 40, minHeight: 34)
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
    var sendLabel: String
    var onSend: (() -> Void)?
    public init(empty: Bool, sendLabel: String = "Send", onSend: (() -> Void)? = nil, @ViewBuilder field: () -> Field) {
        self.field = field()
        self.empty = empty
        self.sendLabel = sendLabel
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
                .pressable(onSend, label: sendLabel)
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
