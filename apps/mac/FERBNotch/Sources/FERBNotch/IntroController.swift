import AppKit
import AVFAudio
import NotchCore

private typealias Pick = IntroCopy.Pick

/// What the owner answered on the line showing: a choice, or what they typed.
enum IntroAnswer: Equatable {
    case choice(String)
    case entry(String)
}

/// FERB.app's first-run tour (kb area app): Meet → Your FERB account (APP-1138) → Sign in → Permissions → Pair browsers → FERB's email →
/// Try → Control → Home. FERB speaks in text lines in the notch, the orb points at places on screen, every grant counts
/// only when the system confirms it, and every wait shows what FERB is doing, alive, with its elapsed time (APP-665).
/// Try runs the task the owner picks for real, through the normal chat path (APP-666); the tour never starts a task the
/// owner didn't ask for, so Control offers to stop Try's task only while it still runs (APP-696). Skippable from the permissions beat (everything it drew or said is torn down at
/// once), resumable at the beat it was on (`IntroProgress`). SetupModel is the service layer; the beats are in
/// IntroSetupBeats.swift and IntroDemoBeats.swift, the words in IntroCopy.swift.
@MainActor
final class IntroController {
    enum Timing {
        /// How long a line stays before the tour goes on by itself (the owner reads it; nothing waits on them).
        static let hello = 3.5, scan = 4.0, home = 5.0, line = 1.6
        /// A wait on something outside the app (sign-in, Login Items), read again this often.
        static let poll = 1.5
    }

    nonisolated static let terminationReason = "FERB's first-run intro"

    let setup: SetupModel
    let orb: OrbControlling
    let sound: FerbSoundPlaying
    let notch: NotchModel
    let controls: IntroControlFeeding
    let sleeper: IntroSleeping
    /// Where an app is on screen, for the orb's trips in Try and Pair browsers.
    let apps: IntroAppLocating
    var progress: IntroProgress
    private let clipSeconds: Double
    /// The first-launch entrance drawn over the clip (StartupArrival); nil draws none (tests).
    private let arrival: IntroArrivalShowing?
    /// The tour ended (finished or skipped); `remainingRequired` says what a skip left.
    var onFinished: (() -> Void)?
    private(set) var beat: IntroBeat?
    /// After a skip: the required steps still missing ("sign_in", then permission ids).
    private(set) var remainingRequired: [String] = []
    private(set) var running = false

    private var run: Task<Void, Never>?
    private var clipEnded = true
    private var clipWaiter: (() -> Void)?
    /// Every wait of the tour's, ended with nothing when the tour ends: nothing is left waiting on a tour that's gone.
    private var waiters: [UUID: () -> Void] = [:]
    /// The owner's answer to the line showing.
    private var answer: ((IntroAnswer) -> Void)?
    /// Choices that act at once while the tour waits on the system (Show FERB in Finder, Restart FERB to check).
    var sideChoices: [String: () -> Void] = [:]
    /// The suggestions Try ran, so "Try the other one" offers one that hasn't run.
    var ran: Set<String> = []
    /// The tasks the owner started in Try, newest last: Control offers to stop one still running and starts none of
    /// its own (APP-696).
    var tryTasks: [UUID] = []
    /// The last task Try ran, for the recap: its request and its turn (nil: it couldn't start).
    var firstTask: (request: String, turn: UUID?)?
    /// The beats this tour plays, for the recap's rows (only the steps it covered).
    private(set) var plan: [IntroBeat] = []
    /// The owner's FERB account (APP-1138): the account step signs in through it and can't be skipped. Nil (tests that
    /// aren't about it): the step has nothing to do.
    var account: AccountSession?
    /// Puts text on the clipboard (the account step's Copy link); tests record it instead.
    var copyText: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    var seenControls: Set<IntroControl> = []
    var controlWaiter: (() -> Void)?

    var rpc: DaemonRPCTransport { setup.rpc }
    /// The tour is on and this beat wasn't skipped.
    var live: Bool { running && !Task.isCancelled }

    /// `clipSeconds`: the first-launch clip's length (nil: read from the bundled file).
    init(setup: SetupModel, orb: OrbControlling, sound: FerbSoundPlaying, notch: NotchModel, progress: IntroProgress,
         controls: IntroControlFeeding, apps: IntroAppLocating? = nil, sleeper: IntroSleeping? = nil,
         clipSeconds: Double? = nil, arrival: IntroArrivalShowing? = nil) {
        self.arrival = arrival
        self.setup = setup
        self.orb = orb
        self.sound = sound
        self.notch = notch
        self.progress = progress
        self.controls = controls
        self.sleeper = sleeper ?? IntroTaskSleeper()
        self.apps = apps ?? IntroAppResolver()
        self.clipSeconds = clipSeconds ?? Self.firstLaunchClipSeconds() ?? 0
    }

