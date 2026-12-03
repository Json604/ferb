import XCTest
@testable import NotchCore

/// Settings → Phone → "Terminal sessions on your phone" (HAND-730, T-1367): the switch reads and changes the ~/.zshrc
/// hook only through FERB's own command (`ferb setup terminal-sessions on|off|status`, T-1366), run by a stand-in
/// runner here: no process starts and no file is read or written (the real ~/.zshrc is never touched).
@MainActor
final class TerminalSessionsTests: XCTestCase {
    /// A runner that records the arguments and answers each call with its script (the lines, then the exit status).
    private final class FakeRunner {
        var asked: [[String]] = []
        var answers: [[String]: (lines: [String], status: Int32)] = [:]
        var busy = false
        /// Holds the answer until the test lets it go (nil: answers at once).
        var held: (() -> Void)?
        var holding = false

        func run(_ arguments: [String], _ line: @escaping (String) -> Void, _ done: @escaping (Int32) -> Void) -> Bool {
            if busy { return false }
            asked.append(arguments)
            let answer = answers[arguments] ?? (["error: not scripted"], 1)
            let finish = {
                answer.lines.forEach(line)
                done(answer.status)
            }
            if holding { held = finish } else { finish() }
            return true
        }
    }

    private let zshrc = "/Users/someone/.zshrc"

    private func model(_ runner: FakeRunner) -> TerminalSessionsModel {
        TerminalSessionsModel(run: { runner.run($0, $1, $2) })
    }

    /// The command and its words are the engine's (protocol section 7).
    // decision: HAND-730
    func testTheArgumentsAreTheEnginesCommand() {
        XCTAssertEqual(TerminalSessionsModel.arguments("on"), ["setup", "terminal-sessions", "on"])
        XCTAssertEqual(TerminalSessionsModel.arguments("off"), ["setup", "terminal-sessions", "off"])
        XCTAssertEqual(TerminalSessionsModel.arguments("status"), ["setup", "terminal-sessions", "status"])
    }

    /// Opening the page reads the switch (`status`); turning it on runs `on`, off runs `off`; each shows what the
    /// command answered.
    // decision: HAND-730
    func testTheSwitchShowsTheStateAndTurnsTheHookOnAndOff() {
        let runner = FakeRunner()
        runner.answers[["setup", "terminal-sessions", "status"]] = ([#"{"installed": false, "zshrc": "\#(zshrc)"}"#], 0)
        runner.answers[["setup", "terminal-sessions", "on"]] = (["Added FERB's lines at the top of ~/.zshrc.",
                                                                  #"{"installed": true, "changed": true, "zshrc": "\#(zshrc)"}"#], 0)
        runner.answers[["setup", "terminal-sessions", "off"]] = ([#"{"installed": false, "changed": true, "zshrc": "\#(zshrc)"}"#], 0)
        let page = model(runner)
        XCTAssertTrue(page.available)
        XCTAssertNil(page.installed, "not read yet: the switch waits")
        page.load()
        XCTAssertEqual(page.installed, false)
        XCTAssertEqual(page.zshrc, zshrc)
        page.set(true)
        XCTAssertEqual(page.installed, true)
        page.set(false)
        XCTAssertEqual(page.installed, false)
        XCTAssertNil(page.problem)
        XCTAssertEqual(runner.asked, [["setup", "terminal-sessions", "status"], ["setup", "terminal-sessions", "on"],
                                      ["setup", "terminal-sessions", "off"]])
    }

    /// An answer that doesn't say whether the hook is in is read again with `status`.
    // decision: HAND-730
    func testAnAnswerWithoutTheStateIsReadAgain() {
        let runner = FakeRunner()
        runner.answers[["setup", "terminal-sessions", "off"]] = (["Removed."], 0)
        runner.answers[["setup", "terminal-sessions", "status"]] = ([#"{"installed": false, "zshrc": "\#(zshrc)"}"#], 0)
        let page = model(runner)
        page.set(false)
        XCTAssertEqual(runner.asked.last, ["setup", "terminal-sessions", "status"])
        XCTAssertEqual(page.installed, false)
    }

    /// A command that fails says its own words (the engine's `{"error": …}` line with exit status 1, else its last
    /// plain line) and leaves the switch as it was; one that can't start (another setup step runs) says so.
    // decision: HAND-730, PHN-302
    func testAFailureSaysWhyAndTheSwitchStaysAsItWas() {
        let runner = FakeRunner()
        runner.answers[["setup", "terminal-sessions", "status"]] = ([#"{"installed": true, "zshrc": "\#(zshrc)"}"#], 0)
        runner.answers[["setup", "terminal-sessions", "off"]] = ([#"{"error": "Permission denied (os error 13)"}"#], 1)
        runner.answers[["setup", "terminal-sessions", "on"]] = (["ferb: an older ferb without terminal sessions"], 2)
        let page = model(runner)
        page.load()
        page.set(false)
        XCTAssertEqual(page.installed, true)
        XCTAssertEqual(page.problem, "Permission denied (os error 13)")
        page.set(true)
        XCTAssertEqual(page.installed, true)
        XCTAssertEqual(page.problem, "ferb: an older ferb without terminal sessions")

        runner.busy = true
        page.set(false)
        XCTAssertEqual(page.problem, TerminalSessionsWords.alreadyRunning)
        XCTAssertFalse(page.busy)
    }

    /// Try Again runs the command that didn't do it once more (MAC-28): the switch's change, or the read.
    // decision: APP-1165, HAND-730
    func testTryAgainRunsWhatDidntTakeOnceMore() {
        let runner = FakeRunner()
        runner.answers[["setup", "terminal-sessions", "status"]] = ([#"{"installed": true, "zshrc": "\#(zshrc)"}"#], 0)
        runner.answers[["setup", "terminal-sessions", "off"]] = ([#"{"error": "busy"}"#], 1)
        let page = model(runner)
        page.load()
        XCTAssertNil(page.failed)
        page.set(false)
        XCTAssertEqual(page.failed, "off")
        runner.answers[["setup", "terminal-sessions", "off"]] = ([#"{"installed": false, "changed": true}"#], 0)
        page.tryAgain()
        XCTAssertEqual(runner.asked.last, ["setup", "terminal-sessions", "off"])
        XCTAssertEqual(page.installed, false)
        XCTAssertNil(page.failed)
        XCTAssertNil(page.problem)
        page.tryAgain()                                         // nothing failed: nothing runs
        XCTAssertEqual(runner.asked.count, 3)
    }

    /// While a command runs the switch is busy and a second turn waits for it.
    // decision: HAND-730
    func testOneCommandAtATime() {
        let runner = FakeRunner()
        runner.answers[["setup", "terminal-sessions", "on"]] = ([#"{"installed": true, "changed": true, "zshrc": "\#(zshrc)"}"#], 0)
        runner.holding = true
        let page = model(runner)
        page.set(true)
        XCTAssertTrue(page.busy)
        page.set(false)
        XCTAssertEqual(runner.asked.count, 1, "no second command while one runs")
        runner.held?()
        XCTAssertFalse(page.busy)
        XCTAssertEqual(page.installed, true)
    }

    /// A development build has no runner: the page says the switch is FERB.app's and runs nothing.
    // decision: HAND-730
    func testADevelopmentBuildRunsNothing() {
        let page = TerminalSessionsModel(run: nil)
        XCTAssertFalse(page.available)
        page.load()
        page.set(true)
        XCTAssertNil(page.installed)
        XCTAssertFalse(page.busy)
    }
}
