import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// Owner 2026-12-04: "when i use this microphone in phone/mac all the other things playing - their sound should be cut
/// off, not paused", then "lets just lower volume all on devices and not stop voice". While FERB listens the Mac's other
/// sound plays quieter, never paused, and comes back exactly as it was. Stand-in outputs only: no test touches the Mac's
/// real sound.
@MainActor
final class ListeningDuckTests: XCTestCase {
    /// The outputs, stood in: devices by id with their volumes, the default one, and a default-output watch.
    @MainActor final class Outputs: SoundOutputs {
        var volumes: [String: Float] = [:]
        var fixed: Set<String> = []
        var `default`: String?
        var changed: (@MainActor () -> Void)?
        var sets = 0
        /// Outputs that keep their volume in steps, as the built-in speakers do (sixteen).
        var steps: [String: Float] = [:]

        func current() -> String? { self.default }
        func volume(_ device: String) -> Float? { volumes[device] }
        func setVolume(_ device: String, _ value: Float) -> Bool {
            guard volumes[device] != nil, !fixed.contains(device) else { return false }
            volumes[device] = steps[device].map { ($0 * value).rounded() / $0 } ?? value
            sets += 1
            return true
        }
        func watch(_ changed: @escaping @MainActor () -> Void) { self.changed = changed }
        func stopWatching() { changed = nil }
    }

    /// The delay, run by hand.
    @MainActor final class Later {
        var pending: [(TimeInterval, @MainActor () -> Void)] = []
        var cancelled = 0
        lazy var after: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { [unowned self] delay, action in
            self.pending.append((delay, action))
            let index = self.pending.count - 1
            return { [weak self] in
                guard let self, self.pending.indices.contains(index) else { return }
                self.pending[index] = (delay, {})
                self.cancelled += 1
            }
        }
        func run() { let due = pending; pending = []; due.forEach { $0.1() } }
    }

    private func duck(_ outputs: Outputs, _ later: Later, _ defaults: UserDefaults) -> ListeningDuck {
        ListeningDuck(outputs: outputs, defaults: defaults, after: later.after)
    }

    // decision: APP-566, APP-568, APP-1178
    func testOtherSoundIsLoweredAfterTheCueAndComesBackExactly() {
        let outputs = Outputs(), later = Later(), defaults = scratchDefaults("Duck")
        outputs.volumes = ["speakers": 0.62]
        outputs.default = "speakers"
        let duck = duck(outputs, later, defaults)
        duck.begin()
        XCTAssertEqual(outputs.volumes["speakers"], 0.62, "the listening cue plays at full volume first")
        XCTAssertEqual(later.pending.first?.0, ListeningDuck.delay)
        later.run()
        XCTAssertEqual(outputs.volumes["speakers"]!, 0.62 * ListeningDuck.share, accuracy: 0.0001, "lowered, not muted")
        XCTAssertGreaterThan(outputs.volumes["speakers"]!, 0)
        XCTAssertNotNil(defaults.data(forKey: ListeningDuck.noteKey), "a crash leaves a note")
        duck.end()
        XCTAssertEqual(outputs.volumes["speakers"], 0.62, "back exactly as it was")
        XCTAssertNil(defaults.data(forKey: ListeningDuck.noteKey))
        XCTAssertNil(outputs.changed, "no watch left behind")
    }

    // decision: APP-568, APP-1178
    func testListeningThatEndsBeforeTheCueIsOverChangesNothing() {
        let outputs = Outputs(), later = Later(), defaults = scratchDefaults("Duck")
        outputs.volumes = ["speakers": 0.5]
        outputs.default = "speakers"
        let duck = duck(outputs, later, defaults)
        duck.begin()
        duck.end()
        later.run()
        XCTAssertEqual(outputs.sets, 0)
        XCTAssertEqual(later.cancelled, 1)
    }

    /// Headphones put on while he speaks are lowered too; both go back. A volume he sets himself meanwhile stands; an
    /// output already silent, or one FERB can't set, is left alone.
    // decision: APP-568, APP-1178
    func testANewOutputIsLoweredTooAndTheOwnersOwnVolumeStands() {
        let outputs = Outputs(), later = Later(), defaults = scratchDefaults("Duck")
        outputs.volumes = ["speakers": 0.8, "airpods": 0.4, "hdmi": 0.7, "silent": 0]
        outputs.fixed = ["hdmi"]
        outputs.default = "speakers"
        let duck = duck(outputs, later, defaults)
        duck.begin()
        later.run()
        outputs.default = "airpods"
        outputs.changed?()
        XCTAssertEqual(outputs.volumes["airpods"]!, 0.4 * ListeningDuck.share, accuracy: 0.0001)
        outputs.volumes["airpods"] = 0.9                                     // he turns them up himself
        outputs.default = "hdmi"; outputs.changed?()
        outputs.default = "silent"; outputs.changed?()
        duck.end()
        XCTAssertEqual(outputs.volumes, ["speakers": 0.8, "airpods": 0.9, "hdmi": 0.7, "silent": 0])
    }

