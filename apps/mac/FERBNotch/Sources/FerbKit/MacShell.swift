import SwiftUI

// The Mac's two homes for FERB: the notch, and the one window. Both are the same black frosted glass, so the
// window reads as the notch grown large (APP-626).

// MARK: The notch

/// The open notch: one black shape grown out of the camera housing. A pure black band under the camera
/// dissolves into frost (APP-551). The title row sits either side of the housing; only the body scales in when
/// it opens, the header only fades (APP-556).
public struct NotchPanel<Controls: View, Content: View>: View {
    public var width: CGFloat
    public var mood: Mood
    /// The camera housing's size, so the title row clears it.
    public var housing: CGSize
    @ViewBuilder public var controls: Controls
    @ViewBuilder public var content: Content

    public init(width: CGFloat = Metric.chatWidth, mood: Mood = .ready, housing: CGSize = CGSize(width: 185, height: 32),
                @ViewBuilder controls: () -> Controls = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.width = width
        self.mood = mood
        self.housing = housing
        self.controls = controls()
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Wordmark(mood: mood).padding(.leading, Space.xl)
                Spacer(minLength: housing.width)
                HStack(spacing: Space.xs) { controls }.padding(.trailing, Space.l)
            }
            .frame(height: housing.height + 6)
            content
                .padding(.horizontal, Metric.chatSide)
                .padding(.top, Space.s)
                .padding(.bottom, Space.l)
        }
        .frame(width: width + 2 * 8)
        .background { Frost(band: housing.height + 10).clipShape(NotchShape()) }
        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
    }
}

/// The closed notch saying something: one black shape the height of the housing, grown sideways, round only at
/// its outer lower corners (APP-771). The left ear holds a glyph or lamp, the right ear a few words or digits.
public struct NotchEars<Left: View, Right: View>: View {
    public var housing: CGSize
    public var ear: CGFloat
    @ViewBuilder public var left: Left
    @ViewBuilder public var right: Right

    public init(housing: CGSize = CGSize(width: 185, height: 32), ear: CGFloat = 44,
                @ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right) {
        self.housing = housing
        self.ear = ear
        self.left = left()
        self.right = right()
    }

    public var body: some View {
        HStack(spacing: 0) {
            // Each ear keeps its room even when it holds nothing, so the notch stays centred on the camera.
            ZStack { left }.frame(width: ear)
            Color.clear.frame(width: housing.width)
            ZStack { right }.frame(width: ear)
        }
        .frame(height: housing.height)
        .padding(.horizontal, 6)
        .background(.black, in: NotchShape(shoulder: 6, bottom: 11))
        .animation(Motion.panel, value: ear)
    }
}

/// The pill FERB rests in at a screen edge when it is not in the notch (58 by 30, APP-711). Its lamp is the
/// same lamp as the title's dot.
public struct EdgePill: View {
    public var mood: Mood
    public var hovered: Bool
    public init(_ mood: Mood = .ready, hovered: Bool = false) {
        self.mood = mood
        self.hovered = hovered
    }
    public var body: some View {
        FerbGlyph(height: 14) {
            LampDot(mood == .ready ? Tone.text : mood.lamp, size: 5, glow: mood != .ready, breathing: mood == .working)
        }
        .frame(width: 58, height: 30)
        .background(hovered ? Tone.ink3 : .black, in: Capsule())
        .animation(Motion.hover, value: hovered)
        .accessibilityLabel("FERB, \(mood.word)")
    }
}

/// FERB in the menu bar: the logo's own f and dot at the size of the system's icons (APP-964). The dot alone
/// carries the state (APP-961, APP-747): a ring while working, filled amber for a question, green when done.
public struct MenuBarGlyph: View {
    public var mood: Mood
    public init(_ mood: Mood = .ready) { self.mood = mood }
    public var body: some View {
        FerbGlyph(height: 13.25, color: .white.opacity(0.92)) {
            Group {
                switch mood {
                case .working: Spinner(size: 7, color: Lamp.amber)
                case .ready, .listening: Circle().fill(.white.opacity(0.92)).frame(width: 4, height: 4)
                case .paused: Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.2).frame(width: 5, height: 5)
                default: Circle().fill(mood.lamp).frame(width: 5.5, height: 5.5)
                }
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel("FERB, \(mood.word)")
    }
}

// MARK: The window

/// FERB's window: black glass like the notch, lighter toward the content so pages are readable (APP-631), and
/// a sidebar that is part of the same sheet of glass, with no line between it and the page (APP-632).
public struct WindowShell<Sidebar: View, Detail: View>: View {
    public var size: CGSize
    /// What FERB is doing, at the sidebar's foot.
    public var status: SidebarStatus? = SidebarStatus(.working, "Working on 1 task", "Nothing is waiting for you")
    @ViewBuilder public var sidebar: Sidebar
    @ViewBuilder public var detail: Detail

