import XCTest
@testable import FerbAppModel
@testable import FerbAppUI

/// The first run's asks on fakes (kb PHN-635..639; Android's FirstRunTest): all allowed, some declined, already
/// decided by iOS (no page), a relaunch (never again), an update that adds an ask (only it), and the pairing page
/// reachable with everything declined.
final class FirstRunTests: XCTestCase {
    private var decided = Set<FirstRun.Ask>()
    private var asked = Set<String>()
    private func make(_ wanted: [FirstRun.Ask] = FirstRun.Ask.allCases) -> FirstRun {
        FirstRun(wanted: wanted, decided: { [unowned self] in decided.contains($0) }, asked: { [unowned self] in asked },
                 record: { [unowned self] in asked = $0 })
    }

    // decision: PHN-635, PHN-636
    func testAllAllowed() {
        let r = make()
        XCTAssertEqual(r.pending(), [.notifications, .location, .camera, .microphone])
        XCTAssertTrue(r.showsOver(unlockedPage: true))
        XCTAssertFalse(r.showsOver(unlockedPage: false), "never before the unlock")
        while let a = r.pending().first { decided.insert(a); r.answered(a) }
        XCTAssertFalse(r.showsOver(unlockedPage: true))
    }

    // decision: PHN-636, PHN-639
    func testSomeDeclinedAndEverythingDeclinedStillPairs() {
        let r = make()
        r.answered(.notifications)
        decided.insert(.location); r.answered(.location)
        r.answered(.camera)
        r.answered(.microphone)
        XCTAssertTrue(r.pending().isEmpty)
        XCTAssertFalse(make().showsOver(unlockedPage: true), "the pairing page shows: nothing holds it")
        asked = []; decided = []
        make().notNow()
        XCTAssertEqual(asked, Set(FirstRun.Ask.allCases.map(\.rawValue)))
    }

    // decision: PHN-636
    func testAlreadyDecidedShowsNoPage() {
        decided = Set(FirstRun.Ask.allCases)
        XCTAssertTrue(make().pending().isEmpty)
        decided.remove(.camera)
        XCTAssertEqual(make().pending(), [.camera])
    }

    // decision: PHN-636
    func testARelaunchNeverAsksAgain() {
        make().notNow()
        decided = []
        XCTAssertTrue(make().pending().isEmpty)
    }

    // decision: PHN-636
    func testAnUpdateAddingAnAskShowsOnlyIt() {
        asked = ["notifications", "location", "camera"]
        XCTAssertTrue(make([.notifications, .location, .camera]).pending().isEmpty)
        XCTAssertEqual(make().pending(), [.microphone])
    }
}

/// The page never waits on an answer iOS doesn't give (journal 358: on some simulators notifications' settings answer
/// never came, and the page never showed). On a fake iOS: the settings answer is waited for at most `answerWait`, and a
/// late one still lands; while one of iOS's questions stays open the buttons wait only `answerWait`, then Not now skips
/// and Continue opens Settings; an answer that comes after is kept, and Continue's questions go on only while he is on
/// them.
@MainActor
final class FirstRunAskerTests: XCTestCase {
    private var suites: [String] = []
    private var prefs: Prefs!
    /// iOS's questions and settings reads the fake holds open until a test answers them.
    private var questions: [CheckedContinuation<Bool, Never>] = []
    private var reads: [CheckedContinuation<Bool, Never>] = []
    private var settingsOpened = 0

    override func tearDown() async throws {
        // Answer whatever is still open, as a run goes on to its next question, so nothing is left waiting.
        for _ in 0..<50 {
            while let q = questions.popLast() { q.resume(returning: false) }
            while let r = reads.popLast() { r.resume(returning: false) }
            await Task.yield()
        }
        for s in suites { UserDefaults.standard.removePersistentDomain(forName: s) }
    }

    /// An asker on a fake iOS that answers its questions only when the test does.
    private func asker(settings: (@MainActor () async -> Bool)? = nil) -> FirstRunAsker {
        let suite = "ferb-first-run-\(UUID().uuidString)"
        suites.append(suite)
        prefs = Prefs(defaults: UserDefaults(suiteName: suite)!)
        let system = FirstRunAsker.System(
            notificationsNotAsked: settings ?? { true },
            ask: { [unowned self] _ in await withCheckedContinuation { questions.append($0) } },
            openSettings: { [unowned self] in settingsOpened += 1 })
        return FirstRunAsker(prefs: prefs, sensors: Sensors(prefs: prefs), system: system)
    }

