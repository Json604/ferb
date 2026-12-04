import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// The phone's words this page adds to PhoneWords, one line each.
enum PhoneLines {
    static func wantsToPair(_ request: PairRequest) -> String {
        request.update ? PhoneWords.updateHeading(request.name) : PhoneWords.wantsToPair(request.name).replacingOccurrences(of: ".", with: "")
    }
    /// The pairing question's words in the settings lab's (settings.phone: Phone asks to pair, Fingerprint update asks).
    static let pairMessage = "Pair it only if your phone shows this code. It can then send tasks, answer FERB’s questions and "
        + "see what FERB is doing; opening files on this Mac and changing settings also ask for its fingerprint or PIN."
    static func updateTitle(_ name: String) -> String { "Update the fingerprint for “\(name)”?" }
    static let updateMessage = "Its fingerprints changed. Say Yes only if you added the fingerprint yourself and the phone "
        + "shows this code."
    static func answerWithin(_ seconds: Int) -> String {
        let words = PhoneWords.answerWithin(seconds)
        return words.hasSuffix(".") ? String(words.dropLast()) : words
    }
    /// "Connected directly · last used 5 min ago".
    static func line(_ phone: PhoneEntry) -> String {
        [phone.connection?.words, phone.lastSeen.map(PhoneWords.lastSeen)].compactMap { $0 }.joined(separator: " · ")
    }
    /// How a phone connects, as a value ("Directly").
    static func connection(_ connection: PhoneConnection?) -> String {
        switch connection {
        case .direct?: return "Directly"
        case .ownRelay?: return "Through your relay"
        case .sharedRelay?: return "Through the shared relay"
        case .none?: return "Not connected"
        case nil: return "Not known yet"
        }
    }
}

/// Settings → Phone (stage 3 slice S5, kb T-1205; T-1369's calm format): the paired phones, Pair a new phone, terminal
/// sessions, the owner's own relay, where files from the phone go, and what phones did, each one row with its details
/// one step in. While any of its pages shows it ticks once a second (the code's real expiry, a phone's request, APP-763)
/// and follows the phone area's events; a phone asking to pair is a question over the window with its six digits and
/// its own deadline: Pair it or Don't pair, Esc the safe answer, no Return (the Yes is given only here, rule 5).
struct PhoneSection: View {
    @ObservedObject var model: PhoneSettingsModel
    @ObservedObject var terminal: TerminalSessionsModel
    @ObservedObject var selection: FERBWindowSelection

    var body: some View {
        Group {
            if let inside = selection.inside, let id = inside.value("phone") {
                PhoneDetailPage(model: model, selection: selection, id: id)
            } else if selection.inside?.id == SettingsInside.pair.id {
                PairPage(model: model)
            } else if selection.inside == .terminal {
                TerminalPage(model: terminal)
            } else if selection.inside == .relay {
                RelayPage(model: model)
            } else if selection.inside == .activity {
                ActivityPage(model: model)
            } else {
                PhoneTab(model: model, terminal: terminal, selection: selection)
            }
        }
        .task {
            // the tab's Terminal sessions row says On or Off (settings.phone: Resting), so its state is read here too
            if terminal.installed == nil { terminal.load() }
            await model.load()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await model.tick()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ferbPhoneEvent)) { note in
            guard let topic = note.userInfo?["topic"] as? String else { return }
            let data = note.userInfo?["data"] as? [String: Any] ?? [:]
            Task { await model.receive(topic: topic, data: data) }
        }
        // Update fingerprint is on a phone's page: its code shows where pairing's does
        .onChange(of: model.updating) { _, id in
            if id != nil { selection.open(.updateFingerprint) }
        }
        .settingsAsk(pairAsk)
    }

    /// A phone asking to pair, or a paired phone asking to replace its fingerprint key: the question over the window.
    private var pairAsk: SettingsAsk? {
        guard case let .asking(request, _) = model.pairing else { return nil }
        let left = model.secondsLeft
        return SettingsAsk(
            id: "pair:" + (request.requestID ?? request.phone),
            title: request.update ? PhoneLines.updateTitle(request.name) : PhoneLines.wantsToPair(request),
            message: request.update ? PhoneLines.updateMessage : PhoneLines.pairMessage,
            confirm: request.update ? "Yes" : "Pair It", working: request.update ? "Updating" : "Pairing", destructive: false,
            cancel: request.update ? "No" : "Don’t Pair", mood: .asks,
            detail: request.code.isEmpty ? nil : AnyView(SettingsDigits(digits: request.code)),
            foot: AnyView(SettingsExpiry(words: PhoneLines.answerWithin(left), fraction: Double(left) / 120)),
            onCancel: { Task { await model.decide(yes: false) } },
            act: { await model.decide(yes: true) })
    }
}

