import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings' own pieces, the calm way (T-1369, APP-1161: Settings as tabs): what the redesign lab's Settings and Window
// areas drew beyond the kit (its Kit+Settings.swift and Kit+Window.swift), built only from the kit's tokens and made to
// act. Each sits in a row's control place, is a page's wait, or is the question over the window before something that
// can't be undone. Named `Settings…` so they never meet another area's pieces.

// MARK: - Asking first, over the window

/// A question over FERB's window before something that can't be undone or that changes what FERB may do (sign out,
/// delete, remove a key or a phone, stop using a relay, put back, uninstall), in the kit's ConfirmSheet look: the
/// window dims and one panel asks with the thing's name and what happens, the safe answer beside the act itself.
/// Esc is the safe answer; Return never answers it (FerbKit's `Question.key`: a delete, the account's security or a
/// phone's pairing has no Return). While the act runs its button says so; the page clears the question when it ends.
struct SettingsAsk {
    /// Which question it is: a new one starts afresh.
    var id: String
    var title: String
    var message: String
    /// The act, named on its button ("Sign Out", "Remove Phone").
    var confirm: String
    /// Its button's words while it runs ("Signing out"), with the spinner after them.
    var working: String? = nil
    /// Red for what destroys or can't be undone; the owner's ivory for the rest.
    var destructive = true
    var cancel = "Cancel"
    var mood: Mood = .ready
    /// A third, quiet way out on the left ("View File").
    var other: (title: String, run: @MainActor () -> Void)? = nil
    /// What stands between the message and the answers: a pairing's six digits.
    var detail: AnyView? = nil
    /// What stands at the left of the answers: a real deadline's ring and the time left.
    var foot: AnyView? = nil
    /// The safe answer: the page clears its question (a phone's pairing answers No).
    var onCancel: @MainActor () -> Void
    /// The act; the page clears its question when it is done.
    var act: @MainActor () async -> Void
}

/// The question a Settings page holds open now: the window's host (`SettingsHost`) draws it over the whole window.
struct SettingsAskKey: PreferenceKey {
    static let defaultValue: SettingsAsk? = nil
    static func reduce(value: inout SettingsAsk?, nextValue: () -> SettingsAsk?) {
        if let next = nextValue() { value = next }
    }
}

extension View {
    /// Holds `ask` open over FERB's window while it isn't nil.
    func settingsAsk(_ ask: SettingsAsk?) -> some View { preference(key: SettingsAskKey.self, value: ask) }
}

/// The question over the window: the window dims behind it and takes no clicks; the panel stands over the page
/// column, as a Mac sheet stands.
struct SettingsAskOverlay: View {
    let ask: SettingsAsk?

    var body: some View {
        if let ask {
            ZStack(alignment: .top) {
                Color.black.opacity(0.32)
                    .contentShape(Rectangle())
                    .onTapGesture {}                                  // nothing behind it answers while it asks
                    .accessibilityHidden(true)
                SettingsAskPanel(ask: ask)
                    .id(ask.id)
                    .padding(.top, 150)
                    .padding(.leading, 224)
                    .transition(.arrive)
            }
            .ignoresSafeArea()
            .environment(\.colorScheme, .dark)
            .transition(.opacity)
        }
    }
}

/// The panel of a question on its own (the kit's ConfirmSheet panel, made to act).
struct SettingsAskPanel: View {
    let ask: SettingsAsk
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            FerbMark(size: 40, mood: ask.mood)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(ask.title).ink(.heading).fixedSize(horizontal: false, vertical: true)
                Text(ask.message).ink(.note, .dim).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let detail = ask.detail { detail.padding(.vertical, Space.xs) }
            HStack(spacing: Space.s) {
                if let foot = ask.foot { foot }
                if let other = ask.other {
                    Button(other.title) { other.run() }.buttonStyle(.ferb(.quiet)).padding(.leading, ask.foot == nil ? -Space.s : 0)
                        .disabled(running)
                }
                Spacer(minLength: 0)
                Button(ask.cancel) { ask.onCancel() }  // Esc answers it; the lab draws no key hint (settings.* sheets)
                    .buttonStyle(.ferb(.regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(running)
                ActionButton(ask.confirm, phase: running ? .working(ask.working ?? ask.confirm) : .idle,
                             rank: ask.destructive ? .destructive : .primary) {
                    guard !running else { return }
                    running = true
                    Task { @MainActor in
                        await ask.act()
                        running = false
                    }
                }
            }
            .padding(.top, Space.xs)
        }
        .padding(Space.l)
        .frame(width: 380, alignment: .leading)
        .background(Tone.floating, in: Radius.shape(Radius.surface))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        // the keyboard leaves whatever field of FERB's window was behind it: nothing typed reaches the page while it
        // asks. Only FERB's own window: a question never takes the keyboard from the notch or another app (APP-562).
        .onAppear {
            if let window = NSApplication.shared.keyWindow, window is FERBAppWindow { window.makeFirstResponder(nil) }
        }
    }
}

