import Foundation
import NotchCore

private typealias Pick = IntroCopy.Pick

/// The tour's setup beats (kb area app steps 2–5), through SetupModel's own actions: the same sign-in,
/// grants, pairing and identity paths as the setup window.
extension IntroController {
    // MARK: 1b. Your FERB account

    /// Signing in to FERB is required (APP-1127): Google or Apple in the person's own browser, back over the loopback
    /// (APP-1138); the step has no skip and waits until the owner is signed in, saying plainly what went wrong each time
    /// (cancelled, timed out, offline, the server down). While the browser is open the step says so, with Copy link
    /// and Cancel. Signed out by the site, it first says why (REL-453). Already signed in (a replay, a resume): one
    /// line and on.
    func accountStep() async {
        guard let account else { return }
        if account.state == .unknown { await account.load() }
        guard live else { return }
        var line = account.ended.map(IntroCopy.accountEnded) ?? IntroCopy.account
        while live && !account.signedIn {
            guard case .choice(let id)? = await ask(line) else { return }
            let provider: AccountProvider = id == Pick.accountApple ? .apple : .google
            let done = await signingIn(account, provider)
            line = done ? IntroCopy.account : IntroCopy.accountFailed(account.line, provider: provider)
        }
        guard live, let info = account.account else { return }
        let removed = account.removedPhones
        say(removed.isEmpty ? IntroCopy.accountSignedIn(info.email)
                            : IntroCopy.accountPhonesRemoved(info.email, names: removed))
        await dwell(removed.isEmpty ? Timing.line : Timing.line * 4)
    }

    /// One sign-in with the waiting line and its Cancel; Cancel (or the tour ending) stops the wait for the browser.
    /// Until the browser has the sign-in page the pressed button itself says so ("Opening your browser").
    private func signingIn(_ account: AccountSession, _ provider: AccountProvider) async -> Bool {
        final class Outcome { var done: Bool? }
        let outcome = Outcome()
        let attempt = Task { @MainActor in
            let done = await account.signIn(provider)
            outcome.done = done
            return done
        }
        let since = Date()
        var copied = false
        while true {
            let picked = await wait(showing: {
                account.pendingLink == nil && outcome.done == nil ? IntroCopy.accountOpening(provider)
                    : IntroCopy.accountWaiting(copied: copied).waiting(since: since)
            }, until: { outcome.done != nil })
            // Copy link: the sign-in page's address for a browser that didn't open or got lost; the wait goes on.
            guard case .choice(Pick.copyLink)? = picked, outcome.done == nil else { break }
            if let link = account.pendingLink { copyText(link.absoluteString) }
            copied = true
        }
        if outcome.done == nil { account.cancelSignIn() }
        return await attempt.value
    }

    // MARK: 2. Sign in

    /// Codex or Claude first, an API key under "Other ways to connect". Once connected, the Mac scan starts in the
    /// background (`setup.persona {}`), so it is ready by Try.
    func signIn() async {
        await setup.refreshAI()
        var line = IntroCopy.signIn
        while live && !Self.connected(setup.ai) {
            guard let picked = await ask(line) else { return }
            let tried = await connect(picked)
            // Try again goes the same way again (ChatGPT, Claude or a key); the other ways stay beside it
            let way: String? = { if case .choice(let id) = picked { return id }; return nil }()
            line = tried ? IntroCopy.signInFailed(setup.aiMessage, retry: way) : IntroCopy.signIn
        }
        guard live else { return }
        await working(IntroCopy.checking(nil)) { await setup.refreshPersona() }
        guard live else { return }
        say(IntroCopy.connected(AISnapshot.label(setup.ai?.current ?? "")))
        await dwell(Timing.line * 2)
    }