    /// Owner 2026-12-04: "the sound low on dictation, does low it but doesnt take it back to what it was when done, also
    /// if i do nonotch dictation it takes volume down and when after that i do dictation in open notch chat it again takes
    /// it down". The built-in speakers keep their volume in sixteen steps: 30% of 0.75 reads back as 0.25, not 0.225.
    /// It comes back every time, however many times he dictates, and one press of a volume key still counts as his.
    // decision: APP-1178
    func testAnOutputWithVolumeStepsComesBackEveryTime() {
        let outputs = Outputs(), later = Later(), defaults = scratchDefaults("Duck")
        outputs.volumes = ["speakers": 0.75]
        outputs.steps = ["speakers": 16]
        outputs.default = "speakers"
        let duck = duck(outputs, later, defaults)
        for _ in 0..<3 {                                           // the pill's panel, then the open chat, then again
            duck.begin(); later.run()
            XCTAssertLessThan(outputs.volumes["speakers"]!, 0.75)
            duck.end()
            XCTAssertEqual(outputs.volumes["speakers"], 0.75, "back where it was")
        }
        duck.begin(); later.run()
        outputs.volumes["speakers"]! += 1.0 / 16                   // one press of the volume-up key
        let his = outputs.volumes["speakers"]
        duck.end()
        XCTAssertEqual(outputs.volumes["speakers"], his, "his own change stands")
    }

    /// FERB quit or crashed while listening: the next launch puts the sound back; an output that is gone then is put
    /// back once it is there again.
    // decision: APP-568, APP-1178
    func testWhatACrashLeftLoweredComesBackAtTheNextLaunch() {
        let outputs = Outputs(), later = Later(), defaults = scratchDefaults("Duck")
        outputs.volumes = ["speakers": 0.6, "airpods": 0.5]
        outputs.default = "speakers"
        let first = duck(outputs, later, defaults)
        first.begin(); later.run()
        outputs.default = "airpods"; outputs.changed?()
        // the app is gone; the airpods are taken off
        let airpods = outputs.volumes.removeValue(forKey: "airpods")
        let relaunched = duck(outputs, later, defaults)
        relaunched.recover()
        XCTAssertEqual(outputs.volumes["speakers"], 0.6)
        XCTAssertNotNil(defaults.data(forKey: ListeningDuck.noteKey), "the airpods are still to be put back")
        outputs.volumes["airpods"] = airpods
        duck(outputs, later, defaults).recover()
        XCTAssertEqual(outputs.volumes["airpods"], 0.5)
        XCTAssertNil(defaults.data(forKey: ListeningDuck.noteKey))
    }

    /// Every way of dictating goes through the model's one microphone: the held keys, the microphone button, the
    /// listening panel; finishing, cancelling, typing instead, a failure. Each lowers the sound and puts it back, and the
    /// sound is back before the closing cue plays.
    // decision: APP-566, APP-568, APP-1178
    func testEveryWayOfDictatingLowersAndRestores() {
        let outputs = Outputs(), later = Later(), defaults = scratchDefaults("Duck")
        outputs.volumes = ["speakers": 0.7]
        outputs.default = "speakers"
        let inner = StandInVoice()
        let voice = DuckingVoice(inner, duck: duck(outputs, later, defaults))
        let model = NotchModel(rpc: ScriptedRPC(), preferences: defaults, microphone: voice)
        model.hasHardwareNotch = false
        let lowered = 0.7 * ListeningDuck.share
        let routes: [(String, () -> Void, () -> Void)] = [
            ("held keys, released", { model.beginHeldVoice() }, { model.finishHeldVoice(); inner.completion?(.success("hi")) }),
            ("held keys, cancelled", { model.beginHeldVoice() }, { model.cancelHeldVoice() }),
            ("microphone button, Done", { model.expand(focus: false); model.startDictation() },
             { model.finishVoice(); inner.completion?(.success("hi")) }),
            ("Type instead", { model.startDictation() }, { model.edit() }),
            ("a failure", { model.startDictation() },
             { inner.completion?(.failure(NSError(domain: "FERBVoice", code: 2))) }),
            ("closed", { model.startDictation() }, { model.collapse() }),
        ]
        for (name, begin, end) in routes {
            begin()
            later.run()
            XCTAssertEqual(outputs.volumes["speakers"]!, lowered, accuracy: 0.0001, "\(name): lowered while listening")
            end()
            XCTAssertEqual(outputs.volumes["speakers"], 0.7, "\(name): back as it was")
        }
    }
}

/// The microphone, stood in.
@MainActor
private final class StandInVoice: VoiceCapturing {
    var completion: ((Result<String, Error>) -> Void)?
    func start(update: @escaping (String) -> Void, level: @escaping ([VoiceFrame]) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) { self.completion = completion }
    func finish() {}
    func cancel() { completion = nil }
}