struct PhoneTab: View {
    @ObservedObject var model: PhoneSettingsModel
    @ObservedObject var terminal: TerminalSessionsModel
    @ObservedObject var selection: FERBWindowSelection

    var body: some View {
        if !model.loaded {
            SettingsWait(words: "Asking FERB about your phones")
            SettingsSkeleton(rows: 2, control: 14)
            SettingsSkeleton(rows: 4, control: 80)
        } else {
            // GATE-615: "Until I'm back at my Mac"
            if let screen = model.screenUse, screen.active {
                ListCard(tint: .asks) {
                    ListRow("FERB may use this Mac’s screen until you’re back",
                            note: .plain(screen.phoneName.map { "You allowed it from \($0). It ends when you use this Mac." }
                                         ?? "It ends when you use this Mac.")) {
                        Button("Ask Me Again") { Task { await model.endScreenUse() } }.buttonStyle(.ferb(.regular, compact: true))
                    }
                    .help(PhoneWords.screenUntilBack(screen.phoneName) + " " + PhoneWords.screenUntilBackEnds)
                }
            }
            ListCard {
                ForEach(model.phones) { phone in
                    SettingsLinkRow(action: { selection.open(.phone(phone.id, name: phone.name)) }) {
                        ListRow(phone.name, note: note(phone)) { RowChevron() }
                    }
                }
                if !model.isFull { pairRow }
            }
            ListCard {
                if model.isFull { pairRow }
                SettingsLinkRow(action: { selection.open(.terminal) }) {
                    ListRow(TerminalSessionsWords.title, "Use this Mac’s terminals from your phone, in FERB’s Terminal") {
                        RowChevron(terminal.installed.map { $0 ? "On" : "Off" })
                    }
                }
                SettingsLinkRow(action: { selection.open(.relay) }) {
                    ListRow("Your own relay", "Optional: pictures and files at full size when you’re away") { RowChevron(relayValue) }
                }
                if let folder = model.uploadFolder { filesRow(folder) }
                SettingsLinkRow(action: { selection.open(.activity) }) {
                    ListRow("Recent activity", model.activity.first.map { latest($0) } ?? PhoneWords.noActivity) { RowChevron() }
                }
            }
        }
    }

    private func note(_ phone: PhoneEntry) -> RowNote {
        if phone.unusedWarning { return .plain(PhoneWords.unused(model.unusedDays)) }
        if case .ended(let words) = model.pairing, words == PhoneWords.paired(phone.name) { return .done("Paired just now") }
        return .plain(PhoneLines.line(phone))
    }

    @ViewBuilder private var pairRow: some View {
        if model.isFull {
            ListRow("Pair a new phone", note: .plain(PhoneWords.full(model.max)), dimmed: true) { RowValue("\(model.phones.count) of \(model.max)") }
        } else if !model.hasLink {
            ListRow("Pair a phone", note: .plain(PhoneWords.noLinkInThisVersion), dimmed: true)
        } else {
            SettingsLinkRow(action: { selection.open(.pair) }) {
                ListRow(model.phones.isEmpty ? "Pair a phone" : "Pair a new phone", note: pairNote) { RowChevron() }
            }
        }
    }

    private var pairNote: RowNote? {
        if let note = model.note, note.hasSuffix("It can't reach FERB anymore.") { return .done(note) }
        if model.phones.isEmpty { return .plain("Then send tasks and answer FERB’s questions from your phone") }
        return nil
    }

    private var relayValue: String? {
        guard let link = model.link else { return model.hasLink ? nil : "Not set up" }   // settings.phone: Pairing not in this version
        switch link.relay {
        case .own: return link.alwaysUseRelay ? "Always" : "In use"
        case .ownDown: return "Not connected yet"
        case .ownFallback: return "Can’t be reached"
        case .shared: return link.ownRelay == nil ? "Not set up" : "In use"
        }
    }

