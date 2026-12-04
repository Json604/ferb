import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings → General (T-1369): the FERB account, opening at login and updates, the introduction again and turning FERB
// off, in three cards. The account's details are one step in (General › Account), and so is signing in (General ›
// Sign in to FERB). Every word about the account, login, updates and turning off is FERB's own (AccountWords,
// LoginItemPlan, UpdatePlan, TurnOffPlan), shortened to one line where a row needs it.

/// The account's lines, one line each, as the settings lab writes them (settings.account).
enum AccountLines {
    static func ended(_ ended: AccountEnded) -> String {
        switch ended {
        case .deleted: return "Your FERB account was deleted on another device"
        case .expired: return "Your sign-in ended after 180 days without use"
        case .ended: return "Your sign-in to FERB on this Mac ended"
        }
    }
    static let sameAccount = "The same account on your Mac and your phone"
    static let checkTrouble = "FERB couldn’t check your sign-in just now. It tries again later."
    static let deleteFailed = "FERB couldn’t delete your account. Check your connection and try again."
    static let deleteNeedsSignIn = "FERB needs you to sign in again before it can delete it"
    static let waiting = "Continue in your browser. FERB comes back here when you’re done."
    static let signOutTitle = "Sign out of FERB on this Mac?"
    static let signOutMessage = "You’ll need to sign in again to keep using FERB."
    static let deleteTitle = "Delete your FERB account?"
    static func deleteMessage(_ email: String) -> String {
        "This deletes \(email)’s account and signs FERB out on all your devices. It can’t be undone."
    }
    /// "Google and Apple", from the providers the account signs in with.
    static func providers(_ info: AccountInfo) -> String {
        joinedWords(AccountProvider.allCases.filter { info.providers.contains($0.rawValue) }.map(\.title))
    }
}

struct GeneralTab: View {
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions
    @ObservedObject var models: SettingsModels
    @State private var automaticSaid: RowNote?
    @State private var turnOffQuestion: (title: String, message: String)?
    /// The last Turn Off didn't work: said on its row's line until tried again.
    @State private var turnOffFailed = false

    private var testCopy: Bool { actions.setup == nil }

    var body: some View {
        Group {
            if testCopy { SettingsTestCopy(detail: "These are set in the installed FERB.app, so they can’t be changed here.") }
            accountCard
            ListCard(tint: needsYou ? .asks : .none) {
                loginRow
                updateRows
            }
            ListCard {
                ListRow("Replay the introduction", "FERB walks you through the notch again. Your setup stays saved.",
                        dimmed: actions.replayIntro == nil) {
                    Button("Replay Intro") { actions.replayIntro?() }
                        .buttonStyle(.ferb(.regular, compact: true))
                        .disabled(actions.replayIntro == nil)
                }
                // APP-1110: off for good, kept out of the menu bar; opening FERB.app turns it on again
                ListRow(TurnOffPlan.action, note: turnOffFailed ? .failed(TurnOffPlan.failed) : .plain(TurnOffPlan.detail),
                        dimmed: actions.turnOff == nil) {
                    Button(TurnOffPlan.confirm) { turnOff() }
                        .buttonStyle(.ferb(.destructive, compact: true))
                        .disabled(actions.turnOff == nil)
                }
            }
        }
        .settingsAsk(turnOffAsk)
    }

    private var needsYou: Bool {
        if actions.loginItems?.needsApproval == true { return true }
        if case .asking? = actions.updates?.status { return true }
        return false
    }

    // MARK: The account

