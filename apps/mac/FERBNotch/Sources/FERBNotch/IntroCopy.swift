import Foundation
import NotchCore

/// Everything FERB says in the first-run tour (kb area app, "the journey"): warm, plain, short, as text in the
/// notch or in the bubble beside the orb, never read aloud. One place, so the words can be read and changed together.
/// The choice ids are what IntroController acts on; each choice carries its rank (at most one primary, the real next
/// step; quiet for Back, Cancel, Later and Not now) and whether it opens something outside FERB (↗), as the redesign
/// draws them (T-1369).
enum IntroCopy {
    enum Pick {
        static let codex = "codex", claude = "claude", otherWays = "otherWays", back = "back", cancel = "cancel"
        static let claudePage = "claudePage", claudeCode = "claudeCode", retry = "retry"
        static func key(_ provider: APIProvider) -> String { "key." + provider.rawValue }
        static let permissionsNext = "permissions.next"
        /// Only blocked rows are left (a switch the Mac's administrator manages): the beat goes on (setup.permissions).
        static let permissionsContinue = "permissions.continue"
        /// The recap's way on, and its "Finish <step>" (setup.recap).
        static let recapDone = "recap.done"
        static func finish(_ id: String) -> String { "recap.finish." + id }
        static func permission(_ id: String) -> String { "permission." + id }
        static let openLoginItems = "openLoginItems"
        static let accountGoogle = "account.google", accountApple = "account.apple", copyLink = "account.copyLink"
        static func account(_ provider: AccountProvider) -> String { provider == .apple ? accountApple : accountGoogle }
        static let pairAll = "pairAll", browsersLater = "browsersLater", next = "next"
        static let identityNow = "identityNow", identityLater = "identityLater"
        static func profile(_ index: Int) -> String { "profile.\(index)" }
        static func suggestion(_ index: Int) -> String { "suggestion.\(index)" }
        static let otherSuggestion = "otherSuggestion", notNow = "notNow", goOn = "goOn"
        static let stopTask = "stopTask", letFinish = "letFinish", stopWaiting = "stopWaiting", pairOne = "pairOne"
        /// Add to <browser> on one profile of Pair all's result (HAND-413): its row's id is "browser/folder".
        static func add(_ id: String) -> String { "add." + id }
        static func addedRow(_ pick: String) -> String? { pick.hasPrefix("add.") ? String(pick.dropFirst(4)) : nil }
    }

    // MARK: The beats' names (setup.track: a dot names its beat on hover)

    static func beatName(_ beat: IntroBeat) -> String {
        switch beat {
        case .meet: return "Meet"
        case .account: return "Your FERB account"
        case .signIn: return "Connecting an AI"
        case .permissions: return "Permissions"
        case .browsers: return "Browsers"
        case .identity: return "FERB’s own email"
        case .tryIt: return "Try"
        case .control: return "Control"
        case .home: return "Home"
        }
    }

    // MARK: 1. Meet

    static let hello = IntroLine(text: "Hi, I’m FERB.",
                                 detail: "I work on your Mac in the background while you keep working. Let me show you around.")
    static let gettingReady = IntroLine(text: "Getting my background part ready…")
    static let loginItems = IntroLine(text: "macOS wants your OK before I can run in the background.",
                                      detail: "In Login Items, switch FERB on under Allow in the Background.",
                                      choices: [.primary(Pick.openLoginItems, "Open Login Items", leaves: true)])
    /// After Open Login Items: the same words, waiting, with nothing left to press (setup.meet, In Login Items).
    static let loginItemsWaiting = IntroLine(text: loginItems.text, detail: loginItems.detail)
    static let loginItemsOrb = IntroLine(text: "Switch FERB on here", detail: "Login Items · Allow in the Background")
    /// The guide beside Login Items once FERB is switched on there, before it flies home.
    static let switchedOn = IntroLine(text: "Switched on", done: true)
    /// The service didn't start: the tour's own line, the real reason in the failure's colour under it, Try again as
    /// the way on (APP-685), and Login Items beside it when that is where the reason points.
    static func serviceFailed(_ why: String?) -> IntroLine {
        let reason = why.flatMap(lastLine).map(withoutExitStatus)
        let loginItems = reason?.contains("Login Items") == true
        return IntroLine(text: "I couldn’t start my background part.",
                         choices: [.primary(Pick.retry, "Try again")]
                            + (loginItems ? [IntroChoice(Pick.openLoginItems, "Open Login Items", leaves: true)] : []),
                         reason: reason)
    }

    // MARK: 1b. Your FERB account (APP-1138): required, no skip