    public init(size: CGSize = CGSize(width: 1020, height: 760), @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.size = size
        self.sidebar = sidebar()
        self.detail = detail()
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) {
                        Circle().fill(Color(hex: $0)).frame(width: 12, height: 12)
                    }
                }
                .padding(.leading, 18).padding(.top, 18).padding(.bottom, Space.l)
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 2) { sidebar }.padding(.horizontal, Space.m).padding(.bottom, Space.l)
                }
                if let status { status.padding(.horizontal, 18).padding(.bottom, 18) }
            }
            .frame(width: 224)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: size.width, height: size.height)
        .background {
            ZStack {
                Frost(top: 0.80, bottom: 0.66)
                // The page side is one step lighter, fading in from the sidebar with no edge.
                LinearGradient(stops: [.init(color: .clear, location: 0.12), .init(color: Tone.text.opacity(0.035), location: 0.34)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .clipShape(Radius.shape(Radius.window))
        .shadow(color: .black.opacity(0.5), radius: 40, y: 20)
        .environment(\.colorScheme, .dark)
    }
}

public struct SidebarHeading: View {
    public var title: String
    public init(_ title: String) { self.title = title }
    public var body: some View {
        Text(title).ink(.caption, weight: .medium, .faint)
            .padding(.leading, Space.s).padding(.top, Space.l).padding(.bottom, Space.xs)
    }
}

public struct SidebarRow: View {
    public var symbol: String
    public var title: String
    public var selected: Bool
    /// A count or a lamp at the row's end: tasks waiting, a page that needs the owner.
    public var badge: String?
    public var lamp: Color?
    @State private var hovered = false

    public init(_ symbol: String, _ title: String, selected: Bool = false, badge: String? = nil, lamp: Color? = nil) {
        self.symbol = symbol
        self.title = title
        self.selected = selected
        self.badge = badge
        self.lamp = lamp
    }

    public var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? Tone.text : Tone.textDim).frame(width: 20)
            Text(title).font(.system(size: 13)).foregroundStyle(selected ? Tone.text : Tone.textDim)
            Spacer(minLength: 0)
            if let lamp { LampDot(lamp, size: 6) }
            if let badge { Text(badge).ink(.caption, .faint).monospacedDigit() }
        }
        .padding(.horizontal, Space.s)
        .frame(height: 30)
        .background(selected ? Tone.fill2 : (hovered ? Tone.fill0 : .clear), in: Radius.shape(Radius.control))
        .contentShape(Rectangle())
        .ferbHover(pointing: true) { hovered = $0 }
        .animation(Motion.hover, value: hovered)
    }
}

/// A page of the window: its title, one line about it, and its content in a column that stays readable.
public struct Page<Trailing: View, Content: View>: View {
    public var title: String
    public var subtitle: String
    @ViewBuilder public var trailing: Trailing
    @ViewBuilder public var content: Content

    public init(_ title: String, _ subtitle: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() },
                @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
        self.content = content()
    }

    public var body: some View {
        ScrollView(showsIndicators: true) {
            VStack(alignment: .leading, spacing: Space.xl) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).ink(.display)
                        Text(subtitle).ink(.body, .dim)
                    }
                    Spacer()
                    trailing
                }
                content
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, Space.xxl)
            .padding(.top, 28)
            .padding(.bottom, Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Settings

/// A group of settings: a plain title in sentence case, soft rounded rows with hairlines between them, and a
/// footer for the one thing worth explaining. Laid out as the Mac's own System Settings is, on FERB's glass.
public struct SettingsGroup<Rows: View>: View {
    public var title: String?
    public var footer: String?
    @ViewBuilder public var rows: Rows

    public init(_ title: String? = nil, footer: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.footer = footer
        self.rows = rows()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let title { Text(title).ink(.strong).padding(.leading, Space.xs) }
            Divided { rows }
                .padding(.horizontal, Space.m)
                .background(Tone.fill1, in: Radius.shape(Radius.group))
            if let footer {
                Text(footer).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true).padding(.leading, Space.xs)
            }
        }
    }
}