    @ViewBuilder private var accountCard: some View {
        if let account = actions.account {
            switch account.state {
            case .unknown:
                ListCard { ListRow("Your FERB account", note: .working(workingWords(AccountPage.checking))) }
            case .signedIn(let info):
                ListCard {
                    SettingsLinkRow(action: { selection.open(.account) }) {
                        ListRow(AccountWords.signedInAs(info.email), note: justSignedIn(account, info)) { RowChevron() }
                    }
                }
            case .signedOut:
                if let ended = account.ended {
                    ListCard(tint: .failed) {
                        SettingsLinkRow(action: { selection.open(.signIn) }) {
                            ListRow("Sign in to FERB again", note: .failed(AccountLines.ended(ended))) { RowChevron() }
                        }
                    }
                    .help(ended.words)
                } else {
                    ListCard(tint: .asks) {
                        SettingsLinkRow(action: { selection.open(.signIn) }) {
                            ListRow("Sign in to FERB", note: .plain(firstSentence(AccountWords.sameAccount))) { RowChevron() }
                        }
                    }
                }
            }
        } else {
            ListCard { ListRow("Your FERB account", "Your FERB account is set up in FERB.app.", dimmed: true) }
        }
    }

    /// Said once after a sign-in made here: signed in, and the phones of an earlier account removed (REL-453).
    private func justSignedIn(_ account: AccountSession, _ info: AccountInfo) -> RowNote? {
        guard models.accountJustSignedIn else { return nil }
        return account.removedPhones.isEmpty ? .done("You’re signed in. FERB is ready on this Mac.")
            : .done("Signed in. Phones paired to your earlier account were removed.")
    }

    // MARK: Opening at login

    @ViewBuilder private var loginRow: some View {
        if let login = actions.loginItems {
            if login.needsApproval {
                ListRow("Open FERB at login", note: .asks("macOS wants your OK: switch FERB on in Login Items")) {
                    Button("Open Login Items…") { login.openSystemSettings() }.buttonStyle(.ferb(.regular, compact: true))
                }
                .help(LoginItemPlan.approvalNote)
            } else {
                ListRow("Open FERB at login", note: loginNote(login), dimmed: !login.available) {
                    // the switch only: a failure is said on the line (settings.general, Login failed; APP-1192)
                    FerbSwitch("Open FERB at login", isOn: Binding(get: { login.enabled }, set: { login.setEnabled($0) }))
                        .disabled(!login.available)
                        .opacity(login.available ? 1 : 0.45)
                }
                .help(login.note ?? "")
            }
        } else {
            ListRow("Open FERB at login", "Only the installed FERB.app opens at login.", dimmed: true) {
                FerbSwitch("Open FERB at login", isOn: .constant(false)).disabled(true).opacity(0.45)
            }
        }
    }

    private func loginNote(_ login: LoginItemController) -> RowNote {
        if !login.available { return .plain("Only the installed FERB.app opens at login.") }
        if let note = login.note {
            if note.hasPrefix("FERB couldn't set itself") { return .failed("FERB couldn’t set itself to open at login, so this is off") }
            return .plain("macOS refused FERB’s login item, so FERB opens at login another way")
        }
        return .plain("FERB is in the notch as soon as you log in")
    }

    // MARK: Updates

    @ViewBuilder private var updateRows: some View {
        if let updates = actions.updates {
            UpdateRows(updates: updates, version: actions.appVersion, said: $automaticSaid)
        } else {
            ListRow("Install updates automatically", "They install when no task is running", dimmed: true) {
                FerbSwitch("Install updates automatically", isOn: .constant(true)).disabled(true).opacity(0.45)
            }
            ListRow("Updates", actions.appVersion.map { "FERB \($0)" }, dimmed: true) {
                Button("Check Now") {}.buttonStyle(.ferb(.regular, compact: true)).disabled(true)
            }
        }
    }

    // MARK: Turning off

    private func turnOff() {
        guard let turnOff = actions.turnOff else { return }
        turnOffFailed = false
        let running = actions.runningTasks()
        if let question = TurnOffPlan.question(running: running.count) {
            turnOffQuestion = (question, TurnOffPlan.message(running))
        } else {
            Task { turnOffFailed = !(await turnOff()) }
        }
    }

    private var turnOffAsk: SettingsAsk? {
        guard let question = turnOffQuestion, let turnOff = actions.turnOff else { return nil }
        return SettingsAsk(id: "turnOff", title: question.title, message: question.message, confirm: TurnOffPlan.stopAndConfirm,
                           working: "Turning off", onCancel: { turnOffQuestion = nil },
                           act: { turnOffFailed = !(await turnOff()); turnOffQuestion = nil })
    }
}