    /// One way of connecting, as picked; false when the owner went back without trying.
    private func connect(_ picked: IntroAnswer) async -> Bool {
        guard case .choice(let id) = picked else { return false }
        switch id {
        case Pick.codex:
            setup.signInWithChatGPT()
            let since = Date()
            let answer = await waitForSignIn({ [setup] in IntroCopy.codexWaiting(setup.aiMessage).waiting(since: since) },
                                             active: { [setup] in setup.signingIn })
            if case .choice(Pick.cancel)? = answer { setup.cancelSignIn() }
            return true
        case Pick.claude:
            let since = Date()
            await working(IntroCopy.openingClaude) { await setup.signInWithClaude() }
            while live {
                let answer = await waitForSignIn({ [setup] in
                    IntroCopy.claudeWaiting(setup.aiMessage).waiting(since: since)
                }, active: { [setup] in setup.claudeSigningIn })
                switch answer {
                case .choice(Pick.claudePage)?:
                    setup.openClaudeSignInPage()
                case .choice(Pick.claudeCode)?:
                    if case .entry(let code)? = await ask(IntroCopy.claudeCode) {
                        await working(IntroCopy.checking(nil)) { await setup.sendClaudeCode(code) }
                    }
                case .choice(Pick.cancel)?:
                    await setup.cancelClaudeSignIn()
                    return true
                default:
                    return true
                }
            }
            return true
        case Pick.otherWays:
            guard case .choice(let key)? = await ask(IntroCopy.otherWays),
                  let provider = APIProvider.allCases.first(where: { Pick.key($0) == key }) else { return false }
            // The key goes straight to the Keychain (SetupModel.saveAPIKey); no line ever holds it. What can't be a key
            // (spaces, quotes or other characters) is said in the field before FERB tries it.
            var keyLine = IntroCopy.pasteKey(provider)
            while live {
                guard case .entry(let secret)? = await ask(keyLine) else { return false }
                guard APIKeyEntry.isStorable(secret) else {
                    keyLine = IntroCopy.pasteKey(provider, problem: IntroCopy.notStorable)
                    continue
                }
                await working(IntroCopy.checking(nil)) { await setup.saveAPIKey(provider, key: secret) }
                return true
            }
            return false
        default:
            return false
        }
    }

    /// A sign-in in the browser: polled until connected, or until it has been over for a few polls (its result is in
    /// `aiMessage`), or the owner picks one of the line's choices.
    private func waitForSignIn(_ line: @escaping () -> IntroLine, active: @escaping () -> Bool) async -> IntroAnswer? {
        var idle = 0
        return await wait(showing: line) { [weak self] in
            guard let self else { return true }
            await self.setup.refreshAI()
            if Self.connected(self.setup.ai) { return true }
            idle = active() ? 0 : idle + 1
            return idle > 2
        }
    }

    // MARK: 4. Pair browsers

    /// Pair all (`setup.browsers_pairing`): every profile at once, on the owner's click, shown live in the notch: which
    /// profiles are pairing, each result as it lands (HAND-412). A profile FERB's store page can fix offers Add to
    /// <browser> in the result; the beat then waits for the extension there and offers to pair it (HAND-413).
    func browsers() async {
        var line = IntroCopy.browsers
        var progress = PairProgress()
        var orbOut = false          // the orb waits at a browser's own "turn on" prompt until the owner's next pick
        while live {
            let picked = await ask(line)
            if orbOut {
                orbOut = false
                await orb.flyHome()
            }
            if case .choice(let id)? = picked, let rowID = Pick.addedRow(id),
               let row = progress.rows.first(where: { $0.id == rowID }) {
                await addAndPair(row, into: &progress)
                guard live else { return }
                if progress.rows.allSatisfy({ $0.state == .paired }) {
                    say(IntroCopy.paired(progress))
                    await dwell(Timing.line)
                    return
                }
                line = IntroCopy.notPaired(progress, message: setup.message ?? "")
                continue
            }
            guard case .choice(Pick.pairAll)? = picked else { return }
            let since = Date()
            await working(IntroCopy.lookingAtBrowsers) { await setup.refreshBrowsers() }
            guard live else { return }
            say(IntroCopy.pairing(PairProgress()).waiting(since: since))
            await setup.pairAll { [weak self] live in
                guard let self, self.live else { return }
                self.say(IntroCopy.pairing(live).waiting(since: since))
            }
            progress = setup.pairProgress ?? PairProgress()
            guard live else { return }
            // APP-511, APP-920: the orb goes only where the browser itself has a step for the owner: FERB turned off
            // there (its own "turn on" prompt). Nothing to do there, no flight.
            let off = Array(Set(progress.rows.filter { $0.reason == "off" && $0.state != .paired }.map(\.label))).sorted()
            if !off.isEmpty, let point = apps.frontWindow(of: off) {
                orbOut = true
                Task { [orb] in await orb.launch(to: point, instruction: IntroCopy.pairingOrb) }
            }
            let unsupported = setup.browsers?.unsupported ?? []      // HAND-415: said, never passed over
            if let why = setup.message, !why.isEmpty {     // HAND-411: "Paired." only when every profile is
                line = IntroCopy.noting(unsupported, on: why == SetupModel.noBrowserProfiles ? IntroCopy.noProfiles(why)
                    : IntroCopy.notPaired(progress, message: why))
                continue
            }
            say(IntroCopy.noting(unsupported, on: IntroCopy.paired(progress)))
            await dwell(Timing.line)
            return
        }
    }

