import SwiftUI

// The connection control in the top bar and its sheet (kb PHN-751, PHN-752; Android's TopBar.kt LinkMark, Connection,
// ConnectionButton and SheetScreens.kt ConnectionSheet).

/// How the link to the Mac stands, as the top bar's connection control shows it (kb PHN-751): connecting (the design's
/// turning arc, as FERB.app shows "Connecting to FERB…"), connected by its path (a quiet solid dot: white directly,
/// white with a ring through his own relay, grey through the shared relay), or can't reach (an amber lamp, only after
/// connecting has really failed).
public enum LinkMark: Sendable { case connecting, direct, ownRelay, sharedRelay, unreachable }

/// The connection control: its mark, what VoiceOver says (`label`) and its tap (the connection sheet).
public struct Connection {
    public let mark: LinkMark
    public let label: String
    public let onClick: (() -> Void)?
    public init(mark: LinkMark, label: String, onClick: (() -> Void)?) {
        self.mark = mark
        self.label = label
        self.onClick = onClick
    }
}

private struct ConnectionKey: EnvironmentKey { static let defaultValue: Connection? = nil }

public extension EnvironmentValues {
    /// The connection control every page's top bar shows beside the profile button (kb PHN-751); nil: no control.
    var connection: Connection? {
        get { self[ConnectionKey.self] }
        set { self[ConnectionKey.self] = newValue }
    }
}

/// The connection control (kb PHN-751): the profile button's round, with the link's mark in it.
public struct ConnectionButton: View {
    let c: Connection
    public init(_ c: Connection) { self.c = c }
    @Environment(\.ferbSurface) private var surface
    public var body: some View {
        LinkMarkView(c.mark, size: 22)
            .frame(width: TopBar.height, height: TopBar.height)
            .background(surface, in: Circle())
            .pressable(c.onClick, label: c.label)
            .accessibilityLabel(Text(c.label))
    }
}

/// The connection's row on the profile page (PHN-801): the link's mark in a black round, the state, the path, and the
/// connection sheet on a tap (Try again, the relay, the Mac tab). Android's ConnectionRow.
public struct ConnectionRow: View {
    let mark: LinkMark
    let state: String
    let path: String?
    let onClick: (() -> Void)?
    public init(mark: LinkMark, state: String, path: String?, onClick: (() -> Void)?) {
        self.mark = mark
        self.state = state
        self.path = path
        self.onClick = onClick
    }
    public var body: some View {
        CardRow(title: state, detail: path, onClick: onClick) {
            LinkMarkView(mark, size: 26).background(Ink.black, in: Circle())
        } trailing: { Opens() }
    }
}

/// The link's mark (the top bar exhibit's `LinkMark`, PHN-801): five states, each with its own shape as well as its colour,
/// so they read at a glance and without colour: a green dot (direct), a green dot in a ring (his own relay), a green ring
/// (the shared relay: it works, big files wait), the spinner (connecting), an amber "!" (can't reach). `size` is the
/// whole mark's (a round of FERB's surface holds it where it sits on something).
public struct LinkMarkView: View {
    let mark: LinkMark
    let size: CGFloat
    public init(_ mark: LinkMark, size: CGFloat) { self.mark = mark; self.size = size }
    public var body: some View {
        ZStack {
            switch mark {
            case .direct:
                Circle().fill(Lamp.green).frame(width: size * 0.5, height: size * 0.5)
            case .ownRelay:
                ZStack {
                    Circle().strokeBorder(Lamp.green, lineWidth: max(1.2, size * 0.075)).frame(width: size * 0.72, height: size * 0.72)
                    Circle().fill(Lamp.green).frame(width: size * 0.32, height: size * 0.32)
                }
            case .sharedRelay:
                Circle().strokeBorder(Lamp.green, lineWidth: max(1.5, size * 0.1)).frame(width: size * 0.52, height: size * 0.52)
            case .connecting:
                Spin(size: size * 0.56, color: .white)
            case .unreachable:
                Text("!").font(.system(size: size * 0.5, weight: .heavy)).foregroundStyle(.black)
                    .frame(width: size * 0.66, height: size * 0.66).background(PhoneTone.amber, in: Circle())
            }
        }
        .frame(width: size, height: size)
        .animation(KitMotion.quick, value: mark)
    }
}

/// The connection sheet (kb PHN-752): which Mac, how the link stands in plain words with its mark, the path and what it
/// means for him (on the shared relay, the relay sheet's own list of what works there), the link's own words for why
/// it can't connect, Try again while it isn't connected, and the way to the Mac tab for the rest.
public struct ConnectionSheet: View {
    let mac: String
    let mark: LinkMark
    let state: String
    let path: String?
    let reason: String?
    let relay: RelayCopy?
    let tryAgain: String?
    let onTryAgain: (() -> Void)?
    let more: String
    let onMore: () -> Void
    let insets: PhoneInsets
    let onClose: (() -> Void)?

    public init(mac: String, mark: LinkMark, state: String, path: String?, reason: String?, relay: RelayCopy?, tryAgain: String?,
                onTryAgain: (() -> Void)?, more: String, onMore: @escaping () -> Void, insets: PhoneInsets = .lab, onClose: (() -> Void)? = nil) {
        self.mac = mac
        self.mark = mark
        self.state = state
        self.path = path
        self.reason = reason
        self.relay = relay
        self.tryAgain = tryAgain
        self.onTryAgain = onTryAgain
        self.more = more
        self.onMore = onMore
        self.insets = insets
        self.onClose = onClose
    }

    public var body: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: onClose) {
            SheetTitle(mac, onClose: onClose)
            HStack(spacing: 10) {
                LinkMarkView(mark, size: 28).background(Ink.black, in: Circle())
                Text(state).phone(.heading, Ink.black)
            }
            .accessibilityElement(children: .combine)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let path { line(path) }
            if let reason { line(reason) }
            if let relay {
                VStack(spacing: 0) {
                    ForEach(Array(relay.works.enumerated()), id: \.offset) { i, w in
                        if i > 0 { Rectangle().fill(Ink.line).frame(height: 1) }
                        HStack {
                            Text(w.what).phone(.body, Ink.black)
                            Spacer()
                            Text(w.how).phone(.body, Ink.detail)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .accessibilityElement(children: .combine)
                    }
                }
                .background(Ink.fill, in: PhoneRadius.shape(PhoneRadius.inner))
                .padding(.top, 14)
            }
            VStack(spacing: 10) {
                if let tryAgain { Pill(title: tryAgain, kind: .black, onClick: onTryAgain) }
                Pill(title: more, kind: .grey, onClick: onMore)
            }
            .padding(.top, 18)
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).phone(.body, Ink.detail).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
    }
}
