import SwiftUI

// The redesign's sheet pieces (Kit+PhoneMore.swift `PaperSheet`, `LongSheet`, `RowStack`, `WrapRow`, `PaperProblem`,
// `PaperSaved`, `PaperWell`, `SheetWords`, `PaperField`, `PaperLoader`; Sheets.swift `SwitchRow`), copied with the lab's
// numbers onto the app's `Sheet` (its rise, drag and dim, kb PHN-623). A sheet keeps the result of its own action:
// the button becomes its progress, then a tick or a red line under what was touched (APP-1192).

/// Kit+PhoneMore.swift `PaperSheet`: the grabber, the title and what the sheet holds, 16 apart.
public struct PaperSheet<Content: View>: View {
    var title: String?
    var insets: PhoneInsets
    var onDismiss: (() -> Void)?
    var content: Content

    public init(_ title: String? = nil, insets: PhoneInsets = .lab, onDismiss: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.insets = insets
        self.onDismiss = onDismiss
        self.content = content()
    }

    public var body: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: onDismiss, grabberGap: 16, topRoom: insets.top + TopBar.height + 10) {
            VStack(alignment: .leading, spacing: 16) {
                if let title { SheetHeading(title) }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A sheet's title (`.title`, black, wrapping).
public struct SheetHeading: View {
    let title: String
    public init(_ title: String) { self.title = title }
    public var body: some View {
        Text(title).phone(.title, .black).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
}

/// Pictures of a long sheet scrolled to its end (the lab's `scrolled`): the screenshots draw what a scroll view would.
private struct LongSheetEndKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    var longSheetAtEnd: Bool { get { self[LongSheetEndKey.self] } set { self[LongSheetEndKey.self] = newValue } }
}

/// Kit+PhoneMore.swift `LongSheet`: a sheet taller than the room it has keeps its title, and its rows scroll under a
/// soft fade at the edges (the fade at the top only once it has scrolled, at the foot only while there is more).
public struct LongSheet<Content: View>: View {
    var title: String
    var insets: PhoneInsets
    var onDismiss: (() -> Void)?
    var content: Content
    @Environment(\.stillMotion) private var still
    @Environment(\.longSheetAtEnd) private var atEndShot
    @State private var offset: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var viewHeight: CGFloat = 0

    public init(_ title: String, insets: PhoneInsets = .lab, onDismiss: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.insets = insets
        self.onDismiss = onDismiss
        self.content = content()
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 12) { content }.frame(maxWidth: .infinity, alignment: .leading)
    }

    public var body: some View {
        PaperSheet(title, insets: insets, onDismiss: onDismiss) {
            ViewThatFits(in: .vertical) {
                rows
                if still != nil {
                    // a picture (ImageRenderer draws no scroll view): the rows clipped to the room, as the lab draws them
                    GeometryReader { geo in
                        rows.fixedSize(horizontal: false, vertical: true)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: atEndShot ? .bottom : .top)
                    }
                    .clipped()
                    .mask(fade(top: atEndShot, bottom: !atEndShot))
                } else {
                    ScrollView {
                        rows.background(GeometryReader { g in
                            Color.clear
                                .onAppear { contentHeight = g.size.height }
                                .onChange(of: g.frame(in: .named("long")).minY) { _, y in offset = -y }
                                .onChange(of: g.size.height) { _, h in contentHeight = h }
                        })
                    }
                    .coordinateSpace(name: "long")
                    .scrollIndicators(.visible)
                    .background(GeometryReader { g in Color.clear.onAppear { viewHeight = g.size.height }
                        .onChange(of: g.size.height) { _, h in viewHeight = h } })
                    .mask(fade(top: offset > 1, bottom: offset + viewHeight < contentHeight - 1))
                }
            }
        }
    }

    private func fade(top: Bool, bottom: Bool) -> LinearGradient {
        LinearGradient(stops: [.init(color: top ? .clear : .black, location: 0), .init(color: .black, location: 0.05),
                               .init(color: .black, location: 0.9), .init(color: bottom ? .clear : .black, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// Kit+PhoneMore.swift `PaperLine` (the hairline between rows on white).
public struct PaperHairline: View {
    public init() {}
    public var body: some View { Rectangle().fill(PhoneTone.paperLine).frame(height: 1) }
}

/// Kit+PhoneMore.swift `RowStack`: rows straight on a sheet, a hairline between each two, inset to where the words start.
public struct RowStack<Content: View>: View {
    var inset: CGFloat
    var content: Content
    public init(inset: CGFloat = 40, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.content = content()
    }
    public var body: some View {
        _VariadicView.Tree(Root(inset: inset)) { content }
    }
    private struct Root: _VariadicView_MultiViewRoot {
        let inset: CGFloat
        func body(children: _VariadicView.Children) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                    if index > 0 { PaperHairline().padding(.leading, inset) }
                    child
                }
            }
        }
    }
}

/// Kit+PhoneMore.swift `Opens`: the chevron at a row's end, with an optional value before it.
public struct RowOpens: View {
    var value: String?
    public init(_ value: String? = nil) { self.value = value }
    public var body: some View {
        HStack(spacing: 8) {
            if let value { Text(value).phone(.note, PhoneTone.onPaperFaint).monospacedDigit() }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.chevron)
        }
    }
}

/// Kit+PhoneMore.swift `WrapRow`: a row in a sheet whose title wraps instead of being cut; a tap does `onClick`.
public struct WrapRow<Leading: View, Trailing: View>: View {
    var title: String
    var detail: String?
    var danger: Bool
    var onClick: (() -> Void)?
    var leading: Leading
    var trailing: Trailing

    public init(_ title: String, detail: String? = nil, danger: Bool = false, onClick: (() -> Void)? = nil,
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
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title).phone(.strong, danger ? PhoneTone.red : .black).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .pressable(onClick)
        .accessibilityElement(children: .combine)
    }
}