/// Settings → General's two update rows (APP-945, APP-946): the switch, and where updates stand in FERB's words, with
/// the one button the moment needs. Sparkle's own windows still show the release notes, the download and the install.
struct UpdateRows: View {
    @ObservedObject var updates: UpdateCoordinator
    let version: String?
    @Binding var said: RowNote?

    var body: some View {
        ListRow("Install updates automatically", note: said ?? .plain("They install when no task is running")) {
            FerbSwitch("Install updates automatically", isOn: Binding(get: { updates.automatic }, set: { on in
                updates.automatic = on
                said = RowSaid.saved
            }))
        }
        ListRow("Updates", note: note) { control }
            // MAC-12 (APP-1165): Sparkle's own words for a failure stay in the log, never on screen
            .help(updates.lastResult.map { "Last update check, \($0.at.formatted(date: .abbreviated, time: .shortened)): "
                + ($0.failed ? UpdateWords.didntFinish : $0.text) } ?? "")
    }

    /// The row's line, in the lab's words (settings.general).
    private var note: RowNote {
        let mine = version.map { "FERB \($0)" } ?? "FERB"
        switch updates.status {
        case .quiet:
            guard let last = updates.lastResult else { return .plain(mine) }
            // APP-658: a failure is seen here, not only kept
            if last.failed { return .failed("\(mine) · last check \(UpdateWhen.said(last.at)): " + UpdateWords.didntFinish) }
            return .plain("\(mine) · last checked \(UpdateWhen.said(last.at))")
        case .checking: return .working("Checking for updates")
        case .checkFailed: return .failed("FERB couldn’t check just now. It tries again later.")
        case .upToDate:
            let when = updates.lastResult.map { Date().timeIntervalSince($0.at) < 60 ? "just now" : UpdateWhen.said($0.at) } ?? "just now"
            return .done("\(mine) is up to date. Checked \(when).")
        case .available(let found):
            return .plain("FERB \(found) is available." + (version.map { " You have \($0)." } ?? ""))
        case .asking(let found): return .asks("FERB \(found) is ready. You’ll allow its permissions once more after it.")
        case .waiting(let found, let work): return .plain("FERB \(found) installs when \(UpdateWhen.finishes(work))")
        case .installing(let found): return .working("Installing FERB \(found). It reopens as you left it.")
        case .failed: return .failed("FERB couldn’t install the update. It tries again later.")
        case .downloading(let found, _, _): return .working("Downloading FERB \(found)")
        case .downloaded(let found): return .done("FERB \(found) is downloaded and checked")
        }
    }

    @ViewBuilder private var control: some View {
        switch updates.status {
        case .waiting, .installing:
            EmptyView()
        case .downloading(_, let received, let total):
            RowDownload(received: received, total: total)
        case .downloaded:
            ActionButton("Install and Restart", rank: .primary, compact: true) { updates.installDownloaded() }
        case .failed:
            ActionButton("Try Again", compact: true) { updates.check() }
        default:
            switch updates.button {
            case .install(let title):
                ActionButton(title, rank: .primary, compact: true) { updates.install() }
            case .checking:
                Button("Check Now") {}.buttonStyle(.ferb(.regular, compact: true)).disabled(true)
            case .check:
                Button("Check Now") { updates.check() }.buttonStyle(.ferb(.regular, compact: true))
            }
        }
    }
}

/// When an update line says FERB last checked: "today at 9:12", "yesterday at 18:20", "on 3 Dec at 9:12".
enum UpdateWhen {
    static func said(_ date: Date, now: Date = Date()) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "today at " + time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday at " + time
        }
        // within the week, the day's name ("on Monday at 11:40", window.data: Files to put back)
        if let week = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)), date >= week, date < now {
            return "on " + date.formatted(.dateTime.weekday(.wide)) + " at " + time
        }
        return "on " + date.formatted(.dateTime.day().month(.abbreviated)) + " at " + time
    }

    /// "“Book a table for four” finishes", "“A” and “B” finish".
    static func finishes(_ work: [String]) -> String {
        let named = work.map { "“\($0)”" }
        guard named.count > 1 else { return (named.first ?? "a task") + " finishes" }
        return named.dropLast().joined(separator: ", ") + " and " + named[named.count - 1] + " finish"
    }
}