    // MARK: Files from your phone (PHN-580, PHN-581)

    private func filesRow(_ folder: UploadFolder) -> some View {
        ListRow("Save files from your phone in") {
            SettingsPicker(shown: folder.shown, label: PhoneWords.filesTitle,
                           selection: Binding(get: { folder.path }, set: { _ in }),
                           choices: [SettingsChoice(folder.path, folder.shown)],
                           actions: [SettingsMenuAction(PhoneWords.chooseFolder) { chooseFolder(from: folder) }]
                               + (folder.isDefault ? [] : [SettingsMenuAction(PhoneWords.useDefaultFolder) {
                                   Task { await model.resetUploadFolder() }
                               }]))
        }
        .help(PhoneWords.filesLandIn(folder.shown) + "\n" + folder.path)
    }

    private func chooseFolder(from folder: UploadFolder) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = PhoneWords.chooseFolderPrompt
        panel.message = PhoneWords.chooseFolderMessage
        panel.directoryURL = URL(fileURLWithPath: folder.path)
        guard AppWindowPresentation.runModal(panel) == .OK, let url = panel.url else { return }
        Task { await model.chooseUploadFolder(url.path) }
    }
}

// MARK: - Phone › a phone

/// One paired phone: how it connects, when it was paired and last used; Rename… and Remove…, which asks first. A phone
/// with a fingerprint key offers its update (a code for that phone only), for when its fingerprints changed.
struct PhoneDetailPage: View {
    @ObservedObject var model: PhoneSettingsModel
    @ObservedObject var selection: FERBWindowSelection
    let id: String
    @State private var renaming = false
    @State private var newName = ""
    @State private var renamed = false
    @State private var removing = false

    var body: some View {
        Group {
            if let phone = model.phones.first(where: { $0.id == id }) {
                if phone.fingerprintChanged == true {
                    ListCard(tint: .asks) {
                        ListRow("Its fingerprint changed", note: .asks("It can’t use your fingerprint here until you update it")) {
                            ActionButton("\(PhoneWords.updateFingerprint)…", compact: true) { Task { await model.updateFingerprint(phone.id) } }
                        }
                    }
                }
                ListCard {
                    ListRow("Connected", "A direct connection works on any Wi-Fi and on mobile data") {
                        RowValue(PhoneLines.connection(phone.connection))
                    }
                    if let paired = phone.pairedAt {
                        ListRow("Paired") { RowValue(paired.formatted(.dateTime.day().month(.abbreviated))) }
                    }
                    if let seen = phone.lastSeen {
                        ListRow("Last used", note: phone.unusedWarning ? .plain(PhoneWords.unused(model.unusedDays)) : nil) {
                            RowValue(PhoneWords.ago(seen))
                        }
                    }
                    // a daemon that doesn't yet say whether the key stopped working (`fingerprint_changed` absent):
                    // the update stays offered on its own row, as before
                    if phone.fingerprintKey && phone.fingerprintChanged == nil {
                        ListRow("Fingerprint") {
                            ActionButton("\(PhoneWords.updateFingerprint)…", compact: true) { Task { await model.updateFingerprint(phone.id) } }
                        }
                    }
                }
                ListCard {
                    ListRow("Rename this phone", note: renamed ? .done("Renamed") : (model.problem.map { .failed($0) })) {
                        if renaming {
                            HStack(spacing: Space.s) {
                                FerbKit.FerbField("Name", text: $newName).frame(width: 200)
                                    .onSubmit { save(phone) }
                                    .onExitCommand { renaming = false }
                                ActionButton("Save", rank: .primary, compact: true) { save(phone) }
                                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        } else {
                            Button("Rename…") { newName = phone.name; renaming = true; renamed = false }
                                .buttonStyle(.ferb(.regular, compact: true))
                        }
                    }
                    ListRow("Remove this phone", "It can’t reach FERB anymore. You can pair it again later.") {
                        Button("Remove…") { removing = true }.buttonStyle(.ferb(.destructive, compact: true))
                    }
                }
                .settingsAsk(removing ? SettingsAsk(
                    id: "removePhone:" + phone.id, title: PhoneWords.removeTitle(phone.name), message: PhoneWords.removeMessage,
                    confirm: "Remove Phone", working: "Removing",
                    onCancel: { removing = false },
                    act: {
                        await model.remove(phone.id)
                        removing = false
                        selection.back()
                    }) : nil)
            } else {
                ListCard { ListRow(model.note ?? "This phone isn’t paired any more", dimmed: true) }
            }
        }
    }

    private func save(_ phone: PhoneEntry) {
        let name = newName
        renaming = false
        Task {
            await model.rename(phone.id, to: name)
            if model.problem == nil, let now = model.phones.first(where: { $0.id == phone.id }) {
                renamed = true
                selection.inside = .phone(now.id, name: now.name)
            }
        }
    }
}

// MARK: - Phone › Pair a new phone

/// Pairing (PHN-142): Show Code makes the code; the page shows it with its real expiry, the text to type and Copy,
/// New Code and Cancel; when the phone asks, the question over the window asks for the owner's Yes. How it ended is the
/// row's line. A sixth phone is refused before anything opens; an update adds no phone.
struct PairPage: View {
    @ObservedObject var model: PhoneSettingsModel
    @State private var copied = false