    /// The bundled first-launch clip's length, in seconds.
    static func firstLaunchClipSeconds() -> Double? {
        guard let url = FerbSoundFiles.files(for: .firstLaunch, subtle: false).first,
              let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return nil }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    // MARK: Start, finish, skip

    /// Runs `beats` (IntroPlan.beats). A quit left `IntroProgress.resumeBeat`: when that beat is in this plan, the
    /// tour resumes there with every planned beat after it, and sign-in and permissions from before it run again only if
    /// still needed (signed out, a grant gone since). `firstRun`: a new install (Task 9 sets it), whose tour opens with
    /// the first-launch clip; a replay or a resume plays none. The running tour keeps the controller alive until it
    /// ends (`end(stoppingSound:)` is every end's cleanup).
    /// `startup`: the startup (clip and entrance) plays even though the tour resumes mid-way; a newer build installed
    /// during a tour (APP-645). The resumed beat waits for it to end.
    func start(beats: [IntroBeat], firstRun: Bool = false, startup: Bool = false) {
        guard !running else { return }
        let resume = progress.resumeBeat.flatMap { beats.contains($0) ? $0 : nil }
        var plan = beats
        var ifNeeded: Set<IntroBeat> = []
        if let resume {
            let before = beats.filter { $0 < resume && ($0 == .account || $0 == .signIn || $0 == .permissions) }
            ifNeeded = Set(before)
            plan = before + beats.filter { $0 >= resume }
        }
        guard !plan.isEmpty else { return }
        self.plan = plan
        running = true
        ProcessInfo.processInfo.disableAutomaticTermination(Self.terminationReason)
        sound.keepWarm(true)
        orb.holdsHomecoming = true
        orb.onHomeArrival = { [weak notch] in notch?.pulseIntro() }
        notch.onIntroAction = { [weak self] action in self?.handle(action) }
        notch.introHoldsWork = true
        if (firstRun && resume == nil && plan.first == .meet) || startup {
            sound.play(.firstLaunch, at: nil)
            arrival?.show(seconds: clipSeconds)
            clipEnded = false
            Task { [weak self, sleeper, clipSeconds] in
                await sleeper.sleep(seconds: clipSeconds)
                self?.endClip()
            }
        }
        run = Task { [weak self] in await self?.perform(plan, ifNeeded: ifNeeded, resuming: resume != nil) }
    }

    /// Skip tour (APP-685) and the internal interruption for repair or teardown. Everything the tour drew, played or
    /// said is gone at once; then what's still required is read again from the system and the daemon
    /// (`remainingRequired`) and `onFinished` runs. A task the tour started keeps running as any task does. With
    /// nothing required left, setup is recorded as done, as at Home.
    func skip() {
        guard running else { return }
        progress.done = true
        progress.resumeBeat = nil
        progress.pendingGrant = nil
        end(stoppingSound: true)
        Task { [weak self] in
            guard let self else { return }
            await self.setup.refreshPermissions()
            await self.setup.refreshAI()
            self.remainingRequired = self.remaining()
            if self.remainingRequired.isEmpty { await self.setup.recordFinished() }
            self.onFinished?()
        }
    }

    /// The service step alone (APP-685): a launch's quiet update failed, or Restart found no service. It keeps the
    /// tour's place (`progress`) untouched; `onFinished` runs once the service is set up, with `repaired` true.
    func startRepair() {
        guard !running else { return }
        running = true
        repairing = true
        ProcessInfo.processInfo.disableAutomaticTermination(Self.terminationReason)
        sound.keepWarm(true)
        notch.onIntroAction = { [weak self] action in self?.handle(action) }
        notch.introHoldsWork = true
        run = Task { [weak self] in
            guard let self else { return }
            await self.repairService()
            guard self.live else { return }
            self.end(stoppingSound: false)
            self.onFinished?()
        }
    }

    /// This is `startRepair`'s service step, not a tour.
    private(set) var repairing = false
    /// The service set up by `startRepair`.
    private(set) var repaired = false

    /// Ends the tour where it is, keeping its place (`IntroProgress`): a repair takes over, and the tour resumes at
    /// that beat once the service runs. `onFinished` doesn't run.
    func interrupt() {
        guard running else { return }
        end(stoppingSound: true)
    }