    static let account = IntroLine(text: "To start, sign in to FERB.",
                                   detail: AccountWords.sameAccount + " " + AccountWords.kept,
                                   choices: providers())
    /// Continue with Google and Apple; the pressed one says what happens next until the browser has the page.
    static func providers(opening: AccountProvider? = nil) -> [IntroChoice] {
        AccountProvider.allCases.sorted { $0 == .google && $1 == .apple }.map { provider in
            IntroChoice(Pick.account(provider), provider == .apple ? AccountWords.apple : AccountWords.google,
                        provider: provider, rank: .primary,
                        phase: provider == opening ? .working("Opening your browser") : .idle)
        }
    }
    /// The pressed sign-in button answers at once, before the browser comes forward.
    static func accountOpening(_ provider: AccountProvider) -> IntroLine {
        var line = account
        line.choices = providers(opening: provider)
        return line
    }
    /// Signed out by the site while FERB.app ran or since it last did: why, instead of "To start" (REL-453).
    static func accountEnded(_ why: AccountEnded) -> IntroLine {
        IntroLine(text: why.words, detail: account.detail, choices: account.choices)
    }
    /// While the browser is open: Copy link for a browser that didn't open or got lost (it answers in place), and
    /// Cancel.
    static func accountWaiting(copied: Bool = false) -> IntroLine {
        IntroLine(text: AccountWords.waiting, detail: copied ? AccountWords.linkCopied : AccountWords.waitingDetail,
                  choices: [IntroChoice(Pick.copyLink, AccountWords.copyLink, phase: copied ? .done("Copied") : .idle),
                            .quiet(Pick.cancel, AccountWords.cancel)])
    }
    /// A sign-in that didn't finish: the short line, the real reason under it, Try again with the same provider and
    /// the other one beside it.
    static func accountFailed(_ why: String?, provider: AccountProvider) -> IntroLine {
        let other: AccountProvider = provider == .apple ? .google : .apple
        return IntroLine(text: "Sign-in didn’t finish.",
                         choices: [.primary(Pick.account(provider), AccountWords.tryAgain),
                                   .quiet(Pick.account(other), "Use \(other.title) instead")],
                         reason: why ?? AccountWords.serverDown)
    }
    static func accountSignedIn(_ email: String) -> IntroLine { IntroLine(text: AccountWords.signedIn(email), done: true) }
    static func accountPhonesRemoved(_ email: String, names: [String]) -> IntroLine {
        IntroLine(text: AccountWords.signedIn(email), detail: AccountWords.phonesRemoved(email, names: names), done: true)
    }

    // MARK: 2. Connecting an AI (the AI tab's words, APP-1161: FERB is never "the AI")

    static let signIn = IntroLine(text: "First, connect me to an AI.",
                                  detail: "Sign in with ChatGPT or Claude. Your passwords, codes and card numbers never go to the AI: I keep them on this Mac and fill them in myself.",
                                  choices: [IntroChoice(Pick.codex, "ChatGPT", leaves: true),
                                            IntroChoice(Pick.claude, "Claude", leaves: true),
                                            .quiet(Pick.otherWays, "Other ways to connect")])
    /// A connection that didn't work: the reason in the failure's colour, Try again (the same way) first, the other
    /// ways beside it.
    static func signInFailed(_ why: String?, retry: String? = nil) -> IntroLine {
        let again = retry ?? Pick.otherWays
        var choices: [IntroChoice] = [.primary(again, "Try again")]
        if again != Pick.codex { choices.append(IntroChoice(Pick.codex, "ChatGPT", leaves: true)) }
        if again != Pick.claude { choices.append(IntroChoice(Pick.claude, "Claude", leaves: true)) }
        if again != Pick.otherWays { choices.append(.quiet(Pick.otherWays, "Other ways to connect")) }
        return IntroLine(text: "That didn’t connect.", choices: choices, reason: why)
    }
    static func codexWaiting(_ status: String?) -> IntroLine {
        IntroLine(text: "Finish signing in to ChatGPT in your browser.",
                  detail: waitingDetail(status, otherwise: "FERB opened ChatGPT’s sign-in page."),
                  choices: [.quiet(Pick.cancel, "Cancel")])
    }
    static func claudeWaiting(_ status: String?) -> IntroLine {
        IntroLine(text: "Finish signing in to Claude in your browser.",
                  detail: waitingDetail(status, otherwise: "If the page shows a code, paste it here."),
                  choices: [IntroChoice(Pick.claudePage, "Open the page again", leaves: true),
                            IntroChoice(Pick.claudeCode, "Paste a code"), .quiet(Pick.cancel, "Cancel")])
    }
    static let claudeCode = IntroLine(text: "Paste the code the sign-in page shows.",
                                      choices: [.quiet(Pick.back, "Back")],
                                      entry: IntroEntry(placeholder: "Code from the page", secure: true))
    static let otherWays = IntroLine(text: "Or use an API key.", detail: "Your key is kept in your Keychain, on this Mac.",
                                     choices: APIProvider.allCases.map { IntroChoice(Pick.key($0), $0.label) }
                                        + [.quiet(Pick.back, "Back")])
    /// `problem`: what was typed isn't a key, said in the field before FERB tries it; the key itself is never kept here.
    static func pasteKey(_ provider: APIProvider, problem: String? = nil) -> IntroLine {
        IntroLine(text: "Paste your \(provider.label) API key.",
                  choices: [.quiet(Pick.back, "Back")],
                  entry: IntroEntry(placeholder: "\(provider.label) API key", secure: true, problem: problem))
    }
    static let notStorable = "That doesn’t look like an API key (it has spaces, quotes or other characters)."
    static func checking(_ status: String?) -> IntroLine { IntroLine(text: "Checking that it answers…", detail: status) }
    static let openingClaude = IntroLine(text: "Opening Claude’s sign-in…")
    static func connected(_ name: String) -> IntroLine {
        IntroLine(text: "Connected. I’ll use \(name).",
                  detail: "While we go on, I’ll take a quick look at the apps you use, so I can suggest something useful.",
                  done: true)
    }