    var body: some View {
        switch model.pairing {
        case let .showing(invite, until):
            code(invite, until: until)
        case .asking:
            // the code and its rows stay under the question (settings.phone: Phone asks to pair)
            if let shown = model.shownInvite { code(shown.invite, until: shown.until) } else { showCode }
        default:
            showCode
        }
    }

    private var showCode: some View {
            ListCard {
                ListRow(model.updating != nil ? "Show a code for the phone to scan" : "Show a code for your phone to scan", note: note) {
                    ActionButton(shown ? "Show a New Code" : "Show Code", phase: model.pairing == .starting ? .working("Making a code") : .idle,
                                 rank: .primary, compact: true) {
                        Task { await model.startPairing(update: model.updating) }
                    }
                    .disabled(model.pairing == .starting || (!model.hasLink) || (model.isFull && model.updating == nil))
                }
            }
    }

    /// A code was shown before (it expired, or ended): the button offers a new one.
    private var shown: Bool {
        if case .ended = model.pairing { return true }
        return false
    }

    private var note: RowNote {
        switch model.pairing {
        case .starting: return .working(workingWords(PhoneWords.starting))
        case .ended(let words):
            if words == PhoneWords.notPaired || words.hasPrefix("Not updated") { return .plain(words) }
            if words.hasSuffix("is paired.") || words.contains("can use your fingerprint again") { return .done(words) }
            return .failed(words)
        default:
            if !model.hasLink { return .plain(PhoneWords.noLinkInThisVersion) }
            if model.isFull && model.updating == nil { return .plain(PhoneWords.full(model.max)) }
            return .plain("It works once, for two minutes, and you confirm the phone here")
        }
    }

    @ViewBuilder private func code(_ invite: PairingInvite?, until: Date?) -> some View {
        HStack(alignment: .center, spacing: Space.l) {
            if let invite, !invite.rows.isEmpty { PairingCodeView(rows: invite.rows, fit: 136) }
            VStack(alignment: .leading, spacing: Space.s) {
                if let name = model.updatingName { Text(PhoneWords.updateHeading(name)).ink(.strong) }
                Text(PhoneWords.scanThis).ink(.strong).fixedSize(horizontal: false, vertical: true)
                if until != nil {
                    SettingsExpiry(words: PhoneWords.validFor(model.secondsLeft), fraction: Double(model.secondsLeft) / 120)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.m)
        .background(Tone.fill1, in: Radius.shape(Radius.group))
        .transition(.arrive)
        if let invite {
            ListCard {
                ListRow("Or type this in the app", note: copied ? .done("Copied. Paste it in FERB on your phone.") : .plain(invite.code)) {
                    ActionButton("Copy Code", phase: copied ? .done("Copied") : .idle, compact: true) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(invite.code, forType: .string)
                        copied = true
                    }
                }
                .help(invite.code)
                .accessibilityValue(invite.code)
                ListRow("Make a new code", "This one stops working") {
                    Button("New Code") { copied = false; Task { await model.newCode() } }.buttonStyle(.ferb(.regular, compact: true))
                }
            }
        }
    }
}

// MARK: - Phone › Terminal sessions (HAND-730, T-1367)

/// The switch for the hook at the top of ~/.zshrc, read and changed only through FERB's own command; what it last said
/// and why a change didn't take, on its line; FERB's full explanation under it, read before the switch.
struct TerminalPage: View {
    @ObservedObject var model: TerminalSessionsModel
    @State private var changed = false

