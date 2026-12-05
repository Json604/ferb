import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import XCTest

/// A recogniser driven by the test: what it was asked, and the events it gives.
@MainActor
final class FakeVoice: VoiceInput {
    var offers: SpeechKind
    var tasks: [(SpeechKind, Int)] = []
    var events: (@MainActor (VoiceEvent) -> Void)?
    var finished = 0
    var stopped = 0
    init(_ offers: SpeechKind = .onDevice) { self.offers = offers }
    func kind() -> SpeechKind { offers }
    func startTask(kind: SpeechKind, task: Int, events: @escaping @MainActor (VoiceEvent) -> Void) { tasks.append((kind, task)); self.events = events }
    func finishAudio() { finished += 1 }
    func stop() { stopped += 1; events = nil }
    func heard(_ text: String, final: Bool = false) { heardOn(tasks.last!.1, text, final: final) }
    /// An answer of an earlier task (the recogniser's late one).
    func heardOn(_ task: Int, _ text: String, final: Bool = false) { events?(.heard(task: task, RecognizedSpeech(text, isFinal: final))) }
    func failed(noSpeech: Bool = false, languageMissing: Bool = false, code: Int = 0) {
        events?(.failed(task: tasks.last!.1, noSpeech: noSpeech, languageMissing: languageMissing, code: code))
    }
    func ready() { events?(.ready(task: tasks.last!.1)) }
    func level(_ l: Float) { events?(.level(task: tasks.last!.1, l)) }
}

/// FERB.app's dictation model on the phone: every sequence of Android's shared table
/// (apps/android/app/src/test/resources/dictation-cases.json) through the Swift port.
final class DictationTests: XCTestCase {
    // decision: PHN-605, APP-673, APP-675
    func testEverySharedSequenceKeepsEveryWordUntilTheOwnerLetsGo() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("android/app/src/test/resources/dictation-cases.json")
        let table = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(table["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 8)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            var capture = DictationCapture()
            for (j, s) in (c["steps"] as? [[String: Any]] ?? []).enumerated() {
                var step: DictationCapture.Step?
                if let begin = s["begin"] as? Int { XCTAssertEqual(capture.beginTask(), begin, name) }
                else if let heard = s["heard"] as? String {
                    step = capture.receive(RecognizedSpeech(heard, isFinal: s["final"] as? Bool ?? false, utteranceEnded: s["ended"] as? Bool ?? false,
                                                            start: s["start"] as? Double, end: s["end"] as? Double), task: s["task"] as! Int)
                } else if let task = s["fail"] as? Int { step = capture.fail(task: task, noSpeech: s["noSpeech"] as! Bool) }
                else if s["leave"] != nil { capture.leaveTask() }
                else if s["finish"] != nil { step = capture.finish() }
                else if let text = s["text"] as? String { XCTAssertEqual(capture.text, text, name) }
                else { XCTFail("unknown step in \(name): \(s)") }
                if let want = s["step"] as? String { XCTAssertEqual(step.map(Self.words), want, "\(name), step \(j)") }
            }
        }
    }

    static func words(_ step: DictationCapture.Step) -> String {
        switch step {
        case .keepListening: "keep"
        case .restart: "restart"
        case .failed: "failed"
        case .finished(let text): "finished:\(text)"
        }
    }
}

/// Time the test moves by hand: what `Dictation` runs later, run when the test says that much time has passed.
@MainActor
final class HandClock {
    private var now: TimeInterval = 0
    private var pending: [(at: TimeInterval, id: Int, block: @MainActor () -> Void)] = []
    private var cancelled: Set<Int> = []
    private var next = 0

    func later(_ after: TimeInterval, _ block: @escaping @MainActor () -> Void) -> () -> Void {
        next += 1
        let id = next
        pending.append((now + after, id, block))
        return { [weak self] in MainActor.assumeIsolated { _ = self?.cancelled.insert(id) } }
    }

    func pass(_ seconds: TimeInterval) {
        now += seconds
        let due = pending.filter { $0.at <= now }
        pending.removeAll { $0.at <= now }
        for d in due where !cancelled.contains(d.id) { d.block() }
    }
}