// MARK: - Waiting for FERB

/// A tab whose values come from FERB, before FERB has answered: calm words with the spinner after them; under it the
/// tab's own shape in skeletons. Never the defaults and never "Unknown" (APP-880, APP-884).
struct SettingsWait: View {
    let words: String
    var detail: String?
    var working = true

    var body: some View {
        HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(words).ink(.body, .dim)
                    if working { Spinner(size: 10, color: Tone.textDim) }
                }
                if let detail { Text(detail).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s + 2)
        .background(Tone.fill1, in: Radius.shape(Radius.group))
        .accessibilityElement(children: .combine)
    }
}

/// A test copy of FERB (a development build): its settings are set in the installed FERB.app, said once at the top.
struct SettingsTestCopy: View {
    var detail = OnlyInstalled.line
    var body: some View { SettingsWait(words: "This is a test copy of FERB", detail: detail, working: false) }
}

/// FERB's own line for what only the installed FERB.app sets.
enum OnlyInstalled {
    static let line = "This is set in the installed FERB.app."
}

/// A card still waiting for its values: its rows in the shape they will have.
struct SettingsSkeleton: View {
    var rows: Int = 2
    /// A group title's width over the card (the lab's SkeletonGroup `title`); nil for a card with no title.
    var title: CGFloat? = nil
    var control: CGFloat = 34
    /// Rows with a line under their name; false for rows that are a name and a control only.
    var lines = true

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let title { Skeleton(width: title, height: 11).padding(.leading, Space.xs).padding(.vertical, 1) }
            card
        }
        .accessibilityHidden(true)
    }

    private var card: some View {
        VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { index in
                if index > 0 { Hairline() }
                HStack(spacing: Space.m) {
                    if lines {
                        SkeletonRow(title: [150, 210, 130, 180][index % 4], line: [260, 220, 300, 240][index % 4])
                    } else {
                        Skeleton(width: [210, 120, 190, 150][index % 4], height: 11)
                    }
                    Spacer(minLength: Space.m)
                    Skeleton(width: control, height: 20, radius: 10)
                }
                .padding(.vertical, lines ? Space.s + 2 : Space.m)
            }
        }
        .padding(.horizontal, 14)
        .background(Tone.fill1, in: Radius.shape(Radius.group))
    }
}

/// A card in its loading shape: the row names already known, their values still coming.
struct SettingsLoadingCard: View {
    var names: [String]
    var body: some View {
        ListCard {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                ListRow(name, dimmed: true) { Skeleton(width: [110, 70, 90, 120, 80][index % 5], height: 10) }
            }
        }
    }
}

// MARK: - Row ends

/// Keys as the keyboard shows them, at a row's end: "right ⌘  right ⌥", or "Return or ⇧ Return".
struct SettingsKeys: View {
    let groups: [[String]]
    var joiner = "or"
    init(_ keys: [String]) { groups = [keys] }
    init(groups: [[String]], joiner: String = "or") {
        self.groups = groups
        self.joiner = joiner
    }
    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, keys in
                if index > 0 { Text(joiner).ink(.caption, .faint) }
                HStack(spacing: 3) { ForEach(keys, id: \.self) { Keycap($0) } }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Something to read and copy at a row's end, in the code face: an address.
struct SettingsCode: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 12, design: .monospaced)).foregroundStyle(Tone.textDim).lineLimit(1)
            .truncationMode(.middle).textSelection(.enabled).help(text)
    }
}