    var body: some View {
        ListCard {
            ListRow(TerminalSessionsWords.title, note: note, dimmed: !model.available) {
                if model.installed == nil && model.available && model.busy {
                    Skeleton(width: 34, height: 20, radius: 10)
                } else {
                    HStack(spacing: Space.s) {
                        FerbSwitch(TerminalSessionsWords.title, isOn: Binding(get: { model.installed ?? false }, set: { on in
                            changed = true
                            model.set(on)
                        }))
                        .disabled(!model.available || model.busy || model.installed == nil)
                        .opacity(!model.available || model.busy ? 0.45 : 1)
                        .accessibilityIdentifier("terminal-sessions-switch")
                    }
                }
            }
        }
        SettingsParagraph(TerminalSessionsWords.explain)
            .task { model.load() }
    }

    private var note: RowNote? {
        if !model.available { return .plain(TerminalSessionsWords.onlyInTheApp) }
        if model.busy { return .working(workingWords(TerminalSessionsWords.changing)) }
        if let problem = model.problem { return .failed(problem) }
        if changed, let on = model.installed {
            return .done(on ? "On. New terminals on this Mac start through FERB." : "Off. New terminals open as usual.")
        }
        return nil
    }
}

// MARK: - Phone › Your own relay (PHN-205, PHN-219, PHN-418, PHN-453)

/// How phones connect now; the phones that haven't connected since the relay changed (PHN-220, PHN-590: "Settings →
/// Phone says so plainly"); the owner's relay, Always use it, and Stop using it, which asks first (APP-1142); or the
/// line to paste (a hidden field: it carries the relay's token, rule 7), Test, then Use this relay; and how to set one
/// up, with the commands to copy.
struct RelayPage: View {
    @ObservedObject var model: PhoneSettingsModel
    @State private var byAddress = false
    @State private var stopping = false

    var body: some View {
        Group {
            if let link = model.link {
                connects(link)
                if let handover = link.handover, handover.phonesWaiting > 0 {
                    if handover.closed {
                        ListCard(tint: .asks) {
                            ListRow(handover.phonesWaiting == 1 ? "1 phone can’t find this Mac now"
                                    : "\(handover.phonesWaiting) phones can’t find this Mac now",
                                    note: .asks("Stop using your relay below, open FERB on it, then set the relay again"))
                            // the way back is the row below, Stop using my relay: no button here (settings.phone)
                            .help(PhoneWords.phonesLeftBehind(handover.phonesWaiting))
                        }
                    } else {
                        ListCard {
                            ListRow(handover.phonesWaiting == 1 ? "1 phone hasn’t connected since you changed the relay"
                                    : "\(handover.phonesWaiting) phones haven’t connected since you changed the relay",
                                    handover.closesAt.map { "FERB keeps the way to this Mac open until \($0.formatted(date: .abbreviated, time: .omitted)); they switch next time" }
                                        ?? "They switch to your relay the next time they connect")
                                .help(PhoneWords.phonesToCome(handover.phonesWaiting, until: handover.closesAt))
                        }
                    }
                }
                if let address = link.ownRelay { ownRelay(link, address: address) } else { entry }
            } else {
                ListCard {
                    ListRow("How phones connect", note: model.linkProblem.map { .failed($0) } ?? .working("Asking FERB’s phone link"))
                }
            }
            if model.link?.ownRelay == nil && !(answered) { howTo }
        }
        .settingsAsk(stopping ? SettingsAsk(
            id: "stopRelay", title: PhoneWords.stopRelayTitle, message: PhoneWords.stopRelayMessage,   // decision: APP-1142
            confirm: PhoneWords.stopRelayConfirm, working: "Stopping",
            onCancel: { stopping = false },
            act: { await model.stopUsingRelay(); stopping = false }) : nil)
    }

    private var answered: Bool {
        if case .reachable? = model.relayResult { return true }
        return false
    }