/// Tap to talk (kb PHN-899): a dictation listens through the recogniser's own ends at a pause, until the cross or a
/// minute after the tap, on a clock the test moves.
@MainActor
final class DictationLimitTests: XCTestCase {
    private func dictation(_ voice: FakeVoice, _ clock: HandClock, said: @escaping (String) -> Void = { _ in },
                           ended: @escaping (Dictation.End) -> Void, stopping: @escaping () -> Void = {}) -> Dictation {
        Dictation(input: voice, kind: .onDevice, words: said, ended: ended, later: { clock.later($0, $1) }, stopping: stopping)
    }

    // decision: PHN-899
    func testItStopsByItselfAMinuteAfterTheTapAndKeepsTheWords() {
        let voice = FakeVoice(), clock = HandClock()
        var end: Dictation.End?
        var stopped = 0
        let d = dictation(voice, clock, ended: { end = $0 }, stopping: { stopped += 1 })
        d.start()
        voice.heard("Plan the trip")
        clock.pass(Dictation.limit - 0.5)
        XCTAssertEqual(voice.finished, 0, "still listening just before the minute")
        XCTAssertNil(end)
        clock.pass(0.5)
        XCTAssertEqual(stopped, 1)
        XCTAssertEqual(voice.finished, 1, "the minute asks for the last words, as the cross does")
        XCTAssertTrue(d.finishing)
        voice.heard("Plan the trip.", final: true)
        XCTAssertEqual(end, .words("Plan the trip."))
        XCTAssertEqual(voice.tasks.count, 1, "no new task after the minute")
    }

    // decision: PHN-899
    func testTheCrossEndsItAndTheMinuteNeverComesAfter() {
        let voice = FakeVoice(), clock = HandClock()
        var ends: [Dictation.End] = []
        var stopped = 0
        let d = dictation(voice, clock, ended: { ends.append($0) }, stopping: { stopped += 1 })
        d.start()
        voice.heard("Buy milk")
        d.finish()
        voice.heard("Buy milk.", final: true)
        clock.pass(Dictation.limit + 1)
        XCTAssertEqual(ends, [.words("Buy milk.")])
        XCTAssertEqual(stopped, 0)
    }

    // decision: PHN-899, APP-675
    func testAPauseThatEndsTheRecognisersTaskListensOnWithoutLosingOrRepeatingWords() {
        let voice = FakeVoice(.service), clock = HandClock()
        var draft = ""
        var end: Dictation.End?
        let d = dictation(voice, clock, said: { draft = $0 }, ended: { end = $0 })
        d.start()
        voice.heard("Buy milk")
        voice.heard("Buy milk", final: true)          // the recogniser ends its task at a pause
        XCTAssertEqual(voice.tasks.count, 2)
        voice.failed(noSpeech: true)                  // and the next one hears nothing for a while
        XCTAssertEqual(voice.tasks.count, 3)
        voice.heardOn(0, "Buy milk", final: true)     // a late answer of the first task
        voice.heard("and eggs")
        XCTAssertEqual(draft, "Buy milk and eggs")
        clock.pass(30)
        XCTAssertNil(end, "a pause never ends it early")
        d.finish()
        voice.heard("and eggs", final: true)
        XCTAssertEqual(end, .words("Buy milk and eggs"), "every word once, in order")
    }
}

/// Speaking to FERB from the phone (kb PHN-899, PHN-604, PHN-605): told first, asked in context, tap to talk, never sent
/// by itself (Android's VoiceTest).
@MainActor
final class VoiceTests: XCTestCase {
    private var rig: Rig!
    private var voice: FakeVoice!
    private var mic = false

    override func setUp() async throws {
        rig = Rig()
        voice = FakeVoice()
        rig.session.unlocked()
        rig.session.foreground(true)
    }

    override func tearDown() async throws { rig.tearDown() }

    private func model(_ input: VoiceInput? = nil) async -> AppModel {
        let c = rig.clock
        let m = AppModel(api: rig.phone, account: rig.account, session: rig.session, prefs: rig.prefs, local: rig.local, screenLock: { true }, corpus: nil,
                         now: { Date(timeIntervalSince1970: c.t) }, voice: input ?? voice, micAllowed: { [weak self] in self?.mic ?? false })
        m.prompts = rig.prompts
        await eventually("main") { m.ui.gate == .main }
        return m
    }