    private func perform(_ plan: [IntroBeat], ifNeeded: Set<IntroBeat>, resuming: Bool) async {
        if plan.first != .meet && !clipEnded {           // a replayed startup ends before the resumed beat (APP-645)
            _ = await suspend { [weak self] (resume: @escaping (Bool?) -> Void) in self?.clipWaiter = { resume(true) } }
        }
        if resuming {
            await waitForService()
            notch.onStepBehindSettings?()        // a Quit & Reopen left Settings open under the notch (APP-642)
        }
        for next in plan {
            guard live else { return }
            if ifNeeded.contains(next), !(await stillNeeded(next)) { continue }
            guard live else { return }
            beat = next
            notch.introSkippable = next >= .permissions    // APP-685
            notch.introTrack = IntroTrack(plan: plan, at: next)
            if next != .home { progress.resumeBeat = next }
            switch next {
            case .meet: await meet()
            case .account: await accountStep()
            case .signIn: await signIn()
            case .permissions: await permissions()
            case .browsers: await browsers()
            case .identity: await identity()
            case .tryIt: await tryIt()
            case .control: await control()
            case .home: await home()
            }
        }
        guard live else { return }
        finish()
    }

    /// A resumed tour first waits for the background service (APP-515): every beat reads the daemon, and a silence
    /// would read as signed out or no grants (the resume then asked for sign-in again and moved its place back there).
    /// A service that stays silent is started (launchd brings back any stop FERB didn't make, DMN-619; this covers an
    /// older build's daemon, which a "Quit & Reopen" could end for good); a running one is left alone. The line says which, alive (APP-665, APP-679): back after a quit
    /// (macOS's Quit & Reopen, APP-689) and waiting for the service, then starting it.
    private func waitForService() async {
        var unanswered = 0
        let since = Date()
        var line = IntroCopy.resuming.waiting(since: since)
        setup.waitingForService = true                       // the menu bar says setting up meanwhile (APP-698)
        defer { setup.waitingForService = false }
        while live, !(await setup.serviceAnswers()) {
            say(line)
            unanswered += 1
            if unanswered == setup.serviceStartAfter {
                line = IntroCopy.startingService.waiting(since: Date())
                say(line)
                _ = await setup.service.start()
            }
            await dwell(Timing.poll)
        }
    }

    /// A beat from before the resume point, run again only when its step is missing now.
    private func stillNeeded(_ beat: IntroBeat) async -> Bool {
        switch beat {
        case .account:
            guard let account else { return false }
            return await account.load() == .signedOut
        case .signIn:
            await setup.refreshAI()
            return !Self.connected(setup.ai)
        case .permissions:
            await setup.refreshPermissions()
            return setup.permissions == nil || !SetupModel.allowAllOrder(setup.setupRows).isEmpty
        default:
            return true
        }
    }

    private func finish() {
        progress.done = true
        progress.resumeBeat = nil
        progress.pendingGrant = nil
        end(stoppingSound: false)
        onFinished?()
    }

    /// Every way the tour ends: the orb, the lines and the previews go; the app may terminate again. The engine stops
    /// being kept warm; a skip also stops what's playing at once, while the natural end lets a ringing sound (Home's, or
    /// an everyday one on the shared engine) finish. This is the only place that decides it: the orb's teardown stops
    /// only its own motion.
    private func end(stoppingSound: Bool) {
        running = false
        run?.cancel()
        run = nil
        answer = nil
        controlWaiter = nil
        clipWaiter = nil
        sideChoices = [:]
        let pending = waiters
        waiters = [:]
        for resume in pending.values { resume() }
        controls.onControl = nil
        orb.onHomeArrival = nil
        orb.tearDown()
        sound.keepWarm(false)
        arrival?.hide()
        if stoppingSound { sound.stopAll() }
        notch.onIntroAction = nil
        notch.introSkippable = false
        notch.introTrack = nil
        notch.introLine = nil
        notch.introHoldsWork = false
        if notch.promptError == NotchModel.introHeldWork { notch.promptError = nil }
        ProcessInfo.processInfo.enableAutomaticTermination(Self.terminationReason)
    }

    /// The required steps still missing, from the last snapshots: sign-in, then each required permission not yet on.
    func remaining() -> [String] {
        var left = account?.state == .signedOut ? ["account"] : []
        left += Self.connected(setup.ai) ? [] : ["sign_in"]
        if setup.permissions == nil {               // the daemon didn't answer: every required row, except those on
            left += SetupModel.allowAllSequence.filter { id in
                !setup.appRows.contains { $0.id == id && $0.status == .granted }
            }
        } else {
            left += SetupModel.allowAllOrder(setup.setupRows)
        }
        return left
    }

