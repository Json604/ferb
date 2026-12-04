// Copied from ~/Desktop/ferb-glass-lab Sources/FerbGlassLab/Mobile.swift at 23a0fde (LabSource.commit), as a library.
// Changed: everything the app uses is public; the lab's scaffolding is gone (OS, Device, StatusBar, LabFonts and
// Roboto: on the iPhone the system draws the status bar and the face is the system's); `os.top` and `os.bottom` are
// PhoneInsets (the lab's iPhone numbers by default); `Tab` is PhoneTab (SwiftUI has a Tab of its own) and the kinds of
// Mark, Pill and LinkPicture are MarkKind, PillKind and LinkKind (Android's names; Mark.Kind and Pill.Kind stay as
// aliases); each piece takes optional callbacks (Android's names, kb PHN-509) whose absence draws exactly the lab's
// piece; the running mark reads the motion clock (Motion.swift) so a still picture can be made. Every drawn number
// and colour is the lab's.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The phone app: one design, drawn on an iPhone and on an Android phone. Only the hardware differs (the island or
// the camera hole, the status bar); everything inside is the same, so Android can copy the iOS version exactly.

/// The system's bars, the lab's `os.top` and `os.bottom`. The app passes the real ones.
public struct PhoneInsets: Equatable, Sendable {
    public var top: CGFloat
    public var bottom: CGFloat
    /// Not from the lab (kb PHN-820): the safe area's sides (a notch or island beside the page); the top bar keeps
    /// clear of them and gives way when they leave it too little room.
    public var left: CGFloat = 0
    public var right: CGFloat = 0
    public init(top: CGFloat, bottom: CGFloat, left: CGFloat = 0, right: CGFloat = 0) {
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
    }
    /// Mobile.swift OS.ios: a 58 status bar and a 30 home-indicator area, on the lab's 402 by 874 iPhone.
    public static let lab = PhoneInsets(top: 58, bottom: 30)
    /// Mobile.swift OS.ios.size: the iPhone the lab draws.
    public static let labSize = CGSize(width: 402, height: 874)
}

private struct SkyInkKey: EnvironmentKey { static let defaultValue = SkyInk(top: .white, low: .white) }
private struct PhoneInsetsKey: EnvironmentKey { static let defaultValue = PhoneInsets(top: 0, bottom: 0) }

public extension EnvironmentValues {
    /// The insets the page is drawn inside (PhoneScreen sets them): the top bar reads its sides (kb PHN-820).
    var phoneInsets: PhoneInsets {
        get { self[PhoneInsetsKey.self] }
        set { self[PhoneInsetsKey.self] = newValue }
    }
}

/// Black or white for what sits straight on the sky, chosen by how light the sky is behind it.
public struct SkyInk: Equatable {
    public var top: Color
    public var low: Color
    public init(top: Color, low: Color) { self.top = top; self.low = low }
    public init(_ look: SkyFrameLook) {
        top = look.lightTop > SkyInk.threshold ? .black : .white
        low = look.lightLow > SkyInk.threshold ? .black : .white
    }
    /// The lab's threshold: OKLab L 0.68.
    public static let threshold = 0.68
    /// True when the top of the sky takes black text, so the status bar should be dark.
    public var topIsDark: Bool { top == .black }
}

public extension EnvironmentValues {
    var skyInk: SkyInk {
        get { self[SkyInkKey.self] }
        set { self[SkyInkKey.self] = newValue }
    }
}

// MARK: Colour: black, white, and neutral greys only where something is secondary

/// The phone's palette by the names the screens use: the redesign's PhoneTone values (Kit/Tokens.swift; kb APP-1161).
/// Amber is the Mac's (one "wants you" on every device), red the deep red that reads as a warning on white.
public enum Ink {
    public static let black = Color.black
    public static let white = Color.white
    public static let detail = PhoneTone.onPaperDim      // secondary text on white
    public static let faint = PhoneTone.onPaperFaint     // the quietest text on white
    public static let fill = PhoneTone.paperFill         // a quiet surface on white
    public static let line = PhoneTone.paperLine         // a line on white
    public static let darkFill = PhoneTone.ferbFill      // a quiet surface on black
    public static let onDark = PhoneTone.onFerbDim       // secondary text on black
    public static let amber = PhoneTone.amber            // FERB wants you
    public static let red = PhoneTone.red                // stop, forget, failed (on white)
}

/// The other literal colours the lab's phone draws, named by where it draws them.
public enum LabColors {
    /// Mark(.waiting): the dashed ring.
    public static let waitingRing = Color(hex: 0xBDBDBD)
    /// Sheet: the grabber.
    public static let grabber = Color(hex: 0xD1D1D1)
    /// Switch: the track when off.
    public static let switchOff = Color(hex: 0xE0E0E0)
    /// SecretSheet: the keypad's ground.
    public static let keypad = Color(hex: 0xD1D1D6)
}

/// The redesign's tracking (Phone.swift PhoneInk.tracking): only large type is tightened, -0.8 from 28, -0.3 from 20.
public enum PhoneType {
    public static func tracking(_ size: CGFloat) -> CGFloat { size >= 28 ? -0.8 : (size >= 20 ? -0.3 : 0) }
}

public extension View {
    func type(_ size: CGFloat, _ weight: Font.Weight = .regular, _ color: Color = Ink.black) -> some View {
        font(.system(size: size, weight: weight)).tracking(PhoneType.tracking(size)).foregroundStyle(color)
    }
}

// MARK: Touch (the lab's PhonePress: a press sinks to 0.97 and 85 % on its own press spring)