/// One setting: its name, at most one line about it, and its control at the end. A status in words can sit
/// before the control ("On", "Not asked yet", APP-884), and "Saved" appears there when it changes.
public struct SettingRow<Control: View>: View {
    public var title: String
    public var detail: String?
    public var symbol: String?
    /// Shown under the row in red when the change couldn't be saved.
    public var problem: String?
    @ViewBuilder public var control: Control

    public init(_ title: String, detail: String? = nil, symbol: String? = nil, problem: String? = nil,
                @ViewBuilder control: () -> Control = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.problem = problem
        self.control = control()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: Space.m) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Tone.textDim).frame(width: 20)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).ink(.body)
                    if let detail { Text(detail).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: Space.m)
                control
            }
            if let problem {
                Text(problem).ink(.caption, color: Lamp.redSoft).transition(.arrive)
            }
        }
        .padding(.vertical, 9)
        .frame(minHeight: 38)
        .animation(Motion.enter, value: problem)
    }
}

/// A value shown in words at a row's end: a version, a status, "On".
public struct RowValue: View {
    public var text: String
    public var color: Color
    public init(_ text: String, color: Color = Tone.textDim) {
        self.text = text
        self.color = color
    }
    public var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(color).monospacedDigit()
            .contentTransition(.opacity).animation(Motion.quick, value: text)
    }
}

/// A small section label inside a page, where a group title would be too loud.
public struct Overline: View {
    public var text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).ink(.caption, weight: .medium, .faint) }
}

// MARK: - Settings, the calm way
//
// After the glass lab's Settings (owner, 3 December: "better formatted and kept"; the grouped pages were "too
// crowded and too much cognitive overload" and "too ambiguous"). One Settings place in the sidebar, its parts as
// tabs across the top, and each tab a short list on one surface. The rules that keep it calm:
//   · a row is a name, at most ONE line under it, and ONE control at its end;
//   · the line under the name is also where the row answers ("Saved", "Couldn’t save…"), so a row never grows;
//   · a card holds five rows at most and a tab three cards at most; anything more is behind a row with a chevron;
//   · no group titles unless two cards could be mistaken for each other, and then a small caption, not a heading;
//   · the current choice is the control's own value. Never a status sentence beside a button that repeats it.

/// The parts of Settings, as one bar across the top of the page.
public struct SettingsTabs: View {
    public static let all = ["In place", "General", "Notch", "Sound", "AI", "Browsers", "Permissions", "Phone", "Data", "About"]
    public var chosen: String
    /// Tabs with something that needs the owner: a small amber lamp after the name.
    public var lamps: Set<String>
    public var hovered: String?
    /// What a click on a tab does. Nil draws the bar as a picture (the lab's stills).
    public var onChoose: ((String) -> Void)?
    @State private var pointer: String?
    @Namespace private var space