    // MARK: 3. Permissions

    static let dragMe = IntroLine(text: "Drag me into this list", detail: "or switch FERB on if it’s there")
    /// Full Disk Access lists two "FERB" rows (FERB.app and its background part): both go on (APP-646)
    static let dragBoth = IntroLine(text: "Drag me into this list", detail: "then turn both FERB switches on")
    static let allAllowed = IntroLine(text: "That’s everything. Thank you.", done: true)
    /// The guide beside System Settings once macOS confirms the grant, before it hops home.
    static func grantOn(_ id: String) -> IntroLine { IntroLine(text: "\(PermissionCopy.label(id)) is on", done: true) }

    static let checkingPermissions = IntroLine(text: "Checking your permissions with macOS…")
    static let resuming = IntroLine(text: "Picking up where we left off…",
                                    detail: "Waiting for my background part to answer.")
    static let startingService = IntroLine(
        text: "Starting my background part again…",
        detail: "It stopped answering (macOS’s Quit & Reopen can end it). Your place is kept.")

    /// The checklist's two groups: what is set up together with no restart, and what is one at a time in System
    /// Settings (APP-613).
    static let quickGroup = "Together, no restart", oneByOneGroup = "One at a time, in System Settings"
    static let permissionsHint = "Hover over a permission to see why it’s needed. Permissions that don’t need a restart can be set up together."

    /// The permission beat's line: what FERB is doing for the grant in flight (`wait`), live (APP-665, APP-679), or the
    /// checklist at rest; `confirmed` names a grant macOS just confirmed; `bannerSince`: Notifications' banner is up.
    /// A row ticks only when the system reports it on (APP-510), whatever the wait says.
    @MainActor static func permissionOverview(rows: [PermissionRow], selected: String?, requesting: Bool,
                                              added: Bool, busy: Bool, wait: GrantWait? = nil,
                                              confirmed: String? = nil, bannerSince: Date? = nil) -> IntroLine {
        let pending = SetupModel.allowAllOrder(rows)
        let quick = SetupModel.quickPermissionOrder(rows)
        let choices: [IntroChoice]
        if busy || requesting {
            choices = []
        } else if let active = selected, rows.contains(where: { $0.id == active && $0.status != .granted }) {
            choices = [.primary(IntroCopy.Pick.permission(active), "Open \(PermissionCopy.label(active))", leaves: true)]
        } else if !quick.isEmpty {
            choices = [.primary(IntroCopy.Pick.permissionsNext, "Set up quick permissions")]
        } else if let next = pending.first {
            choices = [.primary(IntroCopy.Pick.permissionsNext, "Set up \(PermissionCopy.label(next))")]
        } else if rows.contains(where: { $0.status != .granted && !$0.blocked.isEmpty }) {
            choices = [.primary(IntroCopy.Pick.permissionsContinue, "Continue")]   // only blocked ones are left
        } else { choices = [] }
        let count = "\(rows.filter { $0.status == .granted }.count) of \(rows.count) allowed."
        let waited = wait.flatMap { wait in rows.first { $0.id == wait.id && $0.status != .granted } }
        var line: IntroLine
        if let wait, let waited {
            line = grantWaitLine(wait, row: waited, added: added)
            line.choices = choices
            line.since = wait.shownSince
        } else if let confirmed, rows.contains(where: { $0.id == confirmed && $0.status == .granted }) {
            line = IntroLine(text: "\(PermissionCopy.label(confirmed)) is on. macOS confirmed it.",
                             detail: "\(count) Pick any permission, or follow along below.", choices: choices, done: true)
        } else {
            line = IntroLine(text: "A few permissions, one step at a time.",
                             detail: "\(count) Pick any permission, or follow along below.", choices: choices)
            line.since = bannerSince                                     // macOS's banner is up: alive while it is
        }
        line.checklistHint = permissionsHint
        // the quick ones (answered in macOS's own question) first, then the ones taken one at a time in System Settings,
        // each in the checklist's order (setup.permissions)
        let ordered = rows.filter(SetupModel.isQuick).sorted(by: checklistOrder)
            + rows.filter { !SetupModel.isQuick($0) }.sorted(by: checklistOrder)
        line.checklist = ordered.map { row in
            let active = selected == row.id
            let why = PermissionCopy.reason(row.id)
            var detail = why
            var status = SetupModel.isQuick(row) ? "Set up" : "Not allowed yet"
            var mark = IntroRowMark.off
            if active {
                mark = .asks
                if requesting {
                    detail = "Choose Allow in macOS’s question. " + why
                    status = "Waiting for macOS"
                    mark = .working
                } else if row.restartToCheck {
                    detail = (added ? "Added to the list. " : "Drag FERB into the list if it’s missing. ")
                        + "Turn it on, then choose Quit & Reopen if macOS asks. Your progress is saved. " + why
                    status = added ? "Added · turn it on" : "Waiting for you"
                } else if row.id == "notifications" && row.status == .notDetermined {
                    detail = "Choose Allow in macOS’s notification banner. You can set up the other permissions meanwhile. " + why
                    status = "Answer the banner"
                } else {
                    detail = "Switch FERB on in System Settings. " + why
                    status = "Waiting for you"
                }
            }
            if let wait, wait.id == row.id {
                status = grantWaitStatus(wait, row: row, added: added)
                mark = grantWaitMark(wait, row: row)
            }
            if !row.blocked.isEmpty { detail = row.blocked; status = "Needs attention"; mark = .failed }
            return IntroChecklistItem(id: row.id, title: PermissionCopy.label(row.id), detail: detail,
                                      complete: row.status == .granted,
                                      actionID: !requesting && row.status != .granted && row.blocked.isEmpty
                                        ? IntroCopy.Pick.permission(row.id) : nil,
                                      active: active, status: row.status == .granted ? "Allowed" : status, mark: mark,
                                      group: SetupModel.isQuick(row) ? quickGroup : oneByOneGroup)
        }
        return line
    }