/// A press that sinks to 0.97 and 85 % on the lab's press spring (FerbKit Motion.press, tokens.json `motion.press`:
/// 0.16 s, no bounce), down and back alike (kb APP-1192 over PHN-620). Under Reduce Motion it only dims.
public struct PressStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        PressLook(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct PressLook<Label: View>: View {
    let label: Label
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        label
            .contentShape(Rectangle())
            .scaleEffect(pressed && !reduce ? FerbMotion.pressScale : 1)
            .opacity(pressed ? FerbMotion.pressAlpha : 1)
            .animation(FerbMotion.press, value: pressed)
    }
}

public extension View {
    /// A button when there is something to do, else the view as drawn.
    @ViewBuilder func pressable(_ action: (() -> Void)?, label: String? = nil) -> some View {
        if let action {
            if let label {
                Button(action: action) { self }.buttonStyle(PressStyle()).accessibilityLabel(Text(label))
            } else {
                Button(action: action) { self }.buttonStyle(PressStyle())
            }
        } else {
            self
        }
    }
}

// MARK: Pieces
//
// Redrawn in the owner's redesign (kb APP-1161, T-1369; ~/Desktop/ferb-ui-redesign Sources/FerbKit/Phone.swift and its
// phone exhibits): the same pieces and parameters, the redesign's numbers (Kit/Tokens.swift) and its look.

/// Mobile.swift `Tab`: the four pages (PHN-825), with the redesign's symbols (Phone.swift PhoneTab).
public enum PhoneTab: CaseIterable, Hashable, Sendable {
    case chat, tasks, files, mac
    public var title: String { ["Chat", "Tasks", "Files", "Mac"][PhoneTab.allCases.firstIndex(of: self)!] }
    public var symbol: String { ["bubble.left.fill", "checklist", "folder.fill", "laptopcomputer"][PhoneTab.allCases.firstIndex(of: self)!] }
}