/// A row's end that leaves FERB for a web page: the address and the Mac's arrow for "opens elsewhere".
struct SettingsLink: View {
    let address: String
    let url: URL
    var body: some View {
        Hoverable(radius: Radius.chip, rest: .clear, action: { NSWorkspace.shared.open(url) }) { _ in
            HStack(spacing: 4) {
                Text(address).ink(.note, .dim).lineLimit(1)
                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Tone.textFaint)
            }
            .padding(.horizontal, 6)
            .frame(height: Metric.controlCompact)
        }
        .accessibilityLabel(address)
        .accessibilityHint("Opens in your browser")
    }
}

/// The shortcut to open FERB, in a row's control place: its keys as keycaps on a quiet field you click to record.
/// Recording, the field rings in the owner's blue with a pulsing dot; a refused shortcut rings red. What it means is
/// said on the row's own line, never beside the field.
struct SettingsShortcutWell: View {
    enum Phase: Equatable { case empty, recording, recorded([String]) }
    let phase: Phase
    var problem = false
    var action: () -> Void = {}
    @State private var low = false
    @Calm private var calm

    var body: some View {
        Hoverable(radius: Radius.control, rest: phase == .recording ? Tone.fill2 : Tone.fill1, action: action) { _ in
            HStack(spacing: 6) {
                switch phase {
                case .empty:
                    Text("Record Shortcut").font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.textDim)
                case .recording:
                    Circle().fill(Lamp.blue).frame(width: 6, height: 6).opacity(low && !calm ? 0.35 : 1)
                    Text("Press the keys…").font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.text)
                case .recorded(let keys):
                    HStack(spacing: 3) { ForEach(Array(keys.enumerated()), id: \.offset) { Keycap($0.element) } }
                }
            }
            .padding(.horizontal, 5)
            .frame(minWidth: 120, minHeight: Metric.control)
            .overlay(Radius.shape(Radius.control).strokeBorder(ring, lineWidth: 1.5))
        }
        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: low)
        .onAppear { low = phase == .recording }
        .onChange(of: phase) { _, now in low = now == .recording }
        .accessibilityLabel(phase == .recording ? "Recording the shortcut" : "Record a shortcut to open FERB")
    }

    private var ring: Color {
        if problem { return Lamp.red.opacity(0.8) }
        return phase == .recording ? Lamp.blue.opacity(0.75) : .clear
    }

    /// A combination as macOS writes it ("⌃⌘F") as keycaps: each modifier its own, then the key.
    static func keycaps(_ display: String) -> [String] {
        let modifiers: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        var caps: [String] = []
        var rest = Substring(display)
        while let first = rest.first, modifiers.contains(first), rest.count > 1 {
            caps.append(String(first))
            rest = rest.dropFirst()
        }
        if !rest.isEmpty { caps.append(String(rest)) }
        return caps
    }
}

/// FERB's volume in a row's control place, as the Mac draws one on glass: a quiet track, the owner's blue for the
/// amount, a white knob, a speaker at either end. Dragging or clicking sets it (`range` is FERB's own scale).
struct SettingsVolume: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...0.5
    var enabled = true
    var onCommit: () -> Void = {}
    /// Plays the sound as the knob moves (settings.sounds: "plays as it moves"), at most every 0.3 s.
    var onMove: () -> Void = {}
    @State private var lastPlayed = Date.distantPast

    private var fraction: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(Tone.textFaint)
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Tone.fill2).frame(height: 4)
                    Capsule().fill(enabled ? Lamp.blue : Tone.fill3).frame(width: max(4, width * fraction), height: 4)
                    Circle().fill(.white).frame(width: 16, height: 16)
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .offset(x: (width - 16) * fraction)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        set(drag.location.x / max(width, 1))
                        if Date().timeIntervalSince(lastPlayed) > 0.3 {
                            lastPlayed = Date()
                            onMove()
                        }
                    }
                    .onEnded { _ in onCommit() })
            }
            .frame(width: 150, height: 20)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(Tone.textFaint)
        }
        .opacity(enabled ? 1 : 0.4)
        .allowsHitTesting(enabled)
        .pointingHand(enabled)
        .accessibilityElement()
        .accessibilityLabel(AppSettings.volume.name)
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(fraction + 0.1)
            case .decrement: set(fraction - 0.1)
            @unknown default: break
            }
            onCommit()
        }
    }

    private func set(_ fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        value = range.lowerBound + clamped * (range.upperBound - range.lowerBound)
    }
}