public extension WrapRow where Leading == RowSymbol {
    init(_ title: String, detail: String? = nil, symbol: String, danger: Bool = false, onClick: (() -> Void)? = nil,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title, detail: detail, danger: danger, onClick: onClick, leading: { RowSymbol(symbol, danger: danger) }, trailing: trailing)
    }
}

public extension WrapRow where Leading == RowSymbol, Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, symbol: String, danger: Bool = false, onClick: (() -> Void)? = nil) {
        self.init(title, detail: detail, danger: danger, onClick: onClick, leading: { RowSymbol(symbol, danger: danger) }, trailing: { EmptyView() })
    }
}

/// WrapRow's icon: 17 points, medium, 26 wide.
public struct RowSymbol: View {
    let symbol: String
    var danger: Bool
    public init(_ symbol: String, danger: Bool = false) { self.symbol = symbol; self.danger = danger }
    public var body: some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(danger ? PhoneTone.red : .black).frame(width: 26)
    }
}

/// Sheets.swift `SwitchRow`: a row with a switch at its end; while it saves, the spinner beside a half-faded switch.
public struct SwitchRow: View {
    var title: String
    var detail: String?
    var symbol: String
    var on: Bool
    var busy: Bool
    var onChange: ((Bool) -> Void)?

    public init(title: String, detail: String? = nil, symbol: String, on: Bool, busy: Bool = false, onChange: ((Bool) -> Void)? = nil) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.on = on
        self.busy = busy
        self.onChange = onChange
    }

    public var body: some View {
        WrapRow(title, detail: detail, symbol: symbol) {
            HStack(spacing: 10) {
                if busy { Spin(size: 14, color: PhoneTone.onPaperDim) }
                PhoneSwitch(on: on, onChange: busy ? nil : onChange, label: title).opacity(busy ? 0.5 : 1)
            }
        }
        .padding(.vertical, 4)
        // the switch's own selection tick as it flips (phonemore.sheet.phone)
        .sensoryFeedback(.selection, trigger: on)
    }
}

/// Kit+PhoneMore.swift `PaperProblem`: something went wrong, said where it happened on white: red words on a faint red
/// wash, the way on (a grey pill that becomes its own progress) under them when there is one.
public struct PaperProblem: View {
    var words: String
    var action: String?
    var phase: ActionPhase
    var onAction: (() -> Void)?
    public init(_ words: String, action: String? = nil, phase: ActionPhase = .idle, onAction: (() -> Void)? = nil) {
        self.words = words
        self.action = action
        self.phase = phase
        self.onAction = onAction
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(words).phone(.note, PhoneTone.red).fixedSize(horizontal: false, vertical: true)
            if let action { PhonePill(action, look: .grey, phase: phase, height: 40, fill: false, action: onAction) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneTone.red.opacity(0.07), in: PhoneRadius.shape(PhoneRadius.chip))
        .transition(.motionItem)
    }
}