    /// Signed in: every role uses an AI service that can be used now.
    static func connected(_ ai: AISnapshot?) -> Bool {
        guard let ai else { return false }
        let used = Set(ai.roles.values)
        return !used.isEmpty && used.allSatisfy { ai.usable($0) }
    }

    // MARK: Lines and waits

    func say(_ line: IntroLine) { notch.introLine = line }

    /// Runs `work` while `line` shows as a live wait (APP-665): a spinner and, past a few seconds, the time it has run.
    func working<T>(_ line: IntroLine, _ work: () async -> T) async -> T {
        say(line.waiting(since: Date()))
        return await work()
    }

    func dwell(_ seconds: Double) async { await sleeper.sleep(seconds: seconds) }

    /// Shows `line` and waits for the owner's answer; nil when the tour ended.
    func ask(_ line: IntroLine) async -> IntroAnswer? {
        say(line)
        return await suspend { [weak self] resume in self?.answer = { resume($0) } }
    }

    /// Shows `line()` and checks `done` every poll (`every` seconds) until it holds (nil), or the owner answers (that
    /// answer).
    func wait(showing line: @escaping () -> IntroLine, every: Double = Timing.poll,
              until done: @escaping () async -> Bool) async -> IntroAnswer? {
        var picked: IntroAnswer?
        answer = { picked = $0 }
        defer { answer = nil }
        while live {
            say(line())
            if await done() { return nil }
            if let picked { return picked }
            await dwell(every)
            if let picked { return picked }
        }
        return nil
    }

