import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings → Notch (T-1369; today's "Notch & Shortcuts"): how FERB opens, the keys it listens for, and its pointer, in
// three cards. Each row's name is its declared setting's (AppSettings, APP-728), so FERB's guide and this page say the
// same; every value is kept where it always was.

struct NotchTab: View {
    let cursor: CursorController
    var hotKeys: HotKeyCenter?
    var onHoverEnabledChange: ((Bool) -> Void)?
    // Each control's key and name come from its one declaration (AppSettings), which FERB's guide reads too
    @AppStorage(AppSettings.pointer.key) private var cursorEnabled = true
    @AppStorage(AppSettings.hover.key) private var hoverEnabled = true
    @AppStorage(AppSettings.sendOnRelease.key) private var sendOnRelease = false
    @AppStorage(AppSettings.doubleTap.key) private var doubleTap = true
    @AppStorage(AppSettings.whereFERBOpens.key) private var opensIn = ChatHost.notch.rawValue
    @AppStorage(AppSettings.hidePill.key) private var hidePill = false
    /// The row whose change was just saved, and what it says.
    @State private var said: (row: String, note: RowNote)?

    private var window: Bool { opensIn == ChatHost.window.rawValue }

    var body: some View {
        // D19, D21 (APP-745): the notch by default, or the sticky window, which always floats (APP-772), with its one
        // window-only choice (APP-747).
        ListCard {
            ListRow(AppSettings.whereFERBOpens.name,
                    note: line("opens") ?? (window ? .plain("A window above other apps, on every Space, until you close it") : nil)) {
                SettingsPicker(shown: window ? "Window" : "Notch", label: AppSettings.whereFERBOpens.name,
                               selection: Binding(get: { opensIn }, set: { opensIn = $0; saved("opens") }),
                               choices: [SettingsChoice(ChatHost.notch.rawValue, "Notch"),
                                         SettingsChoice(ChatHost.window.rawValue, "Window")])
            }
            if window {
                ListRow(AppSettings.hidePill.name, note: line("pill") ?? .plain("FERB’s menu bar icon shows its status instead")) {
                    FerbSwitch(AppSettings.hidePill.name, isOn: Binding(get: { hidePill }, set: { hidePill = $0; saved("pill") }))
                }
                .transition(.arrive)
            }
            ListRow(AppSettings.hover.name, note: line("hover") ?? .plain("Off: it opens on a click")) {
                FerbSwitch(AppSettings.hover.name, isOn: Binding(get: { hoverEnabled }, set: { on in
                    hoverEnabled = on
                    onHoverEnabledChange?(on)
                    said = ("hover", .done(on ? "Saved. FERB opens when you hover now." : "Saved. FERB opens on a click now."))
                }))
            }
            ListRow(AppSettings.placement.name, "Drag FERB away from the notch to leave its pill on any screen edge") {
                RowValue(placement)
            }
        }
        .animation(Motion.move, value: window)
        ListCard {
            if let hotKeys { ShortcutRow(hotKeys: hotKeys) }
            ListRow(AppSettings.doubleTap.name, note: line("doubleTap")) {
                FerbSwitch(AppSettings.doubleTap.name, isOn: Binding(get: { doubleTap }, set: { doubleTap = $0; saved("doubleTap") }))
            }
            ListRow("Dictate", "Hold both keys and speak. FERB replies in text; it never speaks.") {
                SettingsKeys(["right ⌘", "right ⌥"])
            }
            ListRow(AppSettings.sendOnRelease.name,
                    note: line("release") ?? .plain("Off: what you said waits in the box for you to send")) {
                FerbSwitch(AppSettings.sendOnRelease.name,
                           isOn: Binding(get: { sendOnRelease }, set: { sendOnRelease = $0; saved("release") }))
            }
            ListRow("Send, or start a new line") { SettingsKeys(groups: [["Return"], ["⇧", "Return"]]) }
        }
        ListCard {
            ListRow(AppSettings.pointer.name, note: line("pointer") ?? .plain("A second pointer shows where FERB clicks and types")) {
                FerbSwitch(AppSettings.pointer.name, isOn: Binding(get: { cursorEnabled }, set: { on in
                    cursorEnabled = on
                    cursor.enabled = on
                    saved("pointer")
                }))
            }
        }
    }

    private func line(_ row: String) -> RowNote? { said?.row == row ? said?.note : nil }
    private func saved(_ row: String) { said = (row, RowSaid.saved) }

    /// Where FERB rests now (AppSettings.placement), said as a value.
    private var placement: String {
        let words = AppSettings.placement.read(.standard)
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// Settings → Notch → the owner's own shortcut to open FERB (D24, APP-818): click the field, then press the keys:
/// Escape cancels, Delete removes it; a combination without ⌘, ⌃ or ⌥, or one of FERB's own, is explained and recording
/// goes on; one macOS uses too is saved with a warning. What it means, and what went wrong, is said on its line.
struct ShortcutRow: View {
    @ObservedObject var hotKeys: HotKeyCenter
    @State private var monitor: Any?
    @State private var problem: String?
    @State private var warning: String?
    @State private var justSaved = false

    var body: some View {
        ListRow(AppSettings.openShortcut.name, note: note) {
            SettingsShortcutWell(phase: phase, problem: problem != nil || hotKeys.failure != nil) {
                hotKeys.recording ? stop() : start()
            }
        }
        .onAppear { warning = hotKeys.combo.flatMap { Self.conflict($0, hotKeys.systemConflicts($0)) } }
        .onDisappear { stop() }
    }

    private var phase: SettingsShortcutWell.Phase {
        if hotKeys.recording { return .recording }
        if let combo = hotKeys.combo { return .recorded(SettingsShortcutWell.keycaps(combo.display)) }
        return .empty
    }

    private var note: RowNote {
        if let problem { return .failed(problem) }
        if hotKeys.recording { return .plain("Press keys with ⌘, ⌃ or ⌥. Esc cancels; Delete removes the shortcut.") }
        if let failure = hotKeys.failure { return .failed(failure) }
        if let warning { return .asks(warning) }
        guard let combo = hotKeys.combo else { return .plain("Opens and closes FERB from any app. You haven’t chosen one yet.") }
        if justSaved { return .done("Saved. \(Self.spaced(combo.display)) opens and closes FERB from any app.") }
        return .plain("Opens and closes FERB from any app")
    }

    /// The settings lab's warning for a combination macOS uses too: "macOS uses ⌘ Space for Spotlight, so it may never
    /// reach FERB".
    static func conflict(_ combo: KeyCombo, _ conflicts: [String]) -> String? {
        guard let first = conflicts.first else { return nil }
        return "macOS uses \(spaced(combo.display)) for \(first), so it may never reach FERB"
    }

    /// A shortcut's keys with a space between each: "⌃ ⌘ F".
    static func spaced(_ display: String) -> String {
        SettingsShortcutWell.keycaps(display).joined(separator: " ")
    }

    private func start() {
        problem = nil
        justSaved = false
        hotKeys.beginRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue
            switch KeyCombo.recorded(keyCode: event.keyCode, cocoaModifiers: flags) {
            case .cancel:
                stop()
            case .clear:
                hotKeys.set(nil)
                warning = nil
                stop()
            case .invalid(let why):
                problem = KeyCombo.describe(why)
            case .record(let combo):
                hotKeys.set(combo)
                warning = Self.conflict(combo, hotKeys.systemConflicts(combo))
                justSaved = warning == nil
                stop()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        problem = nil
        if hotKeys.recording { hotKeys.endRecording() }
    }
}
