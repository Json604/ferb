import SwiftUI

// NOT FROM THE LAB. The temporary chat (the owner, 2026-11-23: "the same small icon that turned it on turns it off",
// as ChatGPT's and Claude's apps): one chat the Mac holds in memory only, with no prior context. The same dashed
// bubble on FERB.app and both phones, in the chat tab's top bar beside the profile button. Words are the app's.

/// The temporary chat's mark (the redesign's top bar exhibit, as Android's Temporary.kt draws it): a dashed rounded
/// square 20 by 16 in a 22 box, its corners 7 but the lower left 2, a hint of a bubble's tail. Drawn in any square frame
/// at that scale.
public struct DashedBubbleShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 22
        let line = 1.6 * k
        let w = 20 * k - line, h = 16 * k - line
        let box = CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        let r = 7 * k - line / 2, tail = max(0, 2 * k - line / 2)
        return Path(roundedRect: box, cornerRadii: RectangleCornerRadii(topLeading: r, bottomLeading: tail, bottomTrailing: r, topTrailing: r),
                    style: .continuous)
    }
}

/// The dashed bubble at `size` wide (FERB.app's DashedBubbleGlyph): the outline alone while off; filled, its dashes
/// still showing over the fill, while on. `ink` draws the dashes, `fill` fills it.
public struct DashedBubble: View {
    let on: Bool
    let size: CGFloat
    let ink: Color
    let fill: Color
    public init(on: Bool, size: CGFloat = 20, ink: Color = Ink.white, fill: Color = Ink.black) {
        self.on = on
        self.size = size
        self.ink = ink
        self.fill = fill
    }
    public static let dash: [CGFloat] = [3, 3.2]
    public var body: some View {
        let k = size / 22
        ZStack {
            if on { DashedBubbleShape().fill(fill) }
            DashedBubbleShape().stroke(ink, style: StrokeStyle(lineWidth: 1.6 * k, lineCap: .round, dash: Self.dash.map { $0 * k }))
        }
        .frame(width: size, height: size)
    }
}

/// The temporary chat's switch for the top bar: off, the dashed outline on the bar's dark circle; on, the circle takes
/// the bar's accent (white, as the chosen tab's pill) and the bubble is filled black with its white dashes showing.
public struct TemporaryToggle {
    public let on: Bool
    /// "Temporary chat" while off, "End temporary chat" while on (the app's strings).
    public let label: String
    public let busy: Bool
    /// The folded bar's menu button's words ("More", kb PHN-820): the bar folds only where this bubble is.
    public let menuLabel: String
    public let action: () -> Void

    public init(on: Bool, label: String, busy: Bool = false, menuLabel: String = "More", action: @escaping () -> Void) {
        self.on = on
        self.label = label
        self.busy = busy
        self.menuLabel = menuLabel
        self.action = action
    }
}

/// The dashed bubble's button (44 round, the profile button's size; Phone.swift PhoneTopBar): off, the dashed outline on
/// FERB's surface; on, a white circle with the bubble's dashes in black; while a toggle is on its way, the spinner.
public struct TemporaryButton: View {
    let on: Bool
    var busy = false
    @Environment(\.ferbSurface) private var surface
    public init(on: Bool, busy: Bool = false) { self.on = on; self.busy = busy }

    public var body: some View {
        ZStack {
            if busy {
                Spin(size: 16, color: on ? Ink.black : Ink.white).transition(.opacity)
            } else {
                DashedBubble(on: false, size: 22, ink: on ? Ink.black : Ink.white).transition(.opacity)
            }
        }
        .frame(width: TopBar.height, height: TopBar.height)
        .background(on ? Ink.white : surface, in: Circle())
        .animation(KitMotion.quick, value: on)
        .animation(KitMotion.quick, value: busy)
    }
}

