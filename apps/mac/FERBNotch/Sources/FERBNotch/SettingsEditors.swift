import SwiftUI
import NotchCore
import FerbKit

/// Keep unsaved words until the daemon accepts them, including across category changes.
@MainActor
final class SettingsListDraft: ObservableObject {
    @Published var text = ""
    @Published private(set) var saving = false
    @Published private(set) var problem: String?
    var canAdd: Bool { !saving && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func add(to items: [String], key: String, store: FERBWindowStore) async {
        guard canAdd else { return }
        let submitted = text
        let value = submitted.trimmingCharacters(in: .whitespacesAndNewlines)
        if await save(items.contains(value) ? items : items + [value], key: key, store: store), text == submitted {
            text = ""
        }
    }

    @discardableResult
    func save(_ items: [String], key: String, store: FERBWindowStore) async -> Bool {
        guard !saving else { return false }
        saving = true
        problem = nil
        defer { saving = false }
        let saved = await store.set(key, .strings(items))
        if !saved { problem = store.problem ?? "Couldn’t save. Try again." }
        return saved
    }
}

/// One of Data's ignore lists (`privacy.exclude_apps`, `privacy.exclude_domains`): its items, each with Remove… (asked
/// first, since FERB would start noticing it again), and a row to add one. A row answers on its own line: "Adding",
/// the item added, or what went wrong; words typed are kept until FERB has them (APP-637).
struct IgnoreList: View {
    let caption: String
    let key: String
    let addTitle: String
    let placeholder: String
    let line: String
    let addedLine: (String) -> String
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var draft: SettingsListDraft
    @State private var removing: String?
    @State private var added: String?
    private var items: [String] { store.settings.strings(key) }

    var body: some View {
        ListCard(caption) {
            ForEach(items, id: \.self) { item in
                ListRow(item, note: added == item ? .done(addedLine(item)) : nil) {
                    Button("Remove…") { removing = item }.buttonStyle(.ferb(.quiet, compact: true)).disabled(draft.saving)
                }
                .textSelection(.enabled)
            }
            ListRow(addTitle, note: note) {
                HStack(spacing: Space.s) {
                    FerbKit.FerbField(placeholder, text: $draft.text).frame(width: 230).onSubmit(add)
                    ActionButton(draft.problem == nil ? "Add" : "Try Again",
                                 phase: draft.saving ? .working("Adding") : .idle, compact: true, action: add)
                        .disabled(!draft.canAdd)
                }
            }
        }
        .settingsAsk(removing.map { item in
            SettingsAsk(id: "stopIgnoring:" + key + item, title: "Stop ignoring \(item)?",
                        message: "FERB will notice what happens " + (key == "privacy.exclude_domains" ? "on \(item)" : "in \(item)")
                            + " again, as it does in your other apps.",
                        confirm: "Stop Ignoring", working: "Saving", destructive: false,
                        onCancel: { removing = nil },
                        act: {
                            await draft.save(items.filter { $0 != item }, key: key, store: store)
                            removing = nil
                        })
        })
    }

    private var note: RowNote {
        if let problem = draft.problem { return .failed(problem) }
        return .plain(line)
    }

    private func add() {
        let value = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await draft.add(to: items, key: key, store: store)
            if draft.problem == nil && items.contains(value) { added = value }
        }
    }
}

@MainActor
final class SettingsDaysDraft: ObservableObject {
    @Published var text = ""
    @Published private(set) var saving = false
    @Published private(set) var problem: String?

    func reset(to days: Int) {
        text = String(days)
        problem = nil
    }

    func commit(key: String, store: FERBWindowStore) async {
        guard !saving else { return }
        guard let days = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), days >= 1 else {
            problem = "Enter a whole number of days, at least 1."
            return
        }
        problem = nil
        guard days != store.settings.int(key) else { reset(to: days); return }
        let submitted = text
        saving = true
        defer { saving = false }
        if await store.set(key, .int(days)) {
            if text == submitted { reset(to: store.settings.int(key)) }
        } else { problem = store.problem ?? "Couldn’t save. Try again." }
    }
}

/// A number of days as a row (APP-637: editable day counts): its name, its line, and a field with "days" inside it so
/// the two read as one value: a blue ring while typing, a red one when the number won't do. Return saves it, Esc puts
/// the saved number back, and the row's line says Saving, Saved or what is wrong.
struct DaysRow: View {
    let title: String
    let line: String
    let key: String
    @ObservedObject var store: FERBWindowStore
    @StateObject private var draft = SettingsDaysDraft()
    @FocusState private var focused: Bool
    @State private var saved = false

    var body: some View {
        ListRow(title, note: note) {
            HStack(spacing: 4) {
                TextField(title, text: $draft.text)
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .font(Ink.body.font)
                    .monospacedDigit()
                    .foregroundStyle(Tone.text)
                    .focused($focused)
                    .disabled(draft.saving)
                    .accessibilityLabel("\(title), days")
                    .onSubmit(commit)
                    .onExitCommand { draft.reset(to: store.settings.int(key)); focused = false }
                Text("days").ink(.note, .faint)
            }
            .padding(.horizontal, Space.s)
            .frame(width: 96, height: Metric.control - 2)
            .background(focused ? Tone.fill2 : Tone.fill1, in: Radius.shape(Radius.control))
            .overlay(Radius.shape(Radius.control).strokeBorder(ring, lineWidth: 1.5))
            .animation(Motion.quick, value: focused)
        }
        .onAppear { draft.reset(to: store.settings.int(key)) }
        .onChange(of: focused) { _, active in
            if active { saved = false } else { commit() }
        }
        .onChange(of: store.settings.int(key)) { _, days in
            if !focused && !draft.saving && draft.problem == nil { draft.reset(to: days) }
        }
    }

    private var ring: Color {
        if draft.problem != nil { return Lamp.red.opacity(0.8) }
        return focused ? Lamp.blue.opacity(0.7) : .clear
    }

    private var note: RowNote {
        if let problem = draft.problem { return .failed(problem) }
        if draft.saving { return .working("Saving") }
        if saved { return .done("Saved. FERB keeps the \(title.lowercased()) \(store.settings.int(key)) days.") }
        if focused { return .plain("Return saves it; Esc puts back \(store.settings.int(key))") }
        return .plain(line)
    }

    private func commit() {
        let before = store.settings.int(key)
        Task {
            await draft.commit(key: key, store: store)
            if draft.problem == nil && store.settings.int(key) != before { saved = true }
        }
    }
}