    // MARK: How phones connect

    private func connects(_ link: LinkStatus) -> some View {
        ListCard("How phones connect") {
            ListRow("Directly", "On any Wi-Fi or on mobile data, not only this Mac’s network") {
                RowValue(link.alwaysUseRelay && link.ownRelay != nil ? "Never" : "When they can")
            }
            if link.ownRelay != nil {
                ListRow("Through your relay", note: relayNote(link)) { RowValue(link.alwaysUseRelay ? "Always" : "Otherwise") }
                    .help(link.line)
            } else {
                ListRow("Through FERB’s shared relay", note: sharedNote(link)) { RowValue("Otherwise") }
                    .help(link.line)
            }
        }
    }

    private func relayNote(_ link: LinkStatus) -> RowNote {
        switch link.relay {
        case .own: return .plain(link.alwaysUseRelay ? PhoneWords.statusOwnAlways : PhoneWords.statusOwn)
        case .ownDown: return .working(PhoneWords.statusOwnDown)
        case .ownFallback: return .failed("Can’t be reached, so phones use the shared relay until it’s back")
        case .shared: return .plain(PhoneWords.statusOwn)
        }
    }

    private func sharedNote(_ link: LinkStatus) -> RowNote {
        if case .shared(false) = link.relay { return .plain("This Mac isn’t connected to a relay yet; phones still connect directly") }
        return .plain("Messages, questions and Stop; pictures and files wait for direct")
    }

    // MARK: The owner's relay, in use

    private func ownRelay(_ link: LinkStatus, address: String) -> some View {
        ListCard {
            ListRow("Your relay", note: savedNote) { SettingsCode(address) }
            ListRow(PhoneWords.always, "Even when a direct connection is possible") {
                FerbSwitch(PhoneWords.always, isOn: Binding(get: { link.alwaysUseRelay }, set: { on in Task { await model.setAlwaysUseRelay(on) } }))
            }
            .help(PhoneWords.alwaysExplain)
            ListRow("Stop using my relay", "Phones go back to direct and the shared relay") {
                Button("\(PhoneWords.stopRelayConfirm)…") { stopping = true }.buttonStyle(.ferb(.regular, compact: true))
            }
        }
    }

    private var savedNote: RowNote? {
        if case .saved(let lines)? = model.relayResult { return .done(PhoneWords.savedNow + (lines.isEmpty ? "" : "")) }
        if let note = model.note, note == PhoneWords.relayStopped { return .done(note) }
        return nil
    }

    // MARK: The line to paste

    @ViewBuilder private var entry: some View {
        ListCard("Your own relay") {
            if byAddress {
                ListRow("Your relay’s address") {
                    FerbKit.FerbField(PhoneWords.addressField, text: $model.relayAddress).frame(width: 220)
                        .accessibilityLabel("Relay address")
                }
                ListRow(PhoneWords.tokenField, note: resultNote) {
                    HStack(spacing: Space.s) {
                        FerbKit.FerbField(PhoneWords.tokenField, text: $model.relayToken, secure: true).frame(width: 150)
                            .accessibilityLabel(PhoneWords.tokenField)
                        relayButton
                    }
                }
            } else {
                ListRow("Your relay’s line", note: resultNote) {
                    HStack(spacing: Space.s) {
                        // FERB keeps the relay line in a hidden field: it carries the relay's token (rule 7)
                        FerbKit.FerbField(PhoneWords.relayLinkField, text: $model.relayLink, secure: true).frame(width: 190)
                            .accessibilityLabel("Relay line from the setup")
                        relayButton
                    }
                }
            }
            if case .reachable(let lines)? = model.relayResult {
                let steps = lines.filter { !$0.hasPrefix("Note: ") }
                if !steps.isEmpty { ListRow("What FERB checked", note: .plain(steps.joined(separator: " · "))).help(steps.joined(separator: "\n")) }
                ForEach(lines.filter { $0.hasPrefix("Note: ") }, id: \.self) { warning in
                    ListRow(firstSentence(warning), note: .asks(warning)).help(warning)
                }
            } else {
                ListRow(PhoneWords.useAddressInstead) {
                    FerbSwitch(PhoneWords.useAddressInstead, isOn: Binding(get: { byAddress }, set: { on in
                        byAddress = on
                        model.relayLink = ""; model.relayAddress = ""; model.relayToken = ""
                    }))
                }
                if let script = PhoneTab.bundledScript {
                    ListRow("FERB’s relay setup script", "To copy to your server") {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([script]) }
                            .buttonStyle(.ferb(.regular, compact: true))
                    }
                } else {
                    ListRow("FERB’s relay setup script", PhoneWords.scriptInSource, dimmed: true)
                }
            }
        }
    }