/// A measured download in a row's control place: a thin bar and the count in megabytes beside it (the lab's RowDownload).
struct RowDownload: View {
    let received: UInt64
    let total: UInt64

    var body: some View {
        let megabytes = { (bytes: UInt64) in Int((Double(bytes) / 1_000_000).rounded()) }
        HStack(spacing: Space.s) {
            ProgressBar(total > 0 ? min(Double(received) / Double(total), 1) : 0, tint: Lamp.blue, height: 3).frame(width: 120)
            Text(total > 0 ? "\(megabytes(received)) of \(megabytes(total)) MB" : "\(megabytes(received)) MB")
                .ink(.note, .dim).monospacedDigit()
                .contentTransition(.numericText()).frame(width: 74, alignment: .trailing)
        }
    }
}

/// A whole row that opens a page one step in: the row brightens under the pointer and a click opens it.
struct SettingsLinkRow<Row: View>: View {
    let action: () -> Void
    @ViewBuilder var row: Row
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            row
                .contentShape(Rectangle())
                .background(alignment: .leading) {
                    Radius.shape(Radius.chip).fill(hovered ? Tone.fill1 : .clear)
                        .padding(.leading, -8).padding(.trailing, 6).padding(.vertical, 5)
                }
        }
        .buttonStyle(SinkOnly())
        .ferbHover(pointing: true, label: "row") { hovered = $0 }
        .animation(Motion.hover, value: hovered)
    }
}

// MARK: - General › Account

/// Who is signed in to FERB on this Mac (APP-1138), signing out and deleting the account, each asked first. The tokens
/// are never shown; signing out or deleting brings the account step back at once (signed out blocks FERB.app).
struct AccountPage: View {
    @ObservedObject var account: AccountSession
    @State private var asking: Asking?
    @State private var failure: String?

    enum Asking: Equatable { case signOut, delete(String) }
    static let checking = "Checking your FERB account…"

    var body: some View {
        Group {
            if let info = account.account {
                ListCard {
                    ListRow("Signed in as", note: account.checkTrouble ? .plain(AccountLines.checkTrouble)
                            : .plain(AccountLines.sameAccount)) {
                        RowValue(info.email)
                    }
                    if !info.providers.isEmpty {
                        ListRow("Signs in with") { RowValue(AccountLines.providers(info)) }
                    }
                }
                ListCard {
                    ListRow("Sign out of FERB on this Mac", "You’ll sign in again to keep using FERB") {
                        Button("Sign Out…") { asking = .signOut }.buttonStyle(.ferb(.regular, compact: true))
                            .disabled(account.busy)
                    }
                    ListRow("Delete your FERB account", note: deleteNote) {
                        Button("Delete…") { failure = nil; asking = .delete(info.email) }
                            .buttonStyle(.ferb(.destructive, compact: true))
                            .disabled(account.busy)
                    }
                }
            } else {
                ListCard {
                    ListRow("Your FERB account", note: account.state == .unknown ? .working(workingWords(Self.checking))
                            : .plain(account.ended.map { AccountLines.ended($0) } ?? "You’re not signed in to FERB."))
                }
            }
        }
        .settingsAsk(ask)
    }

    private var deleteNote: RowNote {
        if let failure {
            if failure == AccountWords.deleteNeedsSignIn { return .asks(AccountLines.deleteNeedsSignIn) }
            return .failed(failure == AccountWords.deleteFailed ? AccountLines.deleteFailed : failure)
        }
        return .plain("Signs FERB out on all your devices. It can’t be undone.")
    }

    private var ask: SettingsAsk? {
        switch asking {
        case .signOut?:
            return SettingsAsk(id: "signOut", title: AccountLines.signOutTitle, message: AccountLines.signOutMessage,
                               confirm: "Sign Out", working: "Signing out",
                               onCancel: { asking = nil }, act: { await account.signOut(); asking = nil })
        case .delete(let email)?:
            return SettingsAsk(id: "delete", title: AccountLines.deleteTitle, message: AccountLines.deleteMessage(email),
                               confirm: "Delete Account", working: "Deleting",
                               onCancel: { asking = nil },
                               act: {
                                   if !(await account.deleteAccount()) { failure = account.line ?? AccountWords.deleteFailed }
                                   asking = nil
                               })
        case nil:
            return nil
        }
    }

