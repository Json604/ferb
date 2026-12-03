import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings → Browsers (T-1369): each browser is one row with its state in a few words, its profiles one step in (each
// with its state, its extension version and its one button); Pair all as one row that counts as it goes; FERB's own
// Google account one step in (APP-1); and the profile FERB browses as without one. The page re-reads setup.browsers
// every 3 s while shown (APP-883); pairing happens only on the owner's click (rule 5).

/// The browsers' words, one line each, from FERB's own (ProfileSetupState, BrowserProfileRow.stateText, APP-883).
enum BrowserLines {
    /// A profile that needs the owner, in one line.
    static func attention(_ profile: BrowserProfileRow) -> String {
        if !profile.problem.isEmpty { return "Not connected: " + profile.problem }
        if profile.tooOld { return "FERB’s extension here is too old to pair: version \(profile.version)" }
        if profile.staleKey { return "Its extension holds an older pairing. Pair fixes it." }
        if profile.needsPairing { return "FERB’s extension here is a new copy: pair it again" }
        return profile.stateText
    }

    /// A profile's state in a few words, for its line.
    static func state(_ profile: BrowserProfileRow) -> String {
        switch profile.state {
        case .paired: return profile.connected ? "connected" : "not open now"
        case .on: return "on, not paired yet"
        case .installed: return "added; turn it on in the browser"
        case .notInstalled: return "not added"
        case .removed: return "removed earlier"
        }
    }

    /// A browser's state in a few words, at its row's end.
    static func value(_ browser: BrowserRow) -> String {
        let profiles = browser.profiles
        if profiles.contains(where: \.tooOld) { return "Needs an update" }
        if profiles.contains(where: { $0.staleKey || $0.needsPairing || !$0.problem.isEmpty }) { return "Needs pairing again" }
        let paired = profiles.filter { $0.state == .paired }.count
        if profiles.isEmpty { return "No profiles" }
        if paired == 0 { return "Not paired" }
        if paired == profiles.count { return profiles.count == 1 ? "Paired" : "All paired" }
        return "\(paired) of \(profiles.count) paired"
    }
}

struct BrowsersTab: View {
    @ObservedObject var setup: SetupModel
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var models: SettingsModels
    /// Pair all was pressed here: its result is said on its row.
    @State private var pairedAll = false

    var body: some View {
        if setup.daemonSilent {
            SettingsWait(words: "FERB isn’t answering yet", detail: "This fills in as soon as it’s back. Nothing here is from before.",
                         working: false)
            SettingsSkeleton(rows: 3, control: 90)
            SettingsSkeleton(rows: 2, control: 110)
        } else if let snapshot = setup.browsers {
            tab(snapshot)
        } else {
            SettingsWait(words: "Looking for browsers on this Mac")
            SettingsSkeleton(rows: 3, control: 90)
            SettingsSkeleton(rows: 1, control: 60)
            SettingsSkeleton(rows: 2, control: 110)
        }
    }

    @ViewBuilder private func tab(_ snapshot: BrowserSnapshot) -> some View {
        if !snapshot.problem.isEmpty {
            ListCard(tint: .failed) { ListRow("Browsers aren’t connected", note: .failed(snapshot.problem)) }
                .help(snapshot.problem)
        }
        ListCard {
            if snapshot.browsers.isEmpty {
                ListRow("No browsers yet", "No Chrome-family browser has been opened on this Mac yet.")
            }
            ForEach(snapshot.browsers) { browser in
                SettingsLinkRow(action: { selection.open(.browser(browser.browser, label: browser.label)) }) {
                    ListRow(browser.label, note: note(browser)) { RowChevron(BrowserLines.value(browser)) }
                }
            }
            // HAND-415: named, never passed over
            ForEach(snapshot.unsupported) { other in
                ListRow(other.app, note: .plain(other.message)) { RowValue("Not supported") }
            }
        }
        if offersPair(snapshot) || setup.pairing || pairedAll {
            ListCard {
                ListRow("Pair the profiles that are ready", note: pairNote(snapshot)) {
                    ActionButton(pairedAll && setup.message != nil ? "Try Again" : "Pair All",
                                 phase: setup.pairing ? .working("Pairing") : .idle, compact: true) {
                        pairedAll = true
                        Task { await setup.pairAll() }
                    }
                    .disabled(setup.pairing || !offersPair(snapshot))
                }
                .help(pairedAll ? setup.message ?? "" : "")
            }
        }
        ListCard {
            SettingsLinkRow(action: { selection.open(.ownAccount) }) {
                ListRow("FERB’s own Google account", note: models.said["browsers.own"]
                        ?? .plain("For its own sign-ups and codes, so it never needs yours")) {
                    RowChevron(setup.identity?.isSetUp == true ? "Set up" : "Not set up")
                }
            }
            if setup.identity?.isSetUp != true { OwnerProfileRow(setup: setup) }
        }
    }

    /// HAND-564: also when a paired profile needs pairing again (an older key, a new copy).
    private func offersPair(_ snapshot: BrowserSnapshot) -> Bool {
        snapshot.browsers.contains { $0.profiles.contains(where: \.offersPair) }
    }

    private func note(_ browser: BrowserRow) -> RowNote {
        if let profile = browser.profiles.first(where: { !$0.ferbIdentity && ($0.needsAttention || $0.staleKey) }) {
            return .asks(BrowserLines.attention(profile))
        }
        let names = browser.profiles.map { $0.ferbIdentity ? "FERB" : $0.name }
        return .plain(names.isEmpty ? "No profiles yet" : joinedWords(names))
    }

    private func pairNote(_ snapshot: BrowserSnapshot) -> RowNote {
        if setup.pairing {
            // HAND-412: each profile's pairing as it lands
            guard let progress = setup.pairProgress, progress.tried > 0 else { return .working("Pairing") }
            let now = progress.pairing.first.map { "Pairing \($0.title): " } ?? "Pairing: "
            return .working(now + "\(progress.landed) of \(progress.tried) done")
        }
        if pairedAll {
            if let message = setup.message { return .failed(firstLine(message)) }
            if setup.pairProgress?.allPaired == true || setup.pairProgress != nil { return .done("Paired just now") }
        }
        let ready = snapshot.browsers.flatMap { browser in
            browser.profiles.filter(\.offersPair).map { "\($0.name) in \(browser.label)" }
        }
        return .plain(ready.isEmpty ? "Every profile with FERB on is paired" : joinedWords(ready) + (ready.count == 1 ? " is ready to pair" : " are ready to pair"))
    }
}

/// Without its own account, FERB browses as the owner in the paired profile they pick here (APP-1).
struct OwnerProfileRow: View {
    @ObservedObject var setup: SetupModel

    var body: some View {
        let paired = (setup.browsers?.browsers ?? []).flatMap { browser in
            browser.profiles.filter { $0.state == .paired && !$0.ferbIdentity }.map { (browser.label, $0) }
        }
        let current = setup.identity?.ownerProfile ?? ""
        let shown = paired.first(where: { $0.1.id == current }).map { "\($0.0): \($0.1.name)" } ?? "A profile I name in each request"
        ListRow("Your profile for tasks", note: .plain("Without its own account, FERB browses as you here")) {
            SettingsPicker(shown: shown, label: "Your profile for tasks",
                           selection: Binding(get: { current }, set: { value in Task { await setup.browseAsOwner(in: value) } }),
                           choices: [SettingsChoice("", "A profile I name in each request")]
                               + paired.map { SettingsChoice($0.1.id, ProfileName.join("\($0.0): \($0.1.name)", $0.1.email)) })
        }
        .help(setup.identityLine ?? "")
    }
}

// MARK: - Browsers › one browser

/// One browser's profiles (APP-883): each with its account, its state as it stands, its extension's version and its
/// one button: Add to (the store page opens in that profile, then FERB waits for the extension, HAND-413), Pair, or
/// Stop waiting. The unpacked-extension way stays under a browser that takes the extension only by hand.
struct BrowserPage: View {
    @ObservedObject var setup: SetupModel
    let name: String
    /// The profile whose last action is said on its line.
    @State private var acted: String?

    var body: some View {
        if let snapshot = setup.browsers, let browser = snapshot.browsers.first(where: { $0.browser == name }) {
            ListCard {
                ForEach(browser.profiles) { profile in row(browser, profile) }
            }
            if browser.manual {
                ListCard {
                    ListRow("Or load it unpacked from the browser’s extensions page, in Developer mode", snapshot.extensionDir)
                        .help(snapshot.extensionDir)
                }
            }
        } else if setup.browsers != nil {
            ListCard { ListRow("This browser isn’t on this Mac any more", dimmed: true) }
        } else {
            SettingsWait(words: "Looking for browsers on this Mac")
            SettingsSkeleton(rows: 3, control: 70)
        }
    }

    private func row(_ browser: BrowserRow, _ profile: BrowserProfileRow) -> some View {
        let waiting = setup.addWait?.id == profile.id
        return ListRow(profile.name + (profile.ferbIdentity ? " (FERB’s own)" : ""), note: note(profile, waiting: waiting)) {
            if waiting {
                Button("Stop Waiting") { setup.stopWatchingForExtension() }.buttonStyle(.ferb(.regular, compact: true))
            } else if profile.state.canAdd {
                Button("Add to \(browser.label)") {
                    acted = profile.id
                    Task { await setup.addExtension(profile) }
                }
                .buttonStyle(.ferb(.regular, compact: true))
            } else if profile.tooOld || profile.state == .installed {
                // MAC-10, MAC-11 (APP-1165): FERB's page opened in that profile, where its extension is updated or
                // turned on; an added one is waited for, as after Add to
                Button("Open \(browser.label)") {
                    acted = profile.id
                    Task { await setup.addExtension(profile, watch: profile.state == .installed) }
                }
                .buttonStyle(.ferb(.regular, compact: true))
            } else if profile.offersPair {
                ActionButton("Pair", phase: setup.pairing && acted == profile.id ? .working("Pairing") : .idle, compact: true) {
                    acted = profile.id
                    Task { await setup.pairProfile(profile) }
                }
                .disabled(setup.pairing)
            } else if profile.state == .paired {
                RowValue("Paired")
            }
        }
        .help(profile.stateText + (profile.version.isEmpty ? "" : " · Extension \(profile.version)"))
    }

    private func note(_ profile: BrowserProfileRow, waiting: Bool) -> RowNote {
        if waiting {
            // HAND-413: after Add to, until FERB is on there
            return .working("Waiting for FERB to be added in \(ProfileName(name: profile.name, email: profile.email).quoted)")
        }
        if acted == profile.id, !setup.pairing, let message = setup.message { return profile.state == .paired ? .done(message) : .failed(message) }
        if acted == profile.id, profile.state == .on, let message = setup.message { return .plain(message) }
        if profile.needsAttention || profile.staleKey { return .asks(BrowserLines.attention(profile)) }
        let parts = [profile.ferbIdentity ? "FERB’s own" : profile.email, BrowserLines.state(profile),
                     profile.version.isEmpty ? "" : "Extension \(profile.version)"].filter { !$0.isEmpty }
        return .plain(parts.joined(separator: " · "))
    }
}

// MARK: - Browsers › FERB's own Google account (APP-1)

/// FERB's own Google account: the owner makes it and signs it into a browser profile of its own; FERB finds that
/// profile and pairs it. Set up, it shows the account and its profile, and Stop using it asks first.
struct OwnAccountPage: View {
    @ObservedObject var setup: SetupModel
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var models: SettingsModels
    @State private var looking = false
    @State private var looked = false
    @State private var stopping = false

    var body: some View {
        Group {
            if let state = setup.identity, state.isSetUp { setUp(state) } else { finding }
        }
        .settingsAsk(stopping ? SettingsAsk(
            id: "stopOwnAccount", title: "Stop using FERB’s own account?",
            message: "FERB signs up and receives codes with your accounts instead, in the profile you choose. Its account and profile stay as they are; you can set them up again any time.",
            confirm: "Stop Using It", working: "Stopping", destructive: false,
            onCancel: { stopping = false },
            act: {
                await setup.removeIdentity()
                models.said["browsers.own"] = setup.identityLine.map { line in
                    setup.identity?.isSetUp == true ? .failed(line) : .done(line)
                }
                stopping = false
                selection.back()
            }) : nil)
    }

    @ViewBuilder private func setUp(_ state: IdentityState) -> some View {
        ListCard {
            ListRow("FERB’s account", note: setup.identityLine.map { line in state.paired ? .done(line) : .plain(line) }) {
                RowValue(state.address)
            }
            if state.paired {
                ListRow("Its profile") { RowValue("\(state.browser): \(state.profileShown.title) · paired") }
            } else {
                ListRow("Its profile", note: .asks("\(state.browser): \(state.profileShown.title) · not paired")) {
                    ActionButton("Pair It", phase: setup.identityBusy ? .working("Pairing") : .idle, rank: .primary, compact: true) {
                        Task { await setup.pairIdentity() }
                    }
                }
            }
        }
        ListCard {
            ListRow("Stop using it", "FERB uses your accounts instead, in your profile for tasks") {
                Button("Stop Using It…") { stopping = true }.buttonStyle(.ferb(.regular, compact: true))
            }
        }
    }

    @ViewBuilder private var finding: some View {
        let candidates = setup.identity?.candidates ?? []
        ListCard {
            ListRow("FERB’s Google address", "Make a new Google account for FERB first") {
                FerbKit.FerbField("Its address", text: $setup.identityAddress).frame(width: 240).onSubmit(find)
            }
            ListRow("Find the browser profile signed into it", note: findNote(candidates)) {
                ActionButton("Find Its Profile", phase: looking ? .working("Looking") : .idle, compact: true, action: find)
                    .disabled(looking || setup.identityAddress.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        if !candidates.isEmpty {
            ListCard("Signed into it") {
                ForEach(candidates) { candidate in
                    ListRow("\(candidate.browserName): \(candidate.name)", note: candidateNote(candidate)) {
                        if candidate.only {
                            ActionButton("Use This Profile", phase: setup.identityBusy ? .working("Setting up") : .idle,
                                         rank: .primary, compact: true) {
                                Task { await setup.useIdentity(candidate) }
                            }
                            .disabled(setup.identityBusy)
                        } else {
                            RowValue("Can’t be used")
                        }
                    }
                }
            }
            .transition(.arrive)
        }
    }

    private func find() {
        guard !looking else { return }
        looking = true
        Task {
            await setup.refreshIdentity()
            looking = false
            looked = true
        }
    }

    private func findNote(_ candidates: [IdentityCandidate]) -> RowNote {
        if looking { return .working("Looking for a browser profile signed into it") }
        if looked, !setup.identityAddress.isEmpty, candidates.isEmpty { return .asks("No browser profile is signed into that account yet.") }
        if !candidates.isEmpty {
            return .done(candidates.count == 1 ? "Found 1 profile signed into it" : "Found \(candidates.count) profiles signed into it")
        }
        return .plain("Sign it into a profile of its own, with nothing else signed in there")
    }

    private func candidateNote(_ candidate: IdentityCandidate) -> RowNote {
        if !candidate.only { return .plain("Also signed in to \(candidate.otherAccounts) other account(s)") }
        if setup.identityBusy, let line = setup.identityLine { return .working(workingWords(line)) }
        if let line = setup.identityLine, line.hasPrefix("Not paired") { return .failed(line) }
        return .plain(candidate.email.isEmpty ? "Only FERB’s account is signed in here" : candidate.email)
    }
}