    /// The checklist's order: microphone, location, paste, notifications; then input monitoring, accessibility, full
    /// disk access, screen recording; anything else after, as the daemon listed it.
    static let checklistSequence = ["microphone", "location", "clipboard", "notifications", "input_monitoring",
                                    "accessibility", "full_disk_access", "screen_recording"]
    private static func checklistOrder(_ a: PermissionRow, _ b: PermissionRow) -> Bool {
        (checklistSequence.firstIndex(of: a.id) ?? Int.max) < (checklistSequence.firstIndex(of: b.id) ?? Int.max)
    }

    /// A permission's wait as it happens (APP-679): the headline says what FERB is doing now; while the owner's switch
    /// is awaited it stays put and its row says each check, so nothing jumps every poll. No count of checks: a number
    /// that climbs while he waits is a clock by another name (APP-1156).
    @MainActor static func grantWaitLine(_ wait: GrantWait, row: PermissionRow, added: Bool) -> IntroLine {
        let label = PermissionCopy.label(row.id)
        switch wait.step {
        case .asking:
            return IntroLine(text: "Asking macOS for \(label)…",
                             detail: "Answer macOS’s question: Allow, or Open System Settings.")
        case .opening:
            return IntroLine(text: "Opening System Settings at \(label)…")
        case .waitingForSwitch, .checking:
            if row.id == "notifications" && row.status == .notDetermined {
                return IntroLine(text: "Waiting for your answer in macOS’s banner…",
                                 detail: "Choose Allow at the top right of your screen.")
            }
            let who = IntroController.bothFERBLists.contains(row.id) ? "both FERB switches" : "FERB"
            let then = row.restartToCheck ? "If macOS asks, choose Quit & Reopen: I’ll pick up right here."
                : "It ticks once macOS confirms it."
            return IntroLine(text: (added ? "Added. " : "") + "Waiting for you to turn \(who) on in \(label)…", detail: then)
        case .restarting(let seenOn):
            return seenOn
                ? IntroLine(text: "\(label) is on. Restarting FERB’s background part so it can use it…",
                            detail: "A few seconds; then I check with macOS again.")
                : IntroLine(text: "Restarting FERB’s background part to check \(label)…",
                            detail: "macOS shows this switch to it only after a restart.")
        case .startingService:
            return startingService
        }
    }

    /// The waited-on row's status: the same step as the line, in a word or two.
    static func grantWaitStatus(_ wait: GrantWait, row: PermissionRow, added: Bool) -> String {
        switch wait.step {
        case .asking: return "Waiting for macOS"
        case .opening: return "Opening Settings…"
        case .waitingForSwitch:
            return row.id == "notifications" && row.status == .notDetermined ? "Answer the banner"
                : added ? "Added · turn it on" : "Waiting for you"
        case .checking: return "Checking with macOS…"
        case .restarting: return "Restarting FERB…"
        case .startingService: return "Starting FERB…"
        }
    }

    /// The waited-on row's mark: amber while it waits for the owner, a spinner while FERB itself is at work.
    static func grantWaitMark(_ wait: GrantWait, row: PermissionRow) -> IntroRowMark {
        wait.step == .waitingForSwitch ? .asks : .working
    }

    // MARK: 4. Browsers

    static let browsers = IntroLine(text: "Now your browsers.",
                                    detail: "I’ll pair with each one so I can help on the web. A browser may ask you to turn FERB on.",
                                    choices: [.primary(Pick.pairAll, "Pair all"), .quiet(Pick.browsersLater, "Later")])
    static let lookingAtBrowsers = IntroLine(text: "Looking at your browsers…")
    static let pairingOrb = IntroLine(text: "Turn FERB on here")
    static let paired = IntroLine(text: "Paired.", done: true)
    /// "Paired." with every profile's row ticked under it (setup.browsers, Paired).
    static func paired(_ progress: PairProgress) -> IntroLine {
        var line = paired
        line.checklist = pairChecklist(progress)
        return line
    }
    /// `line` with each installed Chrome-family browser FERB doesn't support yet named under it (HAND-415).
    static func noting(_ unsupported: [UnsupportedBrowser], on line: IntroLine) -> IntroLine {
        guard !unsupported.isEmpty else { return line }
        var noted = line
        noted.detail = ([line.detail].compactMap { $0 } + unsupported.map { $0.message + "." }).joined(separator: "\n")
        return noted
    }