/// The line at the top of a temporary chat: what it is, on FERB's small dark capsule (PHN-660's size and place).
public struct TemporaryBanner: View {
    let text: String
    @Environment(\.ferbSurface) private var surface
    public init(_ text: String) { self.text = text }
    public var body: some View {
        HStack(spacing: 8) {
            DashedBubble(on: false, size: 15)
            Text(text).phone(.status, Ink.white).lineSpacing(1).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 8)
        .background(surface, in: PhoneRadius.shape(17))
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

/// An empty temporary chat: one quiet line where the conversation will be, in the sky's own ink.
public struct TemporaryEmpty: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { SkyNote(text) }
}

// MARK: the top bar giving way (the owner, 2026-11-23, kb PHN-820: "jsut pack them in a good looking hamburger icon if
// theres no space ... adjust based on that, contracat if really no space")

/// How the top bar fits its width, in order of giving way: `normal` (the chosen tab's name, the other tabs at least 36,
/// the temporary bubble on the chat tab, the profile button); `folded` (the bubble and the profile button in one menu
/// button); `contracted` (the chosen tab drops its name too). A pure function of the bar's width (the window less the
/// safe area's sides and the bar's margins) and the chosen tab's measured name, as Android's.
public struct TopBarLayout: Equatable, Sendable {
    public enum Mode: Sendable { case normal, folded, contracted }
    public let mode: Mode
    /// Each unchosen tab's width: the lab's 46 at most; under 36 only where nothing more can give way.
    public let tabWidth: CGFloat
    /// The chosen tab shows its name.
    public var named: Bool { mode != .contracted }
    /// The round buttons are folded into the menu button.
    public let menu: Bool

    public static let minTab: CGFloat = 36
    public static let maxTab: CGFloat = 46
    /// A round button and the gap before it (44 and 8, Phone.swift PhoneTopBar).
    public static let button: CGFloat = 44 + 8
    /// The pill's padding (4 each side) and the chosen tab without and with its name (14 each side, a 16 icon, 6, name).
    public static let pillPadding: CGFloat = 8
    public static func chosenWidth(name: CGFloat?) -> CGFloat { name.map { 14 * 2 + 16 + 6 + $0 } ?? 44 }

    public init(mode: Mode, tabWidth: CGFloat, menu: Bool) {
        self.mode = mode
        self.tabWidth = tabWidth
        self.menu = menu
    }

    /// `width`: the bar's own width; `nameWidth`: the chosen tab's name as drawn; `temporary`: the bubble is on this bar
    /// (the chat tab). Without it there is nothing to fold: the bar contracts straight away.
    public static func of(width: CGFloat, nameWidth: CGFloat, temporary: Bool, tabs: Int = PhoneTab.allCases.count) -> TopBarLayout {
        func tab(_ chosen: CGFloat, buttons: Int) -> CGFloat {
            ((width - pillPadding - CGFloat(buttons) * button - chosen) / CGFloat(tabs - 1)).rounded(.down)
        }
        let named = chosenWidth(name: nameWidth)
        let normal = tab(named, buttons: temporary ? 2 : 1)
        if normal >= minTab { return TopBarLayout(mode: .normal, tabWidth: min(maxTab, normal), menu: false) }
        if temporary {
            let folded = tab(named, buttons: 1)
            if folded >= minTab { return TopBarLayout(mode: .folded, tabWidth: min(maxTab, folded), menu: true) }
        }
        let bare = tab(chosenWidth(name: nil), buttons: 1)
        return TopBarLayout(mode: .contracted, tabWidth: min(maxTab, max(minTab, bare)), menu: temporary)
    }
}

/// Three lines, 18 wide, 2 thick, round caps, 5 apart, centred (the same on both phones).
public struct HamburgerShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        var p = Path()
        for dy in [-7.0, 0, 7] {
            let y = rect.midY + dy
            p.move(to: CGPoint(x: rect.midX - 9, y: y))
            p.addLine(to: CGPoint(x: rect.midX + 9, y: y))
        }
        return p
    }
}