    /// A wait the tour can end: `begin` gets the resume; the tour's end resumes it with nil.
    func suspend<T>(_ begin: (@escaping (T?) -> Void) -> Void) async -> T? {
        guard live else { return nil }
        let id = UUID()
        return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            var resumed = false
            let resume: (T?) -> Void = { [weak self] value in
                guard !resumed else { return }
                resumed = true
                self?.waiters[id] = nil
                continuation.resume(returning: value)
            }
            waiters[id] = { resume(nil) }
            begin(resume)
        }
    }

    private func handle(_ action: IntroAction) {
        switch action {
        case .skipTour:
            guard beat.map({ $0 >= .permissions }) == true else { return }
            skip()
        case .choose(let id):
            if let act = sideChoices[id] { act(); return }
            let answered = answer
            answer = nil
            answered?(.choice(id))
        case .enter(let text):
            let answered = answer
            answer = nil
            answered?(.entry(text))
        }
    }

    private func endClip() {
        arrival?.hide()
        clipEnded = true
        let waiting = clipWaiter
        clipWaiter = nil
        waiting?()
    }

    // MARK: 1. Meet

    /// Hello, with the sound logo after the first-launch clip has ended (never over it). The background service is
    /// installed silently meanwhile; if macOS wants the owner's OK in Login Items, the orb guides that one visit before
    /// sign-in (the daemon must run first).
    private func meet() async {
        let install = Task { [weak self] in await self?.installService() ?? false }
        if !clipEnded {
            _ = await suspend { [weak self] (resume: @escaping (Bool?) -> Void) in self?.clipWaiter = { resume(true) } }
        }
        guard live else { return }
        say(IntroCopy.hello)
        sound.play(.intro, at: nil)
        await dwell(Timing.hello)
        guard live else { return }
        say(IntroCopy.gettingReady.waiting(since: Date()))      // APP-665: the install may still be running
        _ = await settleService(ready: await install.value)
    }

    /// Until the background service is set up: a failure shows in the notch with its reason and Try again, a service
    /// switched off in Login Items gets the orb's one visit (APP-685: setup and its errors live in the tour only, never
    /// a window). False when the tour ended first.
    func settleService(ready: Bool) async -> Bool {
        var ready = ready
        while live && !ready {
            if setup.serviceNeedsApproval {
                ready = await approveInLoginItems()
            } else {
                // Open Login Items (offered when that is where the reason points) opens it and keeps the line: the
                // owner switches FERB on there, then chooses Try again.
                sideChoices[Pick.openLoginItems] = { [weak self] in
                    guard let self, self.live else { return }
                    self.setup.openLoginItems()
                }
                let answered = await ask(IntroCopy.serviceFailed(setup.serviceError))
                sideChoices[Pick.openLoginItems] = nil
                guard answered != nil else { return false }
                ready = await working(IntroCopy.gettingReady) { await installService() }
            }
        }
        return ready && live
    }

    /// A launch's quiet update failed, or Restart found no service (APP-685): the service step alone, in the notch.
    /// After a failure its line shows at once; otherwise the setup runs first with its live line.
    private func repairService() async {
        let failed = setup.serviceError != nil || setup.serviceNeedsApproval
        let ready = failed ? false : await working(IntroCopy.gettingReady) { await installService() }
        repaired = await settleService(ready: ready)
    }

    /// `ferb setup --service`, which writes and loads the LaunchAgent (SetupModel.runService): nothing to do on an
    /// install already set up.
    private func installService() async -> Bool {
        await suspend { [weak self] (resume: @escaping (Bool?) -> Void) in
            guard let self else { return resume(false) }
            self.setup.runService { resume($0) }
        } ?? false
    }

    /// The Login Items OK (FERB switched off under Allow in the Background, DMN-513): System Settings opens only when
    /// the owner taps "Open Login Items" (rule 10: the tour never moves them to another app by itself), with the orb
    /// beside it from then on; the beat waits until launchd lists FERB as switched on, then sets the service up again.
    private func approveInLoginItems() async -> Bool {
        var docked = false
        sideChoices = [Pick.openLoginItems: { [weak self] in
            guard let self, self.live else { return }
            self.setup.openLoginItems()
            // opened: the same words, alive while FERB waits on the owner's switch, nothing left to press
            self.say(IntroCopy.loginItemsWaiting.waiting(since: Date()))
            if !docked {
                docked = true
                self.orb.dockBesideSettings(dragging: nil, instruction: IntroCopy.loginItemsOrb)
            }
        }]
        defer { sideChoices = [:] }
        say(IntroCopy.loginItems)                                  // the ask, with its one button (setup.meet)
        while live, let background = setup.background, await background.switchedOff() { await dwell(Timing.poll) }
        guard live else { return false }
        if docked {
            // the guide says so with a tick before it hops and flies home
            orb.say(IntroCopy.switchedOn)
            orb.hop()
            await dwell(Timing.line / 2)
            guard live else { return false }
            await orb.flyHome()
        }
        guard live else { return false }
        return await working(IntroCopy.gettingReady) { await installService() }   // switched on: loads it now
    }

    // MARK: 8. Home

    /// FERB small in the notch again, with one line on how to bring it back. With nothing required left, setup is
    /// recorded as done (`setup.finish`), so the tour doesn't come back.
    private func home() async {
        orb.holdsHomecoming = false
        await orb.flyHome()
        guard live else { return }
        if notch.expanded { notch.collapse() }
        await setup.refreshPermissions()
        await setup.refreshAI()
        guard live else { return }
        // one look at what the tour set up and what is left, before the last line (setup.recap)
        if case .choice(let picked)? = await ask(IntroCopy.recap(await recapFacts())), picked != Pick.recapDone {
            notch.fixActions.openSettings?(picked == Pick.finish("permissions") ? .permissions : .browsers, nil)
        }
        guard live else { return }
        say(IntroCopy.home(.now(notch.preferences)))
        remainingRequired = remaining()
        if remainingRequired.isEmpty { await setup.recordFinished() }
        await dwell(Timing.home)
    }

    /// The recap's facts, read now: each step this tour covered, as the system and the daemon say it stands.
    private func recapFacts() async -> IntroCopy.Recap {
        var facts = IntroCopy.Recap()
        facts.email = account?.account?.email
        if Self.connected(setup.ai) { facts.ai = AISnapshot.label(setup.ai?.current ?? "") }
        if setup.permissions != nil {
            let rows = setup.setupRows
            facts.permissions = (rows.filter { $0.status == .granted }.count, rows.count,
                                 rows.filter { $0.status != .granted }.map { PermissionCopy.label($0.id) })
        }
        if plan.contains(.browsers) {
            await setup.refreshBrowsers()
            let profiles = (setup.browsers?.browsers ?? []).flatMap { browser in
                browser.profiles.filter { !$0.ferbIdentity }.map { (browser.label, $0) }
            }
            let left = profiles.first { $0.1.state != .paired }
            facts.browsers = (profiles.filter { $0.1.state == .paired }.count, profiles.count,
                              left.map { "\($0.0)’s \($0.1.name) profile" }, left?.1.state.canAdd == true)
        }
        if plan.contains(.identity) {        // as the beat left it: Later asks the engine nothing
            facts.ownEmail = setup.identity?.paired == true
        }
        if let first = firstTask {
            let result: IntroCopy.Outcome = first.turn.map { ended($0) ? outcome($0) : .stillRunning } ?? .notStarted
            facts.firstTask = (first.request, result)
        }
        return facts
    }
}