/// Each tab's place in the bar, for the pill that follows a drag of the pages.
struct TabFramesKey: PreferenceKey {
    static let defaultValue: [PhoneTab: Anchor<CGRect>] = [:]
    static func reduce(value: inout [PhoneTab: Anchor<CGRect>], nextValue: () -> [PhoneTab: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The top of every page (Phone.swift `PhoneTopBar`, PHN-801): a capsule of four tabs on FERB's surface with a white pill
/// that slides to the chosen one and names it; on Chat the temporary chat's dashed bubble (PHN-819); the profile button
/// with the link's state as its badge. The tabs not chosen share what is left, 46 at most and never under 36 (PHN-825:
/// nothing folds at 360); where even that doesn't fit, the round buttons fold into one menu button (PHN-820).
public struct TopBar: View {
    let chosen: PhoneTab
    var waiting: PhoneTab? = .tasks
    var onTab: ((PhoneTab) -> Void)?
    var onProfile: (() -> Void)?
    /// The temporary chat's dashed bubble beside the profile button, on the chat tab only (nil: none).
    var temporary: TemporaryToggle?
    /// Where the pages are while they are dragged, as a fractional tab index (TabPager): the pill follows it.
    var progress: CGFloat?
    /// The same, written by the pager on each frame and read here only, so a drag redraws only the bar.
    var pager: PagerProgress?

    public init(chosen: PhoneTab, waiting: PhoneTab? = .tasks, onTab: ((PhoneTab) -> Void)? = nil, onProfile: (() -> Void)? = nil,
                temporary: TemporaryToggle? = nil, menuOpen: Bool = false, progress: CGFloat? = nil, pager: PagerProgress? = nil) {
        self.progress = progress
        self.pager = pager
        _menuOpen = State(initialValue: menuOpen)
        self.chosen = chosen
        self.waiting = waiting
        self.onTab = onTab
        self.onProfile = onProfile
        self.temporary = temporary
    }

    @Environment(\.tabBarHosted) private var hosted
    @Environment(\.accessibilityReduceMotion) private var reduce
    /// The safe area's sides the bar keeps clear of (kb PHN-820).
    @Environment(\.phoneInsets) private var insets
    @Environment(\.ferbSurface) private var surface
    /// The folded bar's menu is open (kb PHN-820).
    @State private var menuOpen = false
    @Namespace private var pill
    /// The link's state for the profile button's badge (kb PHN-751), when the app gives one.
    @Environment(\.connection) private var connection

    /// The bar's height: the capsule of tabs and the round buttons (Phone.swift PhoneTopBar).
    public static let height: CGFloat = 44

    public var body: some View {
        if hosted {
            // inside a TabBarHost: keep the room, draw nothing, take no touch (the host draws the one bar)
            bar(onTab: nil, onProfile: nil, temporary: nil).hidden().accessibilityHidden(true)
        } else {
            bar(onTab: onTab, onProfile: onProfile, temporary: temporary)
                .onChange(of: chosen) { menuOpen = false }
                .onChange(of: temporary == nil) { menuOpen = false }
        }
    }

    /// The bar: the white pill slides between tabs on PairIt's tab spring (PHN-621), cut by the bar's round ends; the
    /// tabs' widths and the chosen name follow on the enter curve (kb PHN-622).
    private func bar(onTab: ((PhoneTab) -> Void)?, onProfile: (() -> Void)?, temporary: TemporaryToggle?) -> some View {
        GeometryReader { geo in
            let width = geo.size.width - 32 - insets.left - insets.right
            let layout = TopBarLayout.of(width: width, nameWidth: Self.nameWidth(chosen), temporary: temporary != nil)
            barRow(layout: layout, onTab: onTab, onProfile: onProfile, temporary: temporary)
                .padding(.leading, 16 + insets.left).padding(.trailing, 16 + insets.right)
                .onChange(of: layout.menu) { _, folded in if !folded { menuOpen = false } }
                // the folded bar's menu: under its button, right-aligned; a tap anywhere else closes it
                .overlay {
                    if menuOpen && layout.menu {
                        Color.black.opacity(0.001).frame(width: 6000, height: 6000)
                            .onTapGesture { menuOpen = false }
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if menuOpen && layout.menu, let temporary {
                        TopBarMenu(temporary: temporary, profile: profileWords, connection: connection?.label, mark: connection?.mark,
                                   onTemporary: { menuOpen = false; temporary.action() },
                                   onProfile: onProfile.map { f in { menuOpen = false; f() } })
                            .padding(.trailing, 16 + insets.right)
                            .offset(y: Self.height + 8)
                            .transition(.asymmetric(insertion: .scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity)
                                                        .animation(FerbMotion.enter.animation),
                                                    removal: .opacity.animation(FerbMotion.exit.animation)))
                    }
                }
        }
        .frame(height: Self.height)
        .padding(.top, 4)
    }

    /// The profile button's words (and the menu's row for it).
    private var profileWords: String { "This phone" }

    /// The chosen tab's name, as wide as it draws (15 semibold: a fixed size, so it is the same at every text size).
    static func nameWidth(_ t: PhoneTab) -> CGFloat {
        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        return ceil((t.title as NSString).size(withAttributes: [.font: font]).width)
        #else
        return CGFloat(t.title.count) * 8.5
        #endif
    }

    // decision: PHN-801 — the chosen tab's name in the pill; the tabs share what is left (46 at most, never under 36);
    // the link's state is a badge on the profile button, whose page holds the connection. As Android's.
    private func barRow(layout: TopBarLayout, onTab: ((PhoneTab) -> Void)?, onProfile: (() -> Void)?, temporary: TemporaryToggle?) -> some View {
        let tabW = layout.tabWidth
        let label = connection.map { "\(profileWords). \($0.label)" } ?? profileWords
        // while the pages are dragged (`progress` between two tabs) the pill follows the finger: it is drawn over the
        // tabs between their places, and the tabs under it are drawn again in black, cut by it
        let index = CGFloat(PhoneTab.allCases.firstIndex(of: chosen) ?? 0)
        let progress = pager?.value ?? self.progress
        let moving = progress.map { abs($0 - index) > 0.001 } ?? false
        return HStack(spacing: 8) {
            tabs(tabW: tabW, layout: layout, onTab: onTab, moving: moving, black: false)
                .overlayPreferenceValue(TabFramesKey.self) { frames in
                    if moving, let progress {
                        GeometryReader { g in
                            let r = Self.pillRect(progress, frames.mapValues { g[$0] })
                            ZStack(alignment: .topLeading) {
                                Capsule().fill(Ink.white).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                                tabs(tabW: tabW, layout: layout, onTab: nil, moving: true, black: true)
                                    .frame(width: g.size.width, height: g.size.height)
                                    .mask(alignment: .topLeading) {
                                        Capsule().frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                                    }
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            .padding(4)
            .background(surface, in: Capsule())
            // an overshooting pill is cut at the bar's round ends; a point outside them, so the bar's own edge is untouched
            .clipShape(Capsule().inset(by: -1))
            .animation(reduce ? nil : FerbMotion.tab.animation, value: chosen)
            Spacer(minLength: 0)
            if layout.menu, let temporary {
                // folded (kb PHN-820): the bubble and the profile button in one menu button, the badge on it
                TopBarMenuButton(temporaryOn: temporary.on, mark: connection?.mark)
                    .pressable { menuOpen.toggle() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(temporary.menuLabel))
                    .accessibilityValue(Text(temporary.on ? temporary.label : ""))
                    .accessibilityIdentifier("top-bar-menu")
            } else {
                roundButtons(onProfile: onProfile, temporary: temporary, label: label)
            }
        }
    }

    /// The four tabs (the chosen one named, on the white pill). `moving`: the pill is drawn by the drag instead, every
    /// tab in one ink: white over the bar, or `black` for the copy cut by the moving pill.
    private func tabs(tabW: CGFloat, layout: TopBarLayout, onTab: ((PhoneTab) -> Void)?, moving: Bool, black: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(PhoneTab.allCases, id: \.self) { tab in
                let on = tab == chosen
                HStack(spacing: 6) {
                    Image(systemName: tab.symbol).font(.system(size: 16, weight: .medium))
                    if on && layout.named {
                        Text(tab.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).fixedSize().transition(.opacity)
                    }
                }
                .foregroundStyle(black ? Ink.black : (on && !moving ? Ink.black : Ink.white))
                .padding(.horizontal, on ? 14 : 0)
                .frame(minWidth: on ? 44 : tabW, maxWidth: on ? nil : tabW, minHeight: 36)
                .animation(reduce ? FerbMotion.reduced.animation : FerbMotion.enter.animation, value: on)
                .background { if on && !moving && !black { Capsule().fill(Ink.white).matchedGeometryEffect(id: "pill", in: pill) } }
                .anchorPreference(key: TabFramesKey.self, value: .bounds) { black ? [:] : [tab: $0] }
                .overlay(alignment: .topTrailing) {
                    if waiting == tab, !on, !black {
                        Circle().fill(PhoneTone.amber).frame(width: 8, height: 8)
                            .overlay(Circle().stroke(surface, lineWidth: 2)).offset(x: -6, y: 5)
                    }
                }
                .contentShape(Capsule())
                .pressable(onTab.map { f in { f(tab) } })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(tab.title))
                .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
            }
        }
    }

    /// Where the pill is at `progress` (a fractional tab index): between the two tabs' places, its width between theirs.
    static func pillRect(_ progress: CGFloat, _ frames: [PhoneTab: CGRect]) -> CGRect {
        let all = PhoneTab.allCases
        let p = min(max(progress, 0), CGFloat(all.count - 1))
        let i = min(Int(p.rounded(.down)), all.count - 1), j = min(i + 1, all.count - 1)
        let f = p - CGFloat(i)
        guard let a = frames[all[i]], let b = frames[all[j]] else { return .zero }
        let x = a.minX + (b.minX - a.minX) * f, w = a.width + (b.width - a.width) * f
        return CGRect(x: x, y: a.minY, width: w, height: a.height)
    }

    @ViewBuilder
    private func roundButtons(onProfile: (() -> Void)?, temporary: TemporaryToggle?, label: String) -> some View {
        if let temporary {
            TemporaryButton(on: temporary.on, busy: temporary.busy)
                .pressable(temporary.busy ? nil : temporary.action)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(temporary.label))
                .accessibilityAddTraits(temporary.on ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("temporary-chat")
        }
        Image(systemName: "person.fill")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Ink.white)
            .frame(width: TopBar.height, height: TopBar.height)
            .background(surface, in: Circle())
            // the link's state as a badge on the profile button (PHN-801; its sheet is a row on the profile page)
            .overlay(alignment: .bottomTrailing) {
                if let connection { LinkBadge(connection.mark).offset(x: 2, y: 2) }
            }
            .pressable(onProfile)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
    }
}

/// The link's state where the eye can read it (the top bar exhibit's 20-point badge, PHN-801): each of the five states
/// with its own shape as well as its colour, on a ring of FERB's surface.
public struct LinkBadge: View {
    let mark: LinkMark
    var size: CGFloat
    @Environment(\.ferbSurface) private var surface
    public init(_ mark: LinkMark, size: CGFloat = 18) { self.mark = mark; self.size = size }
    public var body: some View {
        LinkMarkView(mark, size: size).background(surface, in: Circle())
    }
}

/// A white card holding rows (Phone.swift `paperCard`); on FERB's surface (`onFerb`, kb PHN-734) FERB's dark card in the
/// sky's own FERB black (lifted on a dark sky).
public struct Card<Content: View>: View {
    var padding: CGFloat = 6
    var content: Content
    @Environment(\.onFerb) private var onFerb
    @Environment(\.ferbSurface) private var surface
    public init(padding: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }
    public var body: some View {
        VStack(spacing: 0) { content }
            .padding(padding)
            .background(onFerb ? surface : PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
    }
}

public struct Divide: View {
    @Environment(\.onFerb) private var onFerb
    public init() {}
    public var body: some View { Rectangle().fill(CardInk(onFerb).line).frame(height: 1).padding(.horizontal, 14) }
}

/// FERB's surface (kb PHN-734, the owner: "why not maintain its dark color??/ it consisten - like in mac app"):
/// everything FERB shows in the chat sits on its dark surface with the on-dark inks; the owner's own messages and
/// the sheets stay white. Pieces read it from the environment (`onFerb`), so no card picks a colour of its own.
private struct OnFerbKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    var onFerb: Bool { get { self[OnFerbKey.self] } set { self[OnFerbKey.self] = newValue } }
}
public extension View {
    /// Draws what is inside on FERB's dark surface.
    func ferbSurface() -> some View { environment(\.onFerb, true) }
}

/// The inks of a card: white paper, or FERB's dark surface (Phone.swift PhoneTone). On black: white 21:1, secondary
/// #A3A19D 7.9:1, red #FFA69E 10.5:1, link #9CC7FF 12:1.
public struct CardInk: Sendable {
    public let onFerb: Bool
    public init(_ onFerb: Bool) { self.onFerb = onFerb }
    public var card: Color { onFerb ? PhoneTone.ferb : PhoneTone.paper }
    public var primary: Color { onFerb ? PhoneTone.onFerb : PhoneTone.onPaper }
    public var secondary: Color { onFerb ? PhoneTone.onFerbDim : PhoneTone.onPaperDim }
    public var faint: Color { onFerb ? PhoneTone.onFerbDim : PhoneTone.onPaperFaint }
    public var fill: Color { onFerb ? PhoneTone.ferbFill : PhoneTone.paperFill }
    public var line: Color { onFerb ? PhoneTone.ferbLine : PhoneTone.paperLine }
    public var red: Color { onFerb ? PhoneTone.redOnFerb : PhoneTone.red }
    public var link: Color { onFerb ? PhoneTone.blueOnFerb : Color(hex: 0x1F6FEB) }
    public var amberText: Color { onFerb ? PhoneTone.amber : PhoneTone.amberOnPaper }
    public var chevron: Color { onFerb ? PhoneTone.onFerbDim : PhoneTone.chevron }
}

/// One row of a card (Phone.swift `PhoneRow`): an icon or a mark, a title and its line, and what is at its end.
public struct CardRow<Leading: View, Trailing: View>: View {
    @Environment(\.onFerb) private var onFerb
    let title: String
    var detail: String? = nil
    var danger = false
    var onClick: (() -> Void)?
    var leading: Leading
    var trailing: Trailing

    public init(title: String, detail: String? = nil, danger: Bool = false, onClick: (() -> Void)? = nil,
                @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.danger = danger
        self.onClick = onClick
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 14) {
            leading.frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).phone(.strong, danger ? CardInk(onFerb).red : CardInk(onFerb).primary)
                    .fixedSize(horizontal: false, vertical: true)   // never cut (APP-1174)
                if let detail {
                    Text(detail).phone(.note, CardInk(onFerb).secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .pressable(onClick)
        .accessibilityElement(children: .combine)
    }
}

public extension CardRow where Trailing == EmptyView {
    init(title: String, detail: String? = nil, danger: Bool = false, onClick: (() -> Void)? = nil, @ViewBuilder leading: () -> Leading) {
        self.init(title: title, detail: detail, danger: danger, onClick: onClick, leading: leading, trailing: { EmptyView() })
    }
}

public struct RowIcon: View {
    let symbol: String
    var danger = false
    @Environment(\.onFerb) private var onFerb
    public init(symbol: String, danger: Bool = false) { self.symbol = symbol; self.danger = danger }
    public var body: some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(danger ? CardInk(onFerb).red : CardInk(onFerb).primary)
    }
}

/// What is at a row's end when it opens something: its value, and the chevron (Phone.swift PhoneRow's).
public struct Opens: View {
    var value: String? = nil
    @Environment(\.onFerb) private var onFerb
    public init(value: String? = nil) { self.value = value }
    public var body: some View {
        HStack(spacing: 6) {
            if let value { Text(value).phone(.note, CardInk(onFerb).faint).monospacedDigit() }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(CardInk(onFerb).chevron)
        }
    }
}

/// The state of a task or a part (Mark.Kind in the lab).
public enum MarkKind: Sendable {
    case done, asking, failed, running, waiting
    /// What a screen reader says (not the lab's: it has no spoken words; Android's MarkKind.spoken).
    public var spoken: String {
        switch self {
        case .done: return "Done"
        case .asking: return "Waiting for you"
        case .failed: return "Couldn't finish"
        case .running: return "Running"
        case .waiting: return "Not started"
        }
    }
}

/// The state of a task or a part as a small disc with a shape (Kit+Phone.swift `StateDisc`): a deep amber disc with its
/// "?" in amber that asks, a deep red one with its "!" that failed, a tick that is done, the spinner while it runs, a
/// dashed ring while it waits. The words carry the state; nothing glows.
public struct Mark: View {
    public typealias Kind = MarkKind
    let kind: Kind
    var size: CGFloat = 26
    @Environment(\.onFerb) private var onFerb

    public init(kind: Kind, size: CGFloat = 26) { self.kind = kind; self.size = size }

    public var body: some View {
        ZStack {
            switch kind {
            case .done:
                Circle().fill(onFerb ? Color.white : Ink.black)
                Tick(size: size * 0.5, color: onFerb ? Ink.black : .white)
            case .asking:
                Circle().fill(PhoneTone.amber.opacity(onFerb ? 0.22 : 0.18))
                Text("?").font(.system(size: size * 0.58, weight: .heavy)).foregroundStyle(onFerb ? PhoneTone.amber : PhoneTone.amberOnPaper)
            case .failed:
                Circle().fill(Lamp.red.opacity(onFerb ? 0.22 : 0.14))
                Text("!").font(.system(size: size * 0.58, weight: .heavy)).foregroundStyle(CardInk(onFerb).red)
            case .running:
                Spin(size: size * 0.72, color: onFerb ? PhoneTone.amber : Ink.black)
            case .waiting:
                Circle().strokeBorder(onFerb ? PhoneTone.onFerbDim : PhoneTone.chevron, style: StrokeStyle(lineWidth: 1.6, dash: [3, 3]))
                    .padding(size * 0.12)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(kind.spoken))
    }
}

/// Mobile.swift Pill.Kind, with the redesign's red (red words on a pale red wash, never a solid red block).
public enum PillKind: Sendable { case black, grey, plain, red }

/// A big button (Phone.swift `PhonePill`): a capsule that sinks under the finger. Black is the one thing to do (white on
/// FERB's dark surface); grey is the other choice; plain is a way out; red stops or deletes. While its work is under
/// way it says so in its own words with the spinner after them (`phase`): it never just goes dead.
public struct Pill: View {
    public typealias Kind = PillKind
    let title: String
    var kind: Kind = .black
    var symbol: String? = nil
    var height: CGFloat = PhoneMetric.pill
    /// False lets the pill take only its words' width (Android's Pill(fill = false)).
    var fill = true
    var phase: ActionPhase = .idle
    var onClick: (() -> Void)?

    public init(title: String, kind: Kind = .black, symbol: String? = nil, height: CGFloat = PhoneMetric.pill, fill: Bool = true,
                phase: ActionPhase = .idle, onClick: (() -> Void)? = nil) {
        self.title = title
        self.kind = kind
        self.symbol = symbol
        self.height = height
        self.fill = fill
        self.phase = phase
        self.onClick = onClick
    }

    @Environment(\.onFerb) private var onFerb

    private var look: PillLook {
        switch kind {
        case .black: return onFerb ? .white : .black
        case .grey: return onFerb ? .onColour : .grey
        case .plain: return .plain
        case .red: return onFerb ? .redOnFerb : .red
        }
    }

    public var body: some View {
        PhonePill(title, symbol: symbol, look: look, phase: phase, height: height, fill: fill, action: onClick)
    }
}

/// The microphone's state as the composer draws it (kb PHN-643; Android's MicState).
public enum MicState: Sendable { case idle, readying, listening, finishing }

/// The phone's composer (Phone.swift `PhoneComposer`): FERB's dark capsule with + , the field, the microphone and, only
/// when there is something to send, Send; while FERB works and nothing is typed, Stop in Send's place. It grows to four
/// lines and becomes a card at the card's radius; files wait inside it above the words.
public struct PhoneComposer: View {
    var placeholder = "Ask anything…"
    /// What the owner has typed so far, shown with its caret; nil shows the placeholder.
    var typed: String? = nil
    /// With a binding the composer is a working text field (Android's onValueChange).
    var text: Binding<String>?
    var onSend: (() -> Void)?
    var onAttach: (() -> Void)?
    var onMic: (() -> Void)?
    /// Hold to speak (kb PHN-603; Android's onMicDown/onMicUp): with `onMicDown` the microphone works while it is held,
    /// `onMicUp` when the finger lifts or the touch is taken away; `onMic` is then unused.
    var onMicDown: (() -> Void)?
    var onMicUp: (() -> Void)?
    var listening = false
    var listeningText: String?
    var micLabel = "Speak"
    /// kb PHN-643: getting ready, listening, finishing.
    var micState: MicState = .idle
    var micLevel: Float = 0
    /// What the microphone hears while listening: Silk lies on the box's bottom edge behind the words (VOICE.md), drawn
    /// from it alone, so it is still in silence.
    var voice: VoiceSignal? = nil
    /// kb PHN-690: files waiting in the box, drawn inside it above the words; the capsule becomes a card.
    var attachments: AnyView? = nil
    /// Lets the app put the cursor in the box (a tap on FERB's question's notification, kb PHN-739).
    var focus: FocusState<Bool>.Binding? = nil
    /// Files wait in the box: Send shows with nothing typed.
    var sendable = false
    /// FERB works on something of this chat: Stop in Send's place while nothing is typed (phonechat.composer).
    var onStop: (() -> Void)? = nil
    var stopLabel = "Stop"
    var sendLabel = "Send"
    /// No + (the box under a docked question types an answer: nothing to attach to it).
    var attach = true
    /// The box sits under a docked question as one surface with it: its top corners are square.
    var docked = false
    @GestureState private var held = false
    @Environment(\.ferbSurface) private var surface
    @Environment(\.stillMotion) private var still

    public init(placeholder: String = "Ask anything…", typed: String? = nil, text: Binding<String>? = nil,
                onSend: (() -> Void)? = nil, onAttach: (() -> Void)? = nil, onMic: (() -> Void)? = nil,
                onMicDown: (() -> Void)? = nil, onMicUp: (() -> Void)? = nil, listening: Bool = false,
                listeningText: String? = nil, micLabel: String = "Speak", micState: MicState? = nil, micLevel: Float = 0,
                attachments: AnyView? = nil, focus: FocusState<Bool>.Binding? = nil, sendable: Bool = false,
                onStop: (() -> Void)? = nil, stopLabel: String = "Stop", sendLabel: String = "Send", attach: Bool = true,
                docked: Bool = false, voice: VoiceSignal? = nil) {
        self.voice = voice
        self.focus = focus
        self.placeholder = placeholder
        self.typed = typed
        self.text = text
        self.onSend = onSend
        self.onAttach = onAttach
        self.onMic = onMic
        self.onMicDown = onMicDown
        self.onMicUp = onMicUp
        self.listening = listening
        self.listeningText = listeningText
        self.micLabel = micLabel
        self.micState = micState ?? (listening ? .listening : .idle)
        self.micLevel = micLevel
        self.attachments = attachments
        self.sendable = sendable
        self.onStop = onStop
        self.stopLabel = stopLabel
        self.sendLabel = sendLabel
        self.attach = attach
        self.docked = docked
    }

    /// FERB's ivory (VOICE.md): the microphone while listening, the words heard before the newest.
    static let ivory = Color(hex: 0xF4EFE7)

    /// The words heard so far: the newest word white, the rest ivory at 78 % (VOICE.md).
    static func heard(_ words: String) -> Text {
        let trimmed = words.trimmingCharacters(in: .whitespaces)
        guard let cut = trimmed.lastIndex(of: " ") else { return Text(trimmed).font(PhoneInk.body.font).foregroundColor(.white) }
        return Text(String(trimmed[..<cut]) + " ").font(PhoneInk.body.font).foregroundColor(ivory.opacity(0.78))
            + Text(String(trimmed[trimmed.index(after: cut)...])).font(PhoneInk.body.font).foregroundColor(.white)
    }

    /// Something to send: words typed, or files waiting.
    private var hasWords: Bool {
        if let text { return !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return !(typed ?? "").isEmpty
    }

    @ViewBuilder private var mic: some View {
        // a lighter circle the moment the finger goes down (before FERB answers), then the state FERB says (PHN-642)
        let shown: MicState = micState == .idle && held ? .readying : micState
        let voice = shown != .idle
        let glyph = Image(systemName: voice ? "mic.fill" : "mic").font(.system(size: 19, weight: .medium))
            .foregroundStyle(voice ? Ink.black : Ink.white)
            .frame(width: PhoneMetric.composerButton, height: PhoneMetric.composerButton)
            // the circle sits behind the icon, so the composer's layout is the same in every state; while listening it
            // is filled ivory (VOICE.md: no ring by its level any more, Silk behind the words says what is heard)
            .background {
                ZStack {
                    switch shown {
                    case .idle: EmptyView()
                    case .readying: Circle().fill(Self.ivory.opacity(0.5)).frame(width: 40, height: 40)
                    case .listening: Circle().fill(Self.ivory).frame(width: 40, height: 40)
                    case .finishing: Circle().fill(Self.ivory.opacity(0.8)).frame(width: 40, height: 40)
                    }
                }
                .animation(KitMotion.quick, value: shown)
            }
        if let onMicDown {
            glyph
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($held) { _, state, _ in state = true })
                .onChange(of: held) { _, now in if now { onMicDown() } else { onMicUp?() } }
                .accessibilityElement()
                .accessibilityLabel(Text(micLabel))
                .accessibilityAddTraits(.isButton)
        } else {
            glyph.pressable(onMic, label: micLabel)
        }
    }

    public var body: some View {
        let tall = attachments != nil
        let bottom = UnevenRoundedRectangle(topLeadingRadius: docked ? 0 : PhoneRadius.card, bottomLeadingRadius: PhoneRadius.card,
                                            bottomTrailingRadius: PhoneRadius.card, topTrailingRadius: docked ? 0 : PhoneRadius.card,
                                            style: .continuous)
        VStack(spacing: 0) {
            if let attachments { attachments.padding(.horizontal, 8).padding(.top, 8) }
            row.padding(.horizontal, 8).padding(.vertical, text == nil ? 0 : 8).frame(minHeight: PhoneMetric.composer)
        }
        .frame(height: text == nil && !tall ? PhoneMetric.composer : nil)
        .background {
            // Silk on the box's bottom edge, behind the words (W = width − 52, H = 24, the whole at 85 %); the box clips it
            ZStack(alignment: .bottom) {
                bottom.fill(surface)
                if listening || micState == .listening {
                    VoiceSilk(voice ?? .silent, height: 24, anchor: .bottom)
                        .padding(.horizontal, 26)
                        .opacity(0.85)
                }
            }
            .clipShape(bottom)
        }
        .animation(KitMotion.quick, value: hasWords)
    }

    private var row: some View {
        HStack(spacing: 10) {
            if attach {
                Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(.white)
                    .frame(width: PhoneMetric.composerButton, height: PhoneMetric.composerButton).background(PhoneTone.ferbFill, in: Circle())
                    .pressable(onAttach, label: "Attach")
            }
            Group {
                if let text {
                    ZStack(alignment: .leading) {
                        if text.wrappedValue.isEmpty {
                            HStack(spacing: 6) {
                                Text(listening ? listeningText ?? placeholder : placeholder).phone(.body, PhoneTone.onFerbDim).lineLimit(1)
                                if micState == .finishing { Spin(size: 12, color: PhoneTone.onFerbDim) }
                            }
                                .accessibilityAddTraits(listening ? .updatesFrequently : [])
                        }
                        let spoken = listening && !text.wrappedValue.isEmpty
                        Group {
                            // drawn still (a picture) the field is its words: a picture can't draw UIKit's field
                            if still != nil {
                                Text(text.wrappedValue).fixedSize(horizontal: false, vertical: true)
                            } else if let focus {
                                TextField("", text: text, axis: .vertical).focused(focus)
                            } else {
                                TextField("", text: text, axis: .vertical)
                            }
                        }
                        .lineLimit(1...4).phone(.body, spoken ? .clear : .white).tint(PhoneTone.onFerbDim)
                        .accessibilityLabel(Text(placeholder))
                        // while he speaks the words are drawn over the field: the newest white, the rest ivory at 78 %
                        if spoken { Self.heard(text.wrappedValue).lineLimit(1...4).allowsHitTesting(false).accessibilityHidden(true) }
                    }
                } else if let typed, !typed.isEmpty {
                    Group { if listening { Self.heard(typed) } else { Text(typed).phone(.body, .white) } }
                        .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 6) {
                                Text(listening ? listeningText ?? placeholder : placeholder).phone(.body, PhoneTone.onFerbDim).lineLimit(1)
                                if micState == .finishing { Spin(size: 12, color: PhoneTone.onFerbDim) }
                            }
                                .accessibilityAddTraits(listening ? .updatesFrequently : [])
                }
            }
            .padding(.leading, attach ? 0 : 10)
            // letting go: "Getting your last words…" with the spinner after them (phonechat.voice, Finishing)
            .overlay(alignment: .trailing) {
                if micState == .finishing && hasWords { Spin(size: 12, color: PhoneTone.onFerbDim).padding(.trailing, 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            mic
            if hasWords || sendable {
                Image(systemName: "arrow.up").font(.system(size: 17, weight: .semibold)).foregroundStyle(.black)
                    .frame(width: PhoneMetric.composerButton, height: PhoneMetric.composerButton).background(Ink.white, in: Circle())
                    .pressable(onSend, label: sendLabel)
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
            } else if let onStop {
                Image(systemName: "stop.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                    .frame(width: PhoneMetric.composerButton, height: PhoneMetric.composerButton).background(Ink.white, in: Circle())
                    .pressable(onStop, label: stopLabel)
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
            }
        }
    }
}

/// A section's name written straight on the sky (Phone.swift `SkyLabel`).
public struct SkyLabel: View {
    @Environment(\.skyInk) private var ink
    let text: String
    public init(text: String) { self.text = text }
    public var body: some View {
        Text(text).phone(.label, ink.low.opacity(ink.low == .black ? 0.62 : 0.72))
            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// What slides up (Phone.swift `PhoneSheet`): white, inset 8 from the screen, with a grabber, over a dimmed page. It
/// rises in 0.30 s and drags down to close (PHN-623).
public struct Sheet<Content: View>: View {
    var lift: CGFloat = 0
    /// The home indicator's area.
    var bottomInset: CGFloat = PhoneInsets.lab.bottom
    /// A tap on the dimmed page closes a sheet that can be closed.
    var onDismiss: (() -> Void)?
    /// From the grabber to the first thing in the sheet (the redesign's PaperSheet: 16).
    var grabberGap: CGFloat = 14
    /// The room kept clear above the sheet (the top bar's): a taller sheet scrolls inside instead (the redesign's LongSheet).
    var topRoom: CGFloat = 0
    var content: Content

    public init(lift: CGFloat = 0, bottomInset: CGFloat = PhoneInsets.lab.bottom, onDismiss: (() -> Void)? = nil,
                grabberGap: CGFloat = 14, topRoom: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.lift = lift
        self.bottomInset = bottomInset
        self.onDismiss = onDismiss
        self.grabberGap = grabberGap
        self.topRoom = topRoom
        self.content = content()
    }

    // Shown by a sheet switch (Motion.swift), the dim fades and the panel comes up from below by its own height and goes
    // back down; a dismissible one follows a drag down and closes past a quarter of its height or on a fling, else
    // springs back (kb PHN-623). Under Reduce Motion it only fades. At rest (or with no switch) it is drawn as before.
    @Environment(\.motionPresence) private var presence
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var drag: CGFloat = 0
    @State private var panelHeight: CGFloat = 1

    public var body: some View {
        let p = presence?.value ?? 1
        let still = presence == nil || reduce
        let pulled = drag
        ZStack(alignment: .bottom) {
            Color.black.opacity(FerbMotion.scrim)
                .opacity(min(1, max(0, p)))
                .contentShape(Rectangle())
                .onTapGesture { onDismiss?() }
                .accessibilityHidden(onDismiss == nil)
                .accessibilityAddTraits(.isButton)
            VStack(alignment: .leading, spacing: 0) {
                Capsule().fill(PhoneTone.grabber).frame(width: 36, height: 5).frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, grabberGap)
                    .accessibilityHidden(true)
                content
            }
            .padding(.horizontal, 22)
            .padding(.bottom, lift > 0 ? 22 : max(22, bottomInset - 4))
            .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.sheet))
            .compositingGroup()
            .shadow(color: .black.opacity(0.25), radius: 30, y: 10)
            .padding(.horizontal, 8)
            .padding(.bottom, 8 + lift)
            .opacity(still ? min(1, max(0, p)) : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = max(1, $0) }
            .visualEffect { view, proxy in
                view.offset(y: still ? 0 : (1 - p) * proxy.size.height + pulled)
            }
            .gesture(dismissDrag, including: onDismiss == nil || presence == nil ? .subviews : .all)
            .accessibilityAddTraits(.isModal)
            .padding(.top, topRoom)
        }
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in drag = max(0, v.translation.height) }
            .onEnded { v in
                if drag > panelHeight * FerbMotion.dismissFraction || v.velocity.height > FerbMotion.dismissVelocity {
                    onDismiss?()
                } else {
                    withAnimation(FerbMotion.sheet.animation) { drag = 0 }
                }
            }
    }
}

/// A sheet's leading icon: the thing it is about, in a quiet tile (an amber dot while it asks).
public struct SheetIcon: View {
    let symbol: String
    var asking = true
    public init(symbol: String, asking: Bool = true) { self.symbol = symbol; self.asking = asking }
    public var body: some View {
        Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(.black)
            .frame(width: 46, height: 46)
            .background(PhoneTone.paperFill, in: PhoneRadius.shape(PhoneRadius.chip + 2))
            .overlay(alignment: .topTrailing) {
                if asking { Circle().fill(PhoneTone.amber).frame(width: 12, height: 12).overlay(Circle().stroke(.white, lineWidth: 3)).offset(x: 3, y: -3) }
            }
    }
}

public struct CloseButton: View {
    var onClick: (() -> Void)?
    public init(onClick: (() -> Void)? = nil) { self.onClick = onClick }
    public var body: some View {
        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
            .frame(width: 32, height: 32).background(PhoneTone.paperFill, in: Circle())
            .frame(width: PhoneMetric.hitTarget, height: PhoneMetric.hitTarget)
            .contentShape(Circle())
            .pressable(onClick, label: "Close")
    }
}

/// Phone.swift `PhoneSwitch`: black when on (the phone has no blue), a white knob with a soft shadow, on the panel's
/// spring (PHN-621).
public struct PhoneSwitch: View {
    var on = true
    /// With it the switch turns on a tap.
    var onChange: ((Bool) -> Void)?
    var label: String?
    public init(on: Bool = true, onChange: ((Bool) -> Void)? = nil, label: String? = nil) {
        self.on = on
        self.onChange = onChange
        self.label = label
    }
    public var body: some View {
        Capsule().fill(on ? Ink.black : PhoneTone.switchOff)
            .frame(width: 50, height: 30)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(.white).padding(3).shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            }
            .animation(KitMotion.panel, value: on)
            .contentShape(Capsule())
            .onTapGesture { onChange?(!on) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label ?? ""))
            .accessibilityValue(Text(on ? "On" : "Off"))
            .accessibilityAddTraits(onChange == nil ? [] : .isButton)
    }
}

/// The lab's name for the switch.
public typealias Switch = PhoneSwitch