    @ViewBuilder private var relayButton: some View {
        if case .reachable? = model.relayResult {
            ActionButton("Use This Relay", phase: model.relayBusy ? .working("Saving") : .idle, rank: .primary, compact: true) {
                Task { await model.useRelay() }
            }
            .disabled(model.relayEntry.isEmpty || model.relayBusy)
        } else {
            ActionButton("Test", phase: model.relayBusy ? .working("Testing") : .idle, compact: true) {
                Task { await model.testRelay() }
            }
            .disabled(model.relayEntry.isEmpty || model.relayBusy)
        }
    }

    private var resultNote: RowNote {
        if model.relayBusy { return .working("Testing " + (model.relayHost ?? "your relay")) }
        switch model.relayResult {
        case .reachable?: return .done(PhoneWords.reachable)
        case .saved?: return .done(PhoneWords.savedNow)
        case .unreachable(let words)?: return .failed(words)
        case nil: return .plain("Paste the line its setup printed. It starts with ferbrelay://")
        }
    }

    // MARK: Setting one up (PHN-418)

    private var howTo: some View {
        ListCard("Setting one up") {
            ListRow("Get a small Linux server with systemd", "64 MB of memory and 100 MB of disk are enough")
            SettingsCommandRow(title: "Copy FERB’s relay setup script to it", command: "scp setup.sh root@your-server:")
            SettingsCommandRow(title: "On a shared server, allow TCP 7443 and UDP 7842, then",
                               command: "ssh root@your-server sh setup.sh --shared")
            SettingsCommandRow(title: "Or on a server of its own, with a DNS name",
                               command: "ssh root@relay.example.com sh setup.sh relay.example.com you@example.com")
            SettingsCommandRow(title: "To see whether a server is ready, changing nothing", command: "sh setup.sh --check --shared")
        }
        .help(PhoneWords.howToIntro + "\n\n" + PhoneWords.howToCheck)
    }
}

// MARK: - Phone › Recent activity

/// What phones did, newest first: today, then earlier; a refused call says so on its line.
struct ActivityPage: View {
    @ObservedObject var model: PhoneSettingsModel

    var body: some View {
        let names = model.names
        let rows = Array(model.activity.prefix(20))
        let today = rows.filter { $0.at.map(Calendar.current.isDateInToday) ?? false }
        let earlier = rows.filter { !($0.at.map(Calendar.current.isDateInToday) ?? false) }
        if rows.isEmpty {
            ListCard { ListRow(PhoneWords.noActivity, dimmed: true) }
        }
        if !today.isEmpty {
            ListCard("Today") { ForEach(today) { row in line(row, names: names) } }
        }
        if !earlier.isEmpty {
            ListCard("Earlier") { ForEach(earlier) { row in line(row, names: names) } }
        }
    }

    private func line(_ row: PhoneAuditRow, names: [String: String]) -> some View {
        let words = row.line(names: names)
        let refused = words.hasSuffix("(\(PhoneWords.refused))")
        let title = refused ? String(words.dropLast(PhoneWords.refused.count + 3)) : words
        return ListRow(title, note: refused ? .failed("Not allowed") : nil) {
            if let at = row.at {
                RowValue(Self.when(at))
            }
        }
    }
}

extension ActivityPage {
    /// "14:32" today, "Yesterday, 18:40", then "3 Nov, 09:12" (settings.phone: Recent activity).
    static func when(_ at: Date) -> String {
        let time = at.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(at) { return time }
        if Calendar.current.isDateInYesterday(at) { return "Yesterday, \(time)" }
        return "\(at.formatted(.dateTime.day().month(.abbreviated))), \(time)"
    }
}

extension PhoneTab {
    /// The newest thing a phone did, with when: "Sam’s iPhone sent a message at 14:32" (settings.phone: Resting); a day
    /// before today is named ("on 3 Dec at 14:32").
    func latest(_ row: PhoneAuditRow) -> String {
        let words = row.line(names: model.names)
        guard let at = row.at else { return words }
        let time = at.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(at) ? "\(words) at \(time)"
            : "\(words) on \(at.formatted(.dateTime.day().month(.abbreviated))) at \(time)"
    }