/// Kit+PhoneMore.swift `PaperSaved`: "Saved", said beside the thing that was saved, with its tick.
public struct PaperSaved: View {
    var words: String
    public init(_ words: String) { self.words = words }
    public var body: some View {
        HStack(spacing: 5) {
            Tick(size: 12, color: PhoneTone.onPaper)
            Text(words).phone(.caption, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
        }
        .transition(.motionItem)
    }
}

/// The lock-off sentence's grey chip under its switch (Sheets.swift phoneSheetBody `.lockOff`).
public struct PaperChipNote: View {
    var words: String
    public init(_ words: String) { self.words = words }
    public var body: some View {
        Text(words).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneTone.paperFill, in: PhoneRadius.shape(PhoneRadius.chip))
            .transition(.motionItem)
    }
}

/// Kit+PhoneMore.swift `SheetWords`: a sheet's words under its title.
public struct SheetWords: View {
    var text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).phone(.body, PhoneTone.onPaperDim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
}

/// Kit+PhoneMore.swift `PaperWell`: the grey rounded block of a sheet's inner group (a choice box, a table).
public struct PaperWell<Content: View>: View {
    var content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneTone.paperFill, in: PhoneRadius.shape(PhoneRadius.inner))
    }
}

/// Kit+PhoneMore.swift `PaperLoader`: calm words with the spinner after them.
public struct PaperLoader: View {
    var words: String
    public init(_ words: String) { self.words = words }
    public var body: some View {
        HStack(spacing: 8) {
            Text(words).phone(.note, PhoneTone.onPaperDim)
            Spin(size: 13, color: PhoneTone.onPaperDim)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rows in their shape while a list is read (Sheets.swift settingsBody "Loading" and reviewBody "Reading"): a circle
/// and a bar each, at the lab's widths.
public struct PaperSkeletonRows: View {
    var widths: [CGFloat]
    var circle: CGFloat
    var spacing: CGFloat
    public init(widths: [CGFloat], circle: CGFloat, spacing: CGFloat) {
        self.widths = widths
        self.circle = circle
        self.spacing = spacing
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, w in
                HStack(spacing: circle > 22 ? 14 : 12) {
                    Circle().fill(PhoneTone.paperFill).frame(width: circle, height: circle)
                    PhoneSkeleton(width: w, height: 13, onPaper: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Kit+PhoneMore.swift `PaperField`: a text field on white, a soft grey fill, its problem in red under it (the field's
/// border red too). `mono`: the typed words in a monospaced face (a pairing code).
public struct PaperField: View {
    @Binding var text: String
    var hint: String
    var mono: Bool
    var problem: String?
    var capitals: Bool
    var number: Bool
    @FocusState private var focused: Bool

    public init(text: Binding<String>, hint: String, mono: Bool = false, problem: String? = nil, capitals: Bool = false,
                number: Bool = false) {
        _text = text
        self.hint = hint
        self.mono = mono
        self.problem = problem
        self.capitals = capitals
        self.number = number
    }

    @Environment(\.stillMotion) private var still

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if still != nil {
                    // a picture (ImageRenderer draws no text field): the field's words or hint as text, in its font
                    Text(text.isEmpty ? hint : text).foregroundStyle(text.isEmpty ? Color(uiColor: .placeholderText) : .black)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField(hint, text: $text)
                        .foregroundStyle(.black)
                        .tint(.black)
                        .textInputAutocapitalization(capitals ? .characters : .sentences)
                        .autocorrectionDisabled(capitals || number)
                        .keyboardType(number ? .numberPad : (capitals ? .asciiCapable : .default))
                        .focused($focused)
                }
            }
                .font(.system(size: 17, weight: .regular, design: mono && !text.isEmpty ? .monospaced : .default))
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .background(PhoneTone.paperFill, in: PhoneRadius.shape(PhoneRadius.chip + 2))
                .overlay(PhoneRadius.shape(PhoneRadius.chip + 2).strokeBorder(problem != nil ? PhoneTone.red : .clear, lineWidth: 1.5))
                .onAppear { focused = true }
            if let problem {
                Text(problem).phone(.note, PhoneTone.red).fixedSize(horizontal: false, vertical: true).transition(.motionItem)
            }
        }
    }
}