    /// Pair all while it runs (HAND-412): which profiles are pairing, each result as it lands, the skipped ones.
    static func pairing(_ progress: PairProgress) -> IntroLine {
        let open = progress.pairing
        let text = open.count == 1 ? "Pairing \(progress.landed + 1) of \(progress.tried): \(open[0].name)…"
            : open.count > 1 ? "Pairing \(progress.tried) profiles…" : "Pairing your browsers…"
        var line = IntroLine(text: text, detail: progress.tried == 0 ? nil
                             : "\(progress.landed) of \(progress.tried) done. If a browser asks, turn FERB on there.")
        line.checklist = pairChecklist(progress)
        line.checklistHint = "A browser may open a page for a moment while it pairs."
        return line
    }

    /// Pair all's result when not every profile paired (HAND-411): one row per profile with its own step; the ones
    /// FERB's store page fixes offer Add to <browser> (HAND-413), and the first of them is the line's next step.
    static func notPaired(_ progress: PairProgress, message: String) -> IntroLine {
        let paired = progress.rows.filter { $0.state == .paired }.count
        let addable = progress.rows.first { $0.canAdd && $0.state != .paired }
        let choices: [IntroChoice] = addable.map { row in
            [.primary(Pick.add(row.id), "Add to \(row.label)", leaves: true), IntroChoice(Pick.pairAll, "Try again"),
             .quiet(Pick.next, "Continue")]
        } ?? [.primary(Pick.pairAll, "Try again"), .quiet(Pick.next, "Continue")]
        var line = IntroLine(text: progress.rows.isEmpty ? "Not all of them paired."
                             : "\(paired) of \(progress.rows.count) profiles paired.",
                             detail: progress.rows.isEmpty ? message : notPairedDetail(progress),
                             choices: choices)
        line.checklist = pairChecklist(progress)
        line.checklistHint = "Point at a profile to see what it needs."
        return line
    }

    /// "A step from you" only when there is one (HAND-564): a pairing that didn't take is FERB's to try again.
    static func notPairedDetail(_ progress: PairProgress) -> String {
        let owner = progress.needOwner
        let retry = progress.rows.filter { $0.state == .failed && !$0.needsOwner }
        var parts: [String] = []
        if !owner.isEmpty {
            parts.append(owner.contains(where: \.canAdd)
                ? "\(owner.count == 1 ? "One needs" : "\(owner.count) need") a step from you. Add opens FERB’s store page in that profile."
                : "\(owner.count == 1 ? "One needs" : "\(owner.count) need") a step from you.")
        }
        if !retry.isEmpty {
            parts.append(retry.count == 1 ? "One didn’t take: Try again pairs it." : "\(retry.count) didn’t take: Try again pairs them.")
        }
        return parts.joined(separator: " ")
    }

    /// One row per profile: its name, and under it in quieter type its browser and the account it is signed in to
    /// (HAND-424), shortened in the middle and whole on hover (setup.browsers).
    private static func pairChecklist(_ progress: PairProgress) -> [IntroChecklistItem] {
        progress.rows.map { row in
            let status: String
            let mark: IntroRowMark
            switch row.state {
            case .pairing: (status, mark) = ("Pairing…", .working)
            case .paired: (status, mark) = ("Paired", .done)
            case .failed:
                status = row.canAdd ? "Add" : row.needsOwner ? skippedStatus(row.reason) : "Try again"
                // a step of the owner's is amber; one that didn't take is FERB's to try again (HAND-564), not a failure
                mark = row.needsOwner ? .asks : .off
            case .skipped: (status, mark) = (row.canAdd ? "Add" : skippedStatus(row.reason), .asks)
            }
            return IntroChecklistItem(id: row.id, title: row.name, secondary: ProfileName.join(row.label, row.email),
                                      detail: row.why.isEmpty ? status : row.why, complete: row.state == .paired,
                                      actionID: row.canAdd && row.state != .paired ? Pick.add(row.id) : nil,
                                      active: row.state == .pairing, status: status, mark: mark)
        }
    }

    /// A skipped profile's state in a word or two (owner 2026-11-09, a friend's 13 profiles: "whats the need a step
    /// error??"); its step is the row's detail, shown on pointing at it.
    static func skippedStatus(_ reason: String) -> String {
        switch reason {
        case "off": return "Turned off"
        case "too_old": return "Needs update"
        default: return "Needs a step"
        }
    }

    static func noProfiles(_ why: String) -> IntroLine {
        IntroLine(text: "No browser profiles found.", detail: why,
                  choices: [.primary(Pick.pairAll, "Try again"), .quiet(Pick.next, "Continue")])
    }
    static func openingStore(_ row: PairProgress.Row) -> IntroLine {
        IntroLine(text: "Opening FERB’s store page in \(row.name)…")
    }
    /// Waiting for the extension to appear in that profile after Add to (HAND-413).
    static func waitingForAdd(_ row: PairProgress.Row, added: Bool) -> IntroLine {
        IntroLine(text: added ? "FERB is in \(row.name). Turn it on there."
                              : "Waiting for FERB to be added in \(row.name)…",
                  detail: added ? "\(row.label) may show “Action required”, or a switch on its extensions page."
                                : "Click Add to \(row.label) on the page that opened.",
                  choices: [.quiet(Pick.stopWaiting, "Stop waiting")])
    }
    static func readyToPair(_ row: PairProgress.Row) -> IntroLine {
        IntroLine(text: "FERB is on in \(row.name).", detail: "Pair it now?",
                  choices: [.primary(Pick.pairOne, "Pair"), .quiet(Pick.notNow, "Not now")])
    }
    static func pairingOne(_ row: PairProgress.Row) -> IntroLine { IntroLine(text: "Pairing \(row.name)…") }