    /// The relay's setup script when FERB.app carries it (Contents/Resources/relay/setup.sh); nil in a build without.
    static var bundledScript: URL? { Bundle.main.url(forResource: "setup", withExtension: "sh", subdirectory: "relay") }
}

/// The pairing code as PHN-142 draws it: black on white whatever the appearance, a four-module white margin, whole
/// points per module (each a sharp square), about 320 points wide. `rows` are the link's own matrix (`1` is dark), so
/// every surface shows the same code.
struct PairingCodeView: View {
    let rows: [String]
    static let quiet = 4

    /// The largest whole-point module that keeps the code within `fit` points, never under 2.
    static func module(_ count: Int, fit: CGFloat = 320) -> CGFloat {
        max(2, (fit / CGFloat(count + 2 * quiet)).rounded(.down))
    }

    /// The side it is drawn within: 136 points on Settings' pairing page, as the lab draws it (settings.phone).
    var fit: CGFloat = 320

    var body: some View {
        let unit = Self.module(rows.count, fit: fit), side = unit * CGFloat(rows.count + 2 * Self.quiet)
        Canvas(rendersAsynchronously: false) { context, _ in
            context.withCGContext { cg in
                cg.setShouldAntialias(false)
                cg.interpolationQuality = .none
                cg.setFillColor(CGColor(gray: 1, alpha: 1))
                cg.fill(CGRect(x: 0, y: 0, width: side, height: side))
                cg.setFillColor(CGColor(gray: 0, alpha: 1))
                for (y, row) in rows.enumerated() {
                    for (x, cell) in row.utf8.enumerated() where cell == UInt8(ascii: "1") {
                        cg.fill(CGRect(x: CGFloat(x + Self.quiet) * unit, y: CGFloat(y + Self.quiet) * unit,
                                       width: unit, height: unit))
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(Radius.shape(Radius.inner))
        .environment(\.colorScheme, .light)
        .accessibilityElement()
        .accessibilityLabel("Pairing code to scan with your phone")
        .accessibilityAddTraits(.isImage)
    }
}

extension Notification.Name {
    /// A bus event of the phone area reached FERB.app (`userInfo`: topic, data); Settings → Phone reads it.
    static let ferbPhoneEvent = Notification.Name("FERBPhoneEvent")
}

@MainActor
extension NotchModel {
    /// The phone area's bus events (journal 106). Settings → Phone follows each; a phone asking to pair also reaches the
    /// owner wherever he is: the notch opens with a line naming the phone and its code and a button to Settings → Phone,
    /// where the Yes is given. Nothing here answers it.
    func receivePhoneEvent(topic: String, data: [String: Any]) {
        NotificationCenter.default.post(name: .ferbPhoneEvent, object: nil, userInfo: ["topic": topic, "data": data])
        // GATE-618: the quiet "Are you back?" line, turned into the welcome in place; no sound, no notch opening
        // APP-1107: shown above the composer, never kept in the chat
        if topic == "screen.until_back" {
            switch data["state"] as? String {
            case "started", "checking", "resumed": untilBackHolds = true
            case "ended": untilBackHolds = false
            default: break
            }
            var next = alerts
            if ScreenBackLine.apply(data, to: &next) { changeAlerts { $0 = next } }
            return
        }
        guard topic == "phone.pair_requested", let request = data["request_id"] as? String ?? data["phone"] as? String else { return }
        let name = (data["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? PhoneWords.unnamedPhone
        let card = ResultCard(["type": "page", "page": "phone", "line": PhoneWords.openPhoneSettings])
        // a paired phone replacing its fingerprint key is no pairing: it says so (an update, never "wants to pair")
        let text = data["update"] as? Bool == true ? PhoneWords.notchAsksUpdate(name) : PhoneWords.notchAsks(name)
        showOwnAlert(id: "phone-pair-" + request, text: text, card: card)
        announceAttention("phone-pair:" + request)
    }
}
