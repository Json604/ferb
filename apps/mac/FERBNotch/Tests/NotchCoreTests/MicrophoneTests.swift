import XCTest
import FerbKit
@testable import FERBNotch

@MainActor
final class MicrophoneTests: XCTestCase {
    // decision: APP-568
    func testHeldVoiceReturnsRealTranscriptToDraftWithoutSubmitting() {
        let mic = FakeMicrophone()
        let model = NotchModel(preferences: scratchDefaults(), microphone: mic)
        model.session.draft = "Please"
        model.beginHeldVoice()
        XCTAssertEqual(model.session.phase, .listening)
        mic.update?("find my notes")
        XCTAssertEqual(model.voiceTranscript, "find my notes")
        model.finishHeldVoice()
        XCTAssertTrue(mic.finished)
        mic.completion?(.success("find my notes"))
        XCTAssertEqual(model.session.draft, "Please find my notes")
        XCTAssertEqual(model.session.phase, .draft)
        XCTAssertNil(model.session.activeTaskID)
    }

    /// Owner 2026-12-05: "when im done spaeking. the cursor is not on text - so i can tjsut press enter there". When
    /// dictation he held ends with words left unsent, the presentation that follows takes keyboard focus (the panel
    /// or window becomes key even though the held chord kept it from being key while he spoke); nothing heard, or
    /// words sent on release, takes none.
    // decision: APP-568
    func testDictationThatLeavesWordsUnsentTakesTheKeyboard() {
        for (heard, sendOnRelease, expected) in [("find my notes", false, true), ("", false, false),
                                                 ("find my notes", true, false)] {
            let mic = FakeMicrophone()
            let preferences = scratchDefaults()
            preferences.set(sendOnRelease, forKey: NotchModel.sendOnReleaseKey)
            let model = NotchModel(preferences: preferences, microphone: mic)
            var focusAsked: [Bool] = []
            model.beginHeldVoice()
            model.onPresentationChange = { [weak model] _ in focusAsked.append(model?.focusAfterVoice ?? false) }
            model.finishHeldVoice()
            mic.completion?(.success(heard))
            XCTAssertEqual(focusAsked.contains(true), expected, "heard \"\(heard)\", send on release \(sendOnRelease)")
            XCTAssertFalse(model.focusAfterVoice, "asked once")
        }
    }

    // decision: APP-568, APP-552
    func testCancelStopsRecorderAndRestoresSnapshot() {
        let mic = FakeMicrophone()
        let model = NotchModel(preferences: scratchDefaults(), microphone: mic)
        model.session.draft = "Keep me"
        model.beginHeldVoice()
        mic.update?("discard this")
        model.cancelHeldVoice()
        XCTAssertTrue(mic.cancelled)
        XCTAssertEqual(model.session.draft, "Keep me")
        XCTAssertFalse(model.expanded)
    }

    // decision: APP-568
    func testPermissionFailurePreservesDraftAndExplainsRecovery() {
        let mic = FakeMicrophone()
        let model = NotchModel(preferences: scratchDefaults(), microphone: mic)
        model.session.draft = "Keep me"
        model.startDictation()
        mic.completion?(.failure(NSError(domain: "FERBVoice", code: 1, userInfo: [NSLocalizedDescriptionKey: "Allow microphone in Settings"])))   // FERB's own words (Microphone.fail); a system error's are logged (APP-1165)
        XCTAssertEqual(model.session.draft, "Keep me")
        XCTAssertEqual(model.promptError, "Allow microphone in Settings")
        XCTAssertTrue(model.canCompose)
    }
}

@MainActor
private final class FakeMicrophone: VoiceCapturing {
    var update: ((String) -> Void)?
    var completion: ((Result<String, Error>) -> Void)?
    var finished = false
    var cancelled = false
    var level: (([VoiceFrame]) -> Void)?
    func start(update: @escaping (String) -> Void, level: @escaping ([VoiceFrame]) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) {
        self.update = update; self.level = level; self.completion = completion
    }
    func finish() { finished = true }
    func cancel() { cancelled = true }
}