    // MARK: 5. FERB's own email

    static let identity = IntroLine(text: "Want me to have my own email for sign-ups and searches?",
                                    detail: "Set it up now, or later in Settings. I’ll ask again the first time a task needs it.",
                                    choices: [.primary(Pick.identityNow, "Set it up now"),
                                              .quiet(Pick.identityLater, "Later")])
    static let identityAddress = IntroLine(text: "Which Google account is mine?",
                                           detail: "Sign in to it in a browser profile of its own first.",
                                           choices: [.quiet(Pick.identityLater, "Later")],
                                           entry: IntroEntry(placeholder: "Its email address", secure: false))
    static let identityNotFound = IntroLine(text: "I didn’t find a browser profile with only that account.",
                                            detail: "Sign in to it in a profile of its own, then try again.",
                                            choices: [.primary(Pick.retry, "Try again"),
                                                      .quiet(Pick.identityLater, "Later")])
    /// The candidate profiles are equal choices, one per row, none of them first.
    static func identityProfiles(_ candidates: [IdentityCandidate]) -> IntroLine {
        IntroLine(text: "Which profile is mine?",
                  choices: candidates.enumerated().map { IntroChoice(Pick.profile($0.offset), ProfileName.join(
                                                                         "\($0.element.name) in \($0.element.browserName)",
                                                                         $0.element.email)) }
                      + [.quiet(Pick.identityLater, "Later")],
                  stacked: true)
    }
    static let identityLooking = IntroLine(text: "Looking for that account in your browsers…")
    static let identityPairing = IntroLine(text: "Setting up my account…",
                                           detail: "Turn FERB’s extension on in that profile if the browser asks.")
    /// The step's result as Settings words it; ticked when it says FERB's own account is set up.
    static func identityResult(_ line: String?) -> IntroLine {
        IntroLine(text: line ?? "Done.", done: line == nil || line?.hasSuffix("is set up and paired.") == true)
    }

    // MARK: 6. Try

    /// What the scan saw, in one or two of its own sentences.
    static func saw(_ summary: String) -> IntroLine {
        IntroLine(text: "Here’s what I saw on your Mac.", detail: firstSentences(summary, 2))
    }
    static let thinking = IntroLine(text: "Let me think of something useful for you…")
    static let noSuggestions = IntroLine(text: "I couldn’t come up with suggestions right now.",
                                         choices: [.primary(Pick.retry, "Try again"), .quiet(Pick.notNow, "Skip this")])
    /// The two suggestions are equal: one per row, neither of them first.
    static func suggest(_ requests: [String]) -> IntroLine {
        IntroLine(text: "Here are two things I could do for you.",
                  detail: "Pick one and I’ll do it now, while you watch. It’s a real task: I’ll ask you before anything that needs your OK.",
                  choices: requests.enumerated().map { IntroChoice(Pick.suggestion($0.offset), $0.element) }
                      + [.quiet(Pick.notNow, "Not now")],
                  stacked: true)
    }
    static let starting = IntroLine(text: "Starting it…")

    /// Where a task the tour started stands, from its turn in the chat (APP-666).
    enum TaskState: Equatable {
        case starting, planned(String), step(Int, Int, String), asking, working
    }
    static func running(_ state: TaskState) -> IntroLine {
        let detail: String
        switch state {
        case .starting: detail = "Planning it…"
        case .planned(let plan): detail = plan
        case .step(let index, let total, let label): detail = "Step \(index) of \(total): \(label)"
        case .asking: detail = "I’m asking you something in the chat."
        case .working: detail = "Watch it in the chat."
        }
        return IntroLine(text: state == .asking ? "Waiting for your answer…" : "On it…", detail: detail,
                         choices: [IntroChoice(Pick.goOn, "Continue the tour")])
    }

    /// How the tour's task ended (APP-666).
    enum Outcome: Equatable { case done, failed, stopped, stillRunning, notStarted }
    /// Continue is the way on; the other suggestion beside it while one is left, once this one has ended (a task that
    /// keeps running or couldn't start offers Continue alone, setup.try).
    static func ran(_ outcome: Outcome, otherLeft: Bool) -> IntroLine {
        let text: String, detail: String
        switch outcome {
        case .done: (text, detail) = ("Done.", "The result is in the chat.")
        case .failed: (text, detail) = ("That didn’t work out.", "What happened is in the chat.")
        case .stopped: (text, detail) = ("Stopped.", "What it did before stopping is in the chat.")
        case .stillRunning: (text, detail) = ("It keeps running.", "Its result will arrive in the chat.")
        case .notStarted: (text, detail) = ("I couldn’t start it.", "Check that I’m connected, then ask me in the chat.")
        }
        let ended = outcome == .done || outcome == .failed || outcome == .stopped
        return IntroLine(text: text, detail: detail,
                         choices: [.primary(Pick.next, "Continue")]
                            + (otherLeft && ended ? [IntroChoice(Pick.otherSuggestion, "Try the other one")] : []),
                         done: outcome == .done)
    }