    /// FERB's question as one sentence: its first sentence is the sheet's title, the rest its message.
    static func split(_ question: String) -> (String, String) {
        guard let end = question.firstIndex(of: "?") else { return (question, "") }
        let title = String(question[...end])
        let rest = question[question.index(after: end)...].trimmingCharacters(in: .whitespaces)
        return (title, rest)
    }
}

// MARK: - General › Sign in to FERB

/// The provider's own mark (APP-1140) and "Continue" on a white button a row's control high (settings.account's
/// SignInButton): white at 0.92, the control's radius, pure white with the pointing hand under the pointer. The row
/// names the provider, so the button doesn't say it again.
struct SettingsSignInButton: View {
    let provider: AccountProvider
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                switch provider {
                case .google: GoogleG(size: 12)
                case .apple:
                    Image(systemName: "apple.logo").resizable().scaledToFit().frame(height: 12).foregroundStyle(Color.black)
                }
                Text("Continue")
            }
            .frame(minWidth: 96)
            .font(Ink.label.font)
            .foregroundStyle(Tone.ink0)
            .padding(.horizontal, Space.m)
            .frame(minHeight: Metric.control)
            .background(hovered ? Color.white : Tone.text.opacity(0.92), in: Radius.shape(Radius.control))
            .contentShape(Radius.shape(Radius.control))
        }
        .buttonStyle(SinkOnly())
        .onHover { hovered = $0 }
        .pointingHand()
        .animation(Motion.hover, value: hovered)
    }
}

/// Signing in to FERB from Settings (APP-1138, APP-1140): Google and Apple, each a row with its own button; the browser
/// does the rest and FERB comes back here. The link can be copied when the browser didn't open; each failure is said
/// on its provider's row in FERB's words.
struct SignInPage: View {
    @ObservedObject var account: AccountSession
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var models: SettingsModels
    @State private var using: AccountProvider?
    @State private var copied = false

    private var waiting: Bool { account.busy && using != nil }

    var body: some View {
        Group {
            ListCard {
                provider(.google)
                provider(.apple)
            }
            if waiting {
                ListCard {
                    ListRow("The browser didn’t open?", note: copied ? .done(AccountWords.linkCopied)
                            : .plain("Copy the sign-in link and paste it into your browser")) {
                        ActionButton("Copy Link", phase: copied ? .done("Copied") : .idle, compact: true) {
                            guard let link = account.pendingLink else { return }
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link.absoluteString, forType: .string)
                            copied = true
                        }
                        .disabled(account.pendingLink == nil)
                    }
                }
                .transition(.arrive)
            }
        }
        .animation(Motion.move, value: waiting)
    }

    private func provider(_ provider: AccountProvider) -> some View {
        let mine = using == provider
        return ListRow(provider.title, note: note(provider), dimmed: waiting && !mine) {
            if waiting && mine {
                Button(AccountWords.cancel) { account.cancelSignIn() }.buttonStyle(.ferb(.regular, compact: true))
            } else {
                SettingsSignInButton(provider: provider) { start(provider) }
                    .opacity(waiting ? 0.4 : 1)
                    .disabled(waiting)
                    .accessibilityLabel(provider == .google ? AccountWords.google : AccountWords.apple)
            }
        }
    }

    private func note(_ provider: AccountProvider) -> RowNote? {
        guard using == provider else { return nil }
        if account.busy { return .working(AccountLines.waiting) }
        if let line = account.line { return line == AccountWords.cancelled ? .plain(line) : .failed(line) }
        return nil
    }

    private func start(_ provider: AccountProvider) {
        using = provider
        copied = false
        Task {
            if await account.signIn(provider) {
                models.accountJustSignedIn = true
                selection.back()
            }
        }
    }
}