    private var keptNotifications: Bool { prefs.firstRunAsked.contains(FirstRun.Ask.notifications.rawValue) }

    /// Lets what is queued on the main actor run (no clock): for checks that something did not happen.
    private func drain() async { for _ in 0..<20 { await Task.yield() } }

    // decision: PHN-862
    func testThePageNeverWaitsForAnAnswerThatDoesNotCome() async {
        let asker = asker(settings: { [unowned self] in await withCheckedContinuation { reads.append($0) } })
        asker.answerWait = .zero
        await asker.refresh()
        XCTAssertTrue(asker.pending.contains(.notifications), "no answer: not decided yet, on the page")
        await eventually("iOS asked") { !reads.isEmpty }
        reads.removeFirst().resume(returning: false)        // late: iOS has decided after all
        await eventually("the late answer lands") { !asker.pending.contains(.notifications) }
    }

    // decision: PHN-862
    func testAnAnswerInTimeIsUsedAtOnce() async {
        let decided = asker(settings: { false })
        decided.answerWait = .seconds(3600)                 // never reached: the answer comes first
        await decided.refresh()
        XCTAssertFalse(decided.pending.contains(.notifications))
        let undecided = asker(settings: { true })
        undecided.answerWait = .seconds(3600)
        await undecided.refresh()
        XCTAssertTrue(undecided.pending.contains(.notifications))
    }

    // decision: PHN-862
    func testBothButtonsWorkWhenIOSNeverAnswersItsQuestion() async {
        let asker = asker()
        asker.answerWait = .zero
        await asker.refresh()
        asker.start()
        XCTAssertTrue(asker.asking, "Continue under way: the buttons wait")
        await eventually("both buttons work again") { !asker.asking }
        XCTAssertTrue(asker.running && asker.pending.contains(.notifications), "the question still open, its row stays")
        asker.notNow()
        XCTAssertTrue(asker.pending.isEmpty, "Not now skips")
        XCTAssertFalse(asker.running)
        XCTAssertTrue(keptNotifications)
        questions.removeFirst().resume(returning: true)     // iOS answers after all: kept, and nothing more is asked
        await drain()
        XCTAssertTrue(questions.isEmpty)
        XCTAssertTrue(asker.pending.isEmpty)
        XCTAssertEqual(settingsOpened, 0)
    }

    // decision: PHN-862
    func testContinueWhileIOSStaysSilentOpensSettings() async {
        let asker = asker()
        asker.answerWait = .zero
        await asker.refresh()
        asker.start()
        await eventually("both buttons work again") { !asker.asking }
        asker.start()                                       // he could press it: nothing of iOS's is over FERB
        XCTAssertEqual(settingsOpened, 1)
        XCTAssertTrue(asker.pending.isEmpty)
        XCTAssertFalse(asker.running)
        XCTAssertTrue(keptNotifications, "kept as asked: he decides in Settings")
    }

    // decision: PHN-862
    func testAPressWhileTheButtonsWaitDoesNothing() async {
        let asker = asker()
        asker.answerWait = .seconds(3600)                   // never passes here
        await asker.refresh()
        asker.start()
        await eventually("iOS asked") { questions.count == 1 }
        asker.start()
        XCTAssertEqual(settingsOpened, 0)
        XCTAssertTrue(asker.running && asker.asking)
    }

    // decision: PHN-862
    func testHisAnswerAfterTheWaitIsKeptAndTheQuestionsGoOn() async {
        let asker = asker()
        asker.answerWait = .zero                            // he takes longer than the wait over iOS's prompt
        asker.allSetPause = .zero
        await asker.refresh()
        let rows = asker.pending
        asker.start()
        await eventually("both buttons work while the prompt is up") { !asker.asking }
        questions.removeFirst().resume(returning: true)
        await eventually("the next question, or the end") { !questions.isEmpty || !asker.running }
        XCTAssertTrue(keptNotifications)
        if asker.running { XCTAssertEqual(asker.pending, rows, "the rows stay until the questions end") }
        for _ in 0..<200 where asker.running {
            while let q = questions.popLast() { q.resume(returning: false) }
            await Task.yield()
        }
        XCTAssertFalse(asker.running)
        XCTAssertTrue(asker.pending.isEmpty, "every answer kept")
        XCTAssertEqual(settingsOpened, 0)
    }
}