    // MARK: 7. Control

    /// How the owner opens FERB from the keyboard now: double-tap right Option (unless switched off) or their own
    /// shortcut (D24); neither leaves a click on the notch.
    struct OpenKeys: Equatable {
        var doubleTap = true
        var combo: String?
        static func now(_ defaults: UserDefaults) -> OpenKeys {
            OpenKeys(doubleTap: AppSettings.doubleTap.read(defaults) == "on", combo: KeyCombo.saved(in: defaults)?.display)
        }
        var hasKeys: Bool { doubleTap || combo != nil }
    }

    /// Each control's line, with its keys drawn under it (`lit` once FERB saw them used; `listening` while FERB hears
    /// the held talk keys).
    static func control(_ control: IntroControl, open: OpenKeys = OpenKeys(), lit: Bool = false,
                        listening: Bool = false) -> IntroLine {
        switch control {
        case .toggle:
            if open.doubleTap {
                return IntroLine(text: "Double-tap the right ⌥ Option key to open me. Do it again to close me.",
                                 done: lit, keys: IntroKeys(["⌥ right"], note: "twice", lit: lit))
            }
            if let combo = open.combo {
                return IntroLine(text: "Press \(combo) to open me. Press it again to close me.",
                                 done: lit, keys: IntroKeys(combo.map(String.init), lit: lit))
            }
            return IntroLine(text: "Click the notch to open me. Press Escape or click elsewhere to close me.",
                             detail: "You can set a keyboard shortcut in Settings → Notch.")
        case .talk:
            return IntroLine(text: "Hold right ⌘ Command and ⌥ Option together and talk to me. Let go when you’re done.",
                             detail: "Nothing you say now starts a task.", done: lit && !listening,
                             keys: IntroKeys(["⌘ right", "⌥ right"], note: "hold", lit: lit, listening: listening))
        case .stop:
            // Shown when nothing the owner started runs: the tour starts no task of its own (APP-696).
            return IntroLine(text: "To stop me while I work: Tasks, then Stop task.",
                             detail: "Tasks is at the top of the chat, next to History.")
        case .pause:
            return IntroLine(text: "Last one: click my icon in the menu bar and choose Pause FERB.",
                             detail: "Paused, I don’t see or touch anything. I’ll switch myself back on right away.")
        }
    }
    static let alreadyPaused = IntroLine(text: "I’m paused right now, as you left me.",
                                         detail: "That’s Pause FERB in my menu-bar icon: I don’t see or touch anything until you choose Resume. I’ll stay paused.")
    static let controlsDone = IntroLine(text: "You’ve got it.", done: true)
    /// Stop (APP-696): offered only on the owner's own Try task while it still runs.
    static func stopOffer(_ request: String) -> IntroLine {
        IntroLine(text: "Your task is still running.",
                  detail: "“\(request)”. Stop it now, or let it finish. Stopping works the same on anything I’m doing.",
                  choices: [IntroChoice(Pick.stopTask, "Stop it now", rank: .destructive),
                            IntroChoice(Pick.letFinish, "Let it finish")])
    }
    static let stopping = IntroLine(text: "Stopping it…", choices: [.quiet(Pick.goOn, "Go on")])
    static let stopped = IntroLine(text: "Stopped.", detail: "That’s all it takes. The chat shows it stopped.", done: true)
    static let lettingItFinish = IntroLine(text: "It keeps running.", detail: "Its result will arrive in the chat.")
    static let finishedFirst = IntroLine(text: "It finished.", detail: "The result is in the chat.", done: true)

    // MARK: 8. Home

    static func home(_ open: OpenKeys = OpenKeys()) -> IntroLine {
        let how = open.doubleTap ? "Double-tap right ⌥" : open.combo.map { "Press \($0)" } ?? "Click the notch"
        return IntroLine(text: "That’s it. I’ll be up here in the notch.",
                         detail: "\(how) whenever you need me. You can replay this tour in Settings.")
    }

    // MARK: 8b. The recap before the last line (setup.recap, T-1310)

    /// What the tour set up, as the recap's rows read it: nil for a step this tour didn't cover.
    struct Recap: Equatable {
        var email: String?
        /// The AI service FERB uses, by name ("Claude").
        var ai: String?
        /// Allowed of the permissions setup asks for, and the ones still off by name.
        var permissions: (allowed: Int, of: Int, off: [String])?
        /// Paired of the owner's browser profiles, the first one left ("Brave’s Default profile"), and whether it
        /// still needs FERB's extension added.
        var browsers: (paired: Int, of: Int, left: String?, needsAdding: Bool)?
        /// FERB's own email is set up (false: Later).
        var ownEmail: Bool?
        /// The first task the tour ran and where it stands.
        var firstTask: (request: String, outcome: Outcome)?