/// A real expiry: the time left in steady digits and a ring that drains, in the timer's orange (APP-763).
struct SettingsExpiry: View {
    let words: String
    let fraction: Double

    var body: some View {
        HStack(spacing: 6) {
            ProgressRing(fraction, tint: Lamp.orange, line: 2).frame(width: 13, height: 13)
            Text(words).ink(.note, .dim).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Six digits to compare with the phone, each in its own box so they read one by one.
struct SettingsDigits: View {
    let digits: String
    var body: some View {
        let shown = Array(digits.filter(\.isNumber))
        HStack(spacing: Space.xs) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, digit in
                Text(String(digit)).font(Ink.display.font).monospacedDigit().foregroundStyle(Tone.text)
                    .frame(width: 34, height: 44)
                    .background(Tone.fill2, in: Radius.shape(Radius.inner))
                    .padding(.leading, index == 3 ? Space.s : 0)
            }
        }
        .textSelection(.enabled)
        .accessibilityElement()
        .accessibilityLabel("Pairing code")
        .accessibilityValue(shown.map { String($0) }.joined(separator: " "))
    }
}

/// The one place a paragraph may stand: on a page one step inside a tab, when a setting can't be understood from its
/// row's one line. A card of plain words, nothing else in it.
struct SettingsParagraph: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View {
        Text(words).ink(.note, .dim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.horizontal, 14).padding(.vertical, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.group))
    }
}

/// A step of a how-to as a row: what to do, and the command for it in the code face on the row's line, with Copy at
/// its end, which answers "Copied".
struct SettingsCommandRow: View {
    let title: String
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).ink(.body).fixedSize(horizontal: false, vertical: true)
                Text(command).font(.system(size: 11, design: .monospaced)).foregroundStyle(Tone.textFaint).lineLimit(1)
                    .truncationMode(.middle).textSelection(.enabled).help(command)
            }
            Spacer(minLength: Space.m)
            ActionButton("Copy", phase: copied ? .done("Copied") : .idle, compact: true) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            }
        }
        .padding(.trailing, 14)
        .padding(.vertical, Space.s + 1)
        .frame(minHeight: 52)
    }
}

/// A row of reading, not a setting: a name and its lines under it (a how-to, a record kept), never cut (APP-1174).
struct SettingsReadingRow: View {
    let title: String
    let line: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).ink(.body).fixedSize(horizontal: false, vertical: true)
            Text(line).ink(.note, .faint).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled).help(line)
        }
        .padding(.trailing, 14)
        .padding(.vertical, Space.s + 1)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A small line over a column: what is shown, and how much.
struct SettingsCaption: View {
    let left: String
    let right: String
    var body: some View {
        HStack(spacing: Space.s) {
            Text(left).ink(.strong).lineLimit(1)
            Spacer(minLength: Space.s)
            Text(right).ink(.caption, .faint).monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: 22)
    }
}

/// A row that answers for a moment: the line under a row says what came of the last thing done in it, and the page
/// keeps it until the next thing is done or the page goes.
enum RowSaid {
    /// "Saved", for a choice FERB.app keeps itself (it can't fail).
    static let saved = RowNote.done("Saved")
}

extension RowNote {
    /// The kind of an action's phase, for the row it was started from.
    init?(_ phase: ActionPhase) {
        switch phase {
        case .idle: return nil
        case .working(let words): self = .working(words)
        case .done(let words): self = .done(words)
        case .failed(let words): self = .failed(words)
        }
    }
}

/// Text written for a working line: the spinner follows the words, so a trailing ellipsis goes.
func workingWords(_ words: String) -> String {
    words.hasSuffix("…") ? String(words.dropLast()) : words
}

/// The first line of FERB's words, for a row's one line; the whole stays in the row's help.
func firstLine(_ words: String) -> String {
    words.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? words
}

// MARK: - The pages one step in