/// The folded bar's one round button (Kit+Phone.swift ShellBar's menu button): three lines on FERB's surface (black on
/// white while the temporary chat is on), with the link's badge where the profile button has it.
public struct TopBarMenuButton: View {
    let temporaryOn: Bool
    let mark: LinkMark?
    @Environment(\.ferbSurface) private var surface
    public init(temporaryOn: Bool, mark: LinkMark?) {
        self.temporaryOn = temporaryOn
        self.mark = mark
    }
    public var body: some View {
        HamburgerShape().stroke(temporaryOn ? Ink.black : Ink.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: TopBar.height, height: TopBar.height)
            .background(temporaryOn ? Ink.white : surface, in: Circle())
            .overlay(alignment: .bottomTrailing) {
                if let mark { LinkBadge(mark).offset(x: 2, y: 2) }
            }
            .overlay(alignment: .topLeading) {
                if temporaryOn { Color.clear.frame(width: 1, height: 1).accessibilityIdentifier("top-bar-menu-temporary") }
            }
    }
}

/// What the folded menu button opens (Kit+Phone.swift `BarMenu`): the temporary chat and this phone, each a full-width
/// row with its state in words, on FERB's dark card.
public struct TopBarMenu: View {
    let temporary: TemporaryToggle
    let profile: String
    let connection: String?
    var mark: LinkMark?
    let onTemporary: () -> Void
    let onProfile: (() -> Void)?
    @Environment(\.ferbSurface) private var surface

    public init(temporary: TemporaryToggle, profile: String, connection: String?, mark: LinkMark? = nil, onTemporary: @escaping () -> Void,
                onProfile: (() -> Void)?) {
        self.temporary = temporary
        self.profile = profile
        self.connection = connection
        self.mark = mark
        self.onTemporary = onTemporary
        self.onProfile = onProfile
    }

    public var body: some View {
        VStack(spacing: 0) {
            row(icon: AnyView(temporaryIcon), title: temporary.label, detail: nil, detailTone: PhoneTone.onFerbDim,
                action: temporary.busy ? nil : onTemporary)
                .accessibilityIdentifier("top-bar-menu-temporary-row")
            Rectangle().fill(PhoneTone.ferbLine).frame(height: 1).padding(.leading, 66)
            row(icon: AnyView(profileIcon), title: profile, detail: connection,
                detailTone: mark == .unreachable ? PhoneTone.amber : PhoneTone.onFerbDim, action: onProfile)
                .accessibilityIdentifier("top-bar-menu-profile-row")
        }
        .padding(6)
        .frame(width: 280)
        .background(surface, in: PhoneRadius.shape(PhoneRadius.card))
        .shadow(color: .black.opacity(0.3), radius: 22, y: 10)
    }

    private var temporaryIcon: some View {
        ZStack {
            if temporary.busy {
                Spin(size: 14, color: temporary.on ? Ink.black : Ink.white)
            } else {
                DashedBubble(on: false, size: 20, ink: temporary.on ? Ink.black : Ink.white)
            }
        }
        .frame(width: 40, height: 40)
        .background(temporary.on ? Ink.white : PhoneTone.ferbFill, in: Circle())
    }

    private var profileIcon: some View {
        Image(systemName: "person.fill").font(.system(size: 16, weight: .medium)).foregroundStyle(Ink.white)
            .frame(width: 40, height: 40).background(PhoneTone.ferbFill, in: Circle())
            .overlay(alignment: .bottomTrailing) {
                if let mark { LinkBadge(mark, size: 16).offset(x: 3, y: 3) }
            }
    }

    private func row(icon: AnyView, title: String, detail: String?, detailTone: Color, action: (() -> Void)?) -> some View {
        HStack(spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title).phone(.strong, Ink.white).lineLimit(1)
                if let detail { Text(detail).phone(.note, detailTone).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .pressable(action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