        static func == (a: Recap, b: Recap) -> Bool {
            a.email == b.email && a.ai == b.ai && a.ownEmail == b.ownEmail
                && a.permissions?.allowed == b.permissions?.allowed && a.permissions?.of == b.permissions?.of
                && a.permissions?.off == b.permissions?.off && a.browsers?.paired == b.browsers?.paired
                && a.browsers?.of == b.browsers?.of && a.browsers?.left == b.browsers?.left
                && a.browsers?.needsAdding == b.browsers?.needsAdding
                && a.firstTask?.request == b.firstTask?.request && a.firstTask?.outcome == b.firstTask?.outcome
        }

        var permissionsLeft: Bool { permissions.map { $0.allowed < $0.of } ?? false }
        var browsersLeft: Bool { browsers.map { $0.paired < $0.of } ?? false }
    }

    /// One checklist in the tour's own look: what was set up ticks, what is left is amber and says where to finish it;
    /// Done goes on to "That’s it.", Finish opens the Settings tab where the first thing left is finished.
    static func recap(_ r: Recap) -> IntroLine {
        var rows: [IntroChecklistItem] = []
        func row(_ id: String, _ title: String, _ secondary: String = "", status: String, mark: IntroRowMark,
                 why: String) {
            rows.append(IntroChecklistItem(id: id, title: title, secondary: secondary, detail: why,
                                           complete: mark == .done, status: status, mark: mark))
        }
        if let email = r.email {
            row("account", "Signed in", email, status: "Done", mark: .done, why: "Your FERB account, the same on your phone.")
        }
        if let ai = r.ai {
            row("ai", "Uses \(ai)", status: "Done", mark: .done, why: "Change it any time in Settings → AI.")
        }
        if let p = r.permissions, p.of > 0 {
            let all = p.allowed >= p.of
            let off = p.off.count == 1 ? "\(p.off[0]) is still off" : "\(listed(p.off)) are still off"
            row("permissions", "Permissions", status: "\(p.allowed) of \(p.of)", mark: all ? .done : .asks,
                why: all ? "Everything FERB needs is allowed."
                    : "\(off). FERB asks for \(p.off.count == 1 ? "it" : "them") again the first time a task needs \(p.off.count == 1 ? "it" : "them").")
        }
        if let b = r.browsers, b.of > 0 {
            let all = b.paired >= b.of
            row("browsers", "Browsers", status: "\(b.paired) of \(b.of) paired", mark: all ? .done : .asks,
                why: all ? "FERB can work in every profile."
                    : "\(b.left.map { b.needsAdding ? "\($0) needs FERB added." : "\($0) isn’t paired yet." } ?? "Not every profile is paired yet.") Settings → Browsers.")
        }
        if let own = r.ownEmail {
            row("email", "FERB’s own email", status: own ? "Done" : "Later", mark: own ? .done : .off,
                why: own ? "FERB signs up and receives codes with its own address."
                    : "Set it up in Settings → Browsers whenever you like.")
        }
        if let task = r.firstTask {
            let (status, mark, after): (String, IntroRowMark, String) = {
                switch task.outcome {
                case .done: return ("Done", .done, "The result is in the chat.")
                case .failed: return ("Didn’t work out", .off, "What happened is in the chat.")
                case .stopped: return ("Stopped", .off, "What it did before stopping is in the chat.")
                case .stillRunning: return ("Running", .working, "Its result will arrive in the chat.")
                case .notStarted: return ("Didn’t start", .off, "Ask me in the chat.")
                }
            }()
            row("task", "Your first task", status: status, mark: mark, why: "“\(task.request)”. \(after)")
        }
        let left = r.permissionsLeft || r.browsersLeft
        var choices: [IntroChoice] = [.primary(Pick.recapDone, "Done")]
        if r.browsersLeft { choices.append(IntroChoice(Pick.finish("browsers"), "Finish Browsers")) }
        else if r.permissionsLeft { choices.append(IntroChoice(Pick.finish("permissions"), "Finish Permissions")) }
        var line = IntroLine(text: left ? "Here’s what we set up, and what’s left." : "Here’s what we set up.",
                             choices: choices)
        line.checklist = rows
        line.checklistHint = "Point at a line to see more."
        return line
    }

    /// "a, b and c".
    private static func listed(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }

    // MARK: Helpers

    private static func lastLine(_ text: String) -> String? {
        text.split(separator: "\n").last.map(String.init)
    }

    /// The service's reason without the setup command's raw exit status: "stopped before it finished".
    static func withoutExitStatus(_ reason: String) -> String {
        reason.replacingOccurrences(of: #"stopped \(exit status -?\d+\)"#, with: "stopped before it finished",
                                    options: .regularExpression)
    }

    /// While a sign-in waits in the browser, the step's own words unless FERB has something else to say (a sign-in
    /// FERB couldn't start, the Mac still busy with another step).
    private static func waitingDetail(_ status: String?, otherwise line: String) -> String {
        guard let status, !status.isEmpty, !status.hasPrefix("Finish signing in") else { return line }
        return status
    }

    static func firstSentences(_ text: String, _ count: Int) -> String {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, stop in
            if let sentence { sentences.append(sentence.trimmingCharacters(in: .whitespaces)) }
            if sentences.count == count { stop = true }
        }
        return sentences.isEmpty ? text : sentences.joined(separator: " ")
    }
}