    public init(_ chosen: String, lamps: Set<String> = [], hovered: String? = nil, onChoose: ((String) -> Void)? = nil) {
        self.chosen = chosen
        self.lamps = lamps
        self.hovered = hovered
        self.onChoose = onChoose
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.all, id: \.self) { tab in
                let lit = tab == hovered || tab == pointer
                Button { onChoose?(tab) } label: {
                    HStack(spacing: 5) {
                        Text(tab).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(tab == chosen || lit ? Tone.text : Tone.textDim)
                        if lamps.contains(tab) { LampDot(Lamp.amber, size: 5) }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: Metric.control - 4)
                    .background {
                        if tab == chosen { Radius.shape(Radius.control - 2).fill(Tone.fill3).matchedGeometryEffect(id: "tab", in: space) }
                        else if lit { Radius.shape(Radius.control - 2).fill(Tone.fill1) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(SinkOnly())
                .ferbHover(pointing: true, label: "tab") { inside in
                    if inside { pointer = tab } else if pointer == tab { pointer = nil }
                }
                .animation(Motion.hover, value: lit)
                .accessibilityAddTraits(tab == chosen ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(.black.opacity(0.22), in: Radius.shape(Radius.control))
        .animation(Motion.panel, value: chosen)
    }
}

/// A short list on one surface, hairlines between its rows. The only container a Settings tab uses.
public struct ListCard<Rows: View>: View {
    public var caption: String?
    public var tint: CardTint
    @ViewBuilder public var rows: Rows

    public init(_ caption: String? = nil, tint: CardTint = .none, @ViewBuilder rows: () -> Rows) {
        self.caption = caption
        self.tint = tint
        self.rows = rows()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let caption { Text(caption).ink(.caption, weight: .medium, .faint).padding(.leading, 14) }
            Divided { rows }
                .padding(.leading, 14)
                .background(tint == .none ? Tone.fill1 : tint.fill, in: Radius.shape(Radius.group))
        }
    }
}

/// What the line under a row's name is saying.
public enum RowNote: Equatable {
    case plain(String)
    /// The row just did what was asked.
    case done(String)
    case failed(String)
    /// This row wants the owner.
    case asks(String)
    case working(String)
}

/// One setting: its name, its line under it, one control at its end. 44 points tall, 52 with a line, and taller when
/// its words need more: they wrap and the row grows, never cut (owner, 2026-12-04, APP-1174).
public struct ListRow<Control: View>: View {
    public var title: String
    public var note: RowNote?
    public var dimmed: Bool
    @ViewBuilder public var control: Control

    public init(_ title: String, _ note: String? = nil, dimmed: Bool = false, @ViewBuilder control: () -> Control = { EmptyView() }) {
        self.title = title
        self.note = note.map { .plain($0) }
        self.dimmed = dimmed
        self.control = control()
    }

    public init(_ title: String, note: RowNote?, dimmed: Bool = false, @ViewBuilder control: () -> Control = { EmptyView() }) {
        self.title = title
        self.note = note
        self.dimmed = dimmed
        self.control = control()
    }

    public var body: some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).ink(.body, dimmed ? .dim : .primary).fixedSize(horizontal: false, vertical: true)
                if let note {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if case .done = note { Tick(size: 9, color: Lamp.green) }
                        Text(words(note)).ink(.note, color: color(note)).fixedSize(horizontal: false, vertical: true)
                        if case .working = note { Spinner(size: 9, color: Tone.textFaint) }
                    }
                    .transition(.swap)
                    .id(words(note))
                }
            }
            Spacer(minLength: Space.m)
            control
        }
        .padding(.trailing, 14)
        .padding(.vertical, Space.s + 1)
        .frame(minHeight: note == nil ? 44 : 52)
        .animation(Motion.quick, value: note)
    }

    private func words(_ note: RowNote) -> String {
        switch note {
        case .plain(let w), .done(let w), .failed(let w), .asks(let w), .working(let w): return w
        }
    }

    private func color(_ note: RowNote) -> Color {
        switch note {
        case .plain, .working: return Tone.textFaint
        case .done: return Tone.textDim
        case .failed: return Lamp.redSoft
        case .asks: return Lamp.amber
        }
    }
}

/// A row's end that leads further in: the current value, then a chevron.
public struct RowChevron: View {
    public var value: String?
    public init(_ value: String? = nil) { self.value = value }
    public var body: some View {
        HStack(spacing: 6) {
            if let value { Text(value).ink(.body, .dim).lineLimit(1) }
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Tone.textFaint)
        }
    }
}

/// A pop-up at a row's end showing its current value, as the Mac draws one.
public struct RowMenu: View {
    public var value: String
    public var open: Bool
    public init(_ value: String, open: Bool = false) {
        self.value = value
        self.open = open
    }
    public var body: some View {
        Hoverable(radius: Radius.control, rest: open ? Tone.fill3 : Tone.fill2) { _ in
            HStack(spacing: 6) {
                Text(value).font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.text).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Tone.textFaint)
            }
            .padding(.horizontal, 10)
            .frame(height: Metric.control - 2)
        }
    }
}

/// The way back from a page one step inside a tab.
public struct BackLink: View {
    public var to: String
    public var title: String
    public var action: () -> Void
    public init(to: String, title: String, action: @escaping () -> Void = {}) {
        self.to = to
        self.title = title
        self.action = action
    }
    public var body: some View {
        HStack(spacing: Space.s) {
            Hoverable(radius: Radius.control, action: action) { _ in
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                    Text(to).font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Tone.textDim)
                .padding(.horizontal, 8)
                .frame(height: Metric.control - 4)
            }
            .keyboardShortcut("[", modifiers: .command)
            .accessibilityLabel("Back to \(to)")
            Text(title).ink(.strong)
        }
    }
}

/// The foot of the sidebar: FERB's mark and what it is doing, in two short lines.
public struct SidebarStatus: View {
    public var mood: Mood
    public var line: String
    public var detail: String?
    public init(_ mood: Mood = .ready, _ line: String, _ detail: String? = nil) {
        self.mood = mood
        self.line = line
        self.detail = detail
    }
    public var body: some View {
        HStack(spacing: 9) {
            FerbMark(size: 26, mood: mood)
            VStack(alignment: .leading, spacing: 1) {
                Text(line).ink(.note, .dim).lineLimit(1)
                if let detail { Text(detail).ink(.caption, .faint).lineLimit(1) }
            }
        }
    }
}