extension SettingsInside {
    /// General › Sign in to FERB (signed out, or the sign-in ended).
    static let signIn = SettingsInside("signIn", "Sign in to FERB")
    /// Sound › Individual sounds.
    static let sounds = SettingsInside("sounds", "Individual sounds")
    /// AI › Add a provider.
    static let addProvider = SettingsInside("addProvider", "Add a provider")
    /// AI › A model and effort for each step.
    static let steps = SettingsInside("steps", "A model and effort for each step")
    /// AI › Test results.
    static let testResults = SettingsInside("testResults", "Test results")
    /// Browsers › FERB's own Google account.
    static let ownAccount = SettingsInside("ownAccount", "FERB’s own Google account")
    /// Permissions › Allowed.
    static let allowed = SettingsInside("allowed", "Allowed")
    /// Phone › Pair a new phone (or, while one updates, its fingerprint).
    static let pair = SettingsInside("pair", "Pair a new phone")
    static let updateFingerprint = SettingsInside("pair", "Update the fingerprint")
    /// Phone › Terminal sessions.
    static let terminal = SettingsInside("terminal", "Terminal sessions")
    /// Phone › Your own relay.
    static let relay = SettingsInside("relay", "Your own relay")
    /// Phone › Recent activity.
    static let activity = SettingsInside("activity", "Recent activity")
    /// Data's pages.
    static let keeping = SettingsInside("keeping", "How long FERB keeps things")
    static let ignores = SettingsInside("ignores", "Apps and sites FERB ignores")
    static let assistants = SettingsInside("assistants", "Bring in what other assistants know")
    static let putBack = SettingsInside("putBack", "Put back a file FERB changed")
    static let secrets = SettingsInside("secrets", "Saved secrets and cards")
    static let projects = SettingsInside("projects", "Project folders")
    static let cleanup = SettingsInside("cleanup", "Clean up")
    /// About's pages.
    static let itself = SettingsInside("itself", "What FERB knows about itself")
    static let shortcuts = SettingsInside("shortcuts", "Keyboard shortcuts")
    static let everyday = SettingsInside("everyday", "Everyday things")
    static let settingUp = SettingsInside("settingUp", "Setting up and connecting")
    static let upkeep = SettingsInside("upkeep", "Privacy and upkeep")
    static let acknowledgements = SettingsInside("acknowledgements", "Acknowledgements")

    /// AI › one provider (an account, a key or Antigravity), by its runtime ("codex", "anthropic", "agy").
    static func provider(_ runtime: String) -> SettingsInside {
        SettingsInside("provider:" + runtime, ProviderNames.name(runtime))
    }
    /// Browsers › one browser, by the daemon's name for it.
    static func browser(_ name: String, label: String) -> SettingsInside { SettingsInside("browser:" + name, label) }
    /// Phone › one paired phone, by its id.
    static func phone(_ id: String, name: String) -> SettingsInside { SettingsInside("phone:" + id, name) }

    /// The thing a dynamic page names (`provider:codex` → codex), when it is one of `kind`.
    func value(_ kind: String) -> String? {
        id.hasPrefix(kind + ":") ? String(id.dropFirst(kind.count + 1)) : nil
    }
}

/// The names of what FERB thinks with, as the AI tab says them.
enum ProviderNames {
    static func name(_ runtime: String) -> String {
        ["codex": "ChatGPT", "claude": "Claude", "anthropic": "Anthropic", "openai": "OpenAI", "google": "Google",
         "agy": "Antigravity"][runtime] ?? runtime
    }

    /// What a provider is, in two words.
    static func kind(_ runtime: String) -> String {
        switch runtime {
        case "codex", "claude": return "Your account"
        case "agy": return "Your own agy sign-in"
        default: return "API key"
        }
    }

    /// "ChatGPT", "ChatGPT and Claude", "ChatGPT, Claude and Anthropic".
    static func list(_ runtimes: [String]) -> String { joinedWords(runtimes.map(name)) }
}

/// "a", "a and b", "a, b and c": a list as FERB writes one in a sentence.
func joinedWords(_ words: [String]) -> String {
    guard words.count > 1 else { return words.first ?? "" }
    return words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
}

// MARK: - The store's Settings calls that answer on a row

extension FERBWindowStore {
    /// One banner switch (`notifications.categories`), saying whether FERB kept it: the row answers on its own line.
    func setBannerSaying(_ category: BannerCategory, _ on: Bool) async -> Bool {
        guard let reply = await ask("notifications.categories", ["set": [category.rawValue: on]]) else { return false }
        banners = reply["categories"] as? [String: Bool] ?? banners
        return true
    }
}