    /// Add to <browser> on one profile of Pair all's result (HAND-413): FERB's Web Store page opens in that profile
    /// (the owner adds it there), the notch shows the wait live until the extension is there and on, then offers to
    /// pair it; pairing happens only on the owner's Pair (rule 5). Stop waiting or Not now goes back to the result.
    private func addAndPair(_ row: PairProgress.Row, into progress: inout PairProgress) async {
        let profile = BrowserProfileRow(browser: row.browser, folder: row.folder, name: row.name, email: row.email,
                                        state: .notInstalled, ferbIdentity: false, connected: false)
        let opened = await working(IntroCopy.openingStore(row)) { await setup.addExtension(profile, watch: false) }
        guard live, opened else { return }
        let since = Date()
        var added = false
        let answer = await wait(showing: { IntroCopy.waitingForAdd(row, added: added).waiting(since: since) }) {
            [weak self] in
            guard let self else { return true }
            await self.setup.refreshBrowsers()
            let state = self.setup.browserProfile(row.id)?.1.state
            added = state == .installed
            return state == .on || state == .paired
        }
        guard live, answer == nil else { return }                  // Stop waiting, or the tour ended
        if setup.browserProfile(row.id)?.1.state == .paired {
            progress.set(row.id, state: .paired)
            return
        }
        guard case .choice(Pick.pairOne)? = await ask(IntroCopy.readyToPair(row)) else {
            progress.set(row.id, state: .skipped, why: "FERB is on there: pair it with Try again.")
            return
        }
        let on = BrowserProfileRow(browser: row.browser, folder: row.folder, name: row.name, email: row.email,
                                   state: .on, ferbIdentity: false, connected: false)
        await working(IntroCopy.pairingOne(row)) { await setup.pairProfile(on) }
        guard live else { return }
        if let why = setup.message, !why.isEmpty { progress.set(row.id, state: .failed, why: why) }
        else { progress.set(row.id, state: .paired) }
    }

    // MARK: 5. FERB's own email (optional)

    /// One line: set it up now (its address, then the browser profile holding only that account), or later at no
    /// cost; it stays in Settings and FERB asks again when a task first needs it.
    func identity() async {
        guard case .choice(Pick.identityNow)? = await ask(IntroCopy.identity) else { return }
        var line = IntroCopy.identityAddress
        while live {
            switch await ask(line) {
            case .entry(let address)?:
                setup.identityAddress = address
                await working(IntroCopy.identityLooking) { await setup.refreshIdentity() }
                guard live else { return }
                let found = setup.identity?.candidates.filter(\.only) ?? []
                guard !found.isEmpty else { line = IntroCopy.identityNotFound; continue }
                guard case .choice(let picked)? = await ask(IntroCopy.identityProfiles(found)),
                      let index = found.indices.first(where: { Pick.profile($0) == picked }) else { return }
                await working(IntroCopy.identityPairing) { await setup.useIdentity(found[index]) }
                guard live else { return }
                say(IntroCopy.identityResult(setup.identityLine))
                await dwell(Timing.line * 2)
                return
            case .choice(Pick.retry)?:
                line = IntroCopy.identityAddress
            default:
                return
            }
        }
    }
}