    // decision: PHN-899, PHN-604
    func testTheFirstTapSaysWhatHappensToTheVoiceThenIOSAsksThenItListens() async {
        let vm = await model()
        XCTAssertEqual(vm.voiceTap(), .done)
        XCTAssertEqual(vm.sheet, .voice(.onDevice))
        XCTAssertTrue(voice.tasks.isEmpty, "nothing listens before the owner has read it")
        vm.voiceTold(.onDevice)
        XCTAssertNil(vm.sheet)
        XCTAssertEqual(vm.voiceTap(), .askMicrophone, "iOS's questions come next")
        XCTAssertTrue(voice.tasks.isEmpty)
        mic = true
        vm.microphoneAnswered(true)
        XCTAssertEqual(vm.voiceTap(), .done)
        XCTAssertEqual(voice.tasks.map(\.1), [0])
        XCTAssertEqual(voice.tasks.first?.0, .onDevice)
        XCTAssertTrue(vm.listening)
    }

    // decision: PHN-899, PHN-605, APP-675
    func testATapStartsAndTheCrossStopsAndTheWordsStayAfterTheDraftAndNothingIsSent() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        vm.typed("Remind me")
        vm.voiceTap()
        voice.ready()
        XCTAssertEqual(vm.mic, .listening, "the button is the cross while it listens")
        voice.heard("to water")
        XCTAssertEqual(vm.draft, "Remind me to water")
        voice.heard("to water the plants.", final: true)
        XCTAssertEqual(voice.tasks.count, 2, "a new task takes the microphone")
        XCTAssertTrue(vm.listening, "still listening")
        rig.clock.t += 4
        voice.heard("At six")
        vm.voiceTap()                                 // the cross
        XCTAssertEqual(voice.finished, 1)
        XCTAssertEqual(voice.tasks.count, 2, "the cross never starts another")
        XCTAssertEqual(vm.mic, .finishing)
        XCTAssertTrue(vm.listening, "still waiting for the last words")
        voice.heard("At six.", final: true)
        XCTAssertFalse(vm.listening)
        XCTAssertEqual(vm.draft, "Remind me to water the plants. At six.")
        await settle()
        XCTAssertFalse(rig.phone.calls.contains { $0.hasPrefix("send") }, "never sent by itself")
    }

    // decision: PHN-899, PHN-605
    func testWithoutALastAnswerWhatWasSaidStaysAfterTheGrace() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        vm.voiceTap()
        voice.ready()
        voice.heard("Book the train")
        rig.clock.t += 2
        vm.voiceTap()
        XCTAssertTrue(vm.listening)
        await eventually("the grace", timeout: 5) { !vm.listening }
        XCTAssertEqual(vm.draft, "Book the train")
        XCTAssertGreaterThanOrEqual(voice.stopped, 1)
    }

    // decision: PHN-899
    func testListeningStopsByItselfAfterTheLimitAndSaysSo() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        XCTAssertEqual(vm.listenLimit, 60, "a minute")
        vm.listenLimit = 0.2
        vm.voiceTap()
        voice.ready()
        voice.heard("Plan the trip to the coast")
        await eventually("the limit") { vm.mic == .finishing }
        XCTAssertEqual(voice.finished, 1, "the last words are asked for, as after the cross")
        voice.heard("Plan the trip to the coast.", final: true)
        XCTAssertFalse(vm.listening)
        XCTAssertEqual(vm.draft, "Plan the trip to the coast.")
        XCTAssertEqual(vm.ui.note, Note("voice_limit"))
        XCTAssertEqual(voice.tasks.count, 1)
    }

    // decision: PHN-899, PHN-605
    func testTheCrossBeforeItIsReadyJustStopsAndAFailureLeavesTheDraft() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        vm.typed("Hi")
        vm.voiceTap()
        XCTAssertEqual(vm.mic, .readying)
        vm.voiceTap()
        XCTAssertNil(vm.ui.note, "nothing to say: he stopped it")
        XCTAssertFalse(vm.listening)
        XCTAssertEqual(vm.draft, "Hi")
        vm.voiceTap()
        voice.failed()
        XCTAssertFalse(vm.listening)
        XCTAssertEqual(vm.draft, "Hi")
        XCTAssertEqual(vm.ui.note, Note("voice_failed"))
    }

    // decision: PHN-642, PHN-643
    func testTheMicrophoneShowsGettingReadyListeningWithItsLevelThenFinishing() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        vm.voiceTap()
        XCTAssertEqual(vm.mic, .readying, "until the recogniser takes the sound")
        voice.level(0.8)
        XCTAssertEqual(vm.micLevel, 0, "no level before it listens")
        voice.ready()
        XCTAssertEqual(vm.mic, .listening)
        voice.level(0.6)
        XCTAssertEqual(vm.micLevel, 0.6)
        voice.heard("water the plants")
        rig.clock.t += 2
        vm.voiceTap()
        XCTAssertEqual(vm.mic, .finishing)
        voice.heard("water the plants.", final: true)
        XCTAssertEqual(vm.mic, .idle)
        XCTAssertEqual(vm.micLevel, 0)
    }

    // decision: PHN-642, PHN-643
    func testATapWhileTheLastWordsAreComingKeepsThemAndListensAgain() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        vm.voiceTap()
        voice.ready()
        voice.heard("Buy milk")
        rig.clock.t += 2
        vm.voiceTap()
        XCTAssertEqual(vm.mic, .finishing)
        vm.voiceTap()
        XCTAssertEqual(voice.tasks.count, 2, "a new recognition, never a silent no-op")
        XCTAssertEqual(vm.mic, .readying)
        XCTAssertEqual(vm.draft, "Buy milk")
    }

    // decision: PHN-642, PHN-643
    func testEachRecogniserFailureIsSaidInPlainWords() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        vm.voiceTap()
        voice.ready()
        voice.failed(noSpeech: true)                  // a pause while listening: a new task listens on
        XCTAssertEqual(voice.tasks.count, 2)
        rig.clock.t += 2
        vm.voiceTap()
        voice.heard("", final: true)                  // stopped, and nothing was heard
        XCTAssertEqual(vm.ui.note, Note("voice_no_speech"))
        for (code, words) in [(-1, "voice_network"), (AppModel.micStartFailed, "voice_mic_busy"), (1101, "voice_network"), (42, "voice_failed")] {
            vm.voiceTap()
            voice.failed(code: code)
            XCTAssertEqual(vm.ui.note, Note(words), "code \(code)")
            XCTAssertEqual(vm.mic, .idle)
        }
    }

    // decision: PHN-604
    func testNoOnDeviceSpeechForTheLanguageTellsTheOwnerBeforeApplesServiceIsUsed() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        vm.voiceTap()
        voice.offers = .service
        voice.failed(languageMissing: true)
        XCTAssertEqual(vm.sheet, .voice(.service))
        vm.voiceTold(.service)
        vm.voiceTap()
        XCTAssertEqual(voice.tasks.last?.0, .service)
    }

    // decision: PHN-899, PHN-605, PHN-15
    func testLeavingTheAppStopsTheMicrophoneAndKeepsTheWords() async {
        rig.prefs.voiceTold = [SpeechKind.onDevice.rawValue]; mic = true
        let vm = await model()
        vm.voiceTap()
        voice.heard("Call the bank")
        rig.session.foreground(false)
        await eventually("stopped") { !vm.listening }
        XCTAssertGreaterThanOrEqual(voice.stopped, 1)
        XCTAssertEqual(vm.draft, "Call the bank")
    }

    // decision: PHN-899, PHN-605
    func testAPhoneWithoutSpeechRecognitionSaysSo() async {
        let vm = await model(FakeVoice(.none))
        vm.voiceTap()
        XCTAssertEqual(vm.ui.note, Note("voice_unavailable"))
        XCTAssertNil(vm.sheet)
    }

    /// Where a file sent from the phone landed: the Mac's words once the library carries them, else the default place.
    // decision: PHN-608
    func testTheDefaultPlaceForFilesFromThePhoneIsAndroidsWords() {
        XCTAssertEqual(L.s("tr_place_default"), "Downloads › FERB from phone")
        XCTAssertNil(UploadPlace.shown(Uploaded(uploadId: "u-1", saved: "/Users/someone/Downloads/FERB from phone/u-1-a.pdf", size: 3, savedIn: nil)))
        XCTAssertEqual(UploadPlace.shown(Uploaded(uploadId: "u-1", saved: "/Users/someone/Documents/From my phone/u-1-a.pdf", size: 3,
                                                  savedIn: "Documents › From my phone")), "Documents › From my phone")
        XCTAssertEqual(L.s("tr_place", L.s("tr_place_default")), "Saved in Downloads › FERB from phone")
    }
}
