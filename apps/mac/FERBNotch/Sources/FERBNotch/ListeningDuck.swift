import AppKit
import AudioToolbox
import CoreAudio
import FerbKit

// While FERB listens, the Mac's other sound plays quieter, never paused (owner 2026-12-04: "when i use this microphone
// in phone/mac all the other things playing ... lets just lower volume all on devices and not stop voice"). The output's
// own volume is lowered, so everything playing keeps playing, quieter, and goes back to exactly where it was when
// listening ends: finished, cancelled, failed, or FERB quit. A crash leaves a note that the next launch restores.

/// The Mac's sound outputs as the duck sees them, by each device's unique id (stable across launches). Tests stand in
/// for it; only `CoreAudioOutputs` touches the hardware.
@MainActor
protocol SoundOutputs: AnyObject {
    /// The default output device, nil when there is none.
    func current() -> String?
    /// Its volume 0…1, nil when it has none FERB can set.
    func volume(_ device: String) -> Float?
    @discardableResult func setVolume(_ device: String, _ value: Float) -> Bool
    /// Calls `changed` when the default output changes (headphones put on), until `stopWatching`.
    func watch(_ changed: @escaping @MainActor () -> Void)
    func stopWatching()
}

/// Lowers the Mac's sound while FERB listens and puts it back after. One for the app, used by every way of dictating
/// (held keys, the microphone button, the listening panel) through `DuckingVoice`.
@MainActor
final class ListeningDuck {
    /// Other sound plays at this share of its volume while FERB listens. A feel value the owner judges live.
    static let share: Float = 0.3
    /// The listening cue (APP-566's acknowledgement) plays first: its chime is over by about 0.45 s (render.py's files:
    /// 20 dB under its peak at 420 ms), so the sound is lowered after it and the cue is heard at full volume.
    static let delay: TimeInterval = 0.5
    /// The note a crash leaves: which outputs were lowered, from what, to what (no owner preference).
    static let noteKey = "FERBListeningDuck"

    struct Lowered: Codable, Equatable {
        var device: String
        var was: Float
        /// The volume the output reported once lowered.
        var set: Float
        /// The volume FERB asked for (a Bluetooth output may report the change a moment later); nil in a note from an
        /// older build.
        var asked: Float?

        /// The output's volume `now` is still where FERB left it.
        func isFERBs(_ now: Float) -> Bool {
            abs(now - set) <= ListeningDuck.sameVolume || asked.map { abs(now - $0) <= ListeningDuck.sameVolume } ?? false
        }
    }

    private let outputs: SoundOutputs
    private let defaults: UserDefaults
    private let after: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void
    private var lowered: [Lowered] = []
    private var cancelPending: (() -> Void)?
    private var watching = false
    private(set) var listening = false

    /// `after`: runs its action once after a delay and returns what cancels it (tests run it at once or by hand).
    init(outputs: SoundOutputs, defaults: UserDefaults,
         after: @escaping @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = ListeningDuck.timer) {
        self.outputs = outputs
        self.defaults = defaults
        self.after = after
    }

    static func timer(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { action() }
        }
        return { task.cancel() }
    }

    /// Listening began: the sound is lowered once the listening cue has played.
    func begin() {
        guard !listening else { return }
        listening = true
        cancelPending = after(Self.delay) { [weak self] in self?.lower() }
    }

    /// Listening ended, however: every output lowered goes back to its volume.
    func end() {
        guard listening || !lowered.isEmpty else { return }
        listening = false
        cancelPending?(); cancelPending = nil
        if watching { outputs.stopWatching(); watching = false }
        lowered = Self.restore(lowered, outputs)
        save()
    }

    /// At launch: what a crash left lowered goes back.
    func recover() {
        guard let data = defaults.data(forKey: Self.noteKey) else { return }
        let left = (try? JSONDecoder().decode([Lowered].self, from: data)) ?? []
        lowered = Self.restore(left, outputs)
        save()
    }

    private func lower() {
        cancelPending = nil
        guard listening else { return }
        duck(outputs.current())
        if !watching {
            watching = true
            // Headphones put on while he speaks: the new output is lowered too; the old one is put back at the end.
            outputs.watch { [weak self] in
                guard let self, self.listening else { return }
                self.duck(self.outputs.current())
            }
        }
    }

    private func duck(_ device: String?) {
        guard let device, !lowered.contains(where: { $0.device == device }),
              let was = outputs.volume(device), was > 0 else { return }
        let asked = was * Self.share
        guard outputs.setVolume(device, asked) else { return }
        // what the output took, not what was asked: outputs keep their volume in steps (the built-in speakers have 16),
        // so 30% reads back as the nearest step, and comparing with the asked value took FERB's own lowering for his
        // and never put the sound back (the owner, 2026-12-04: "does low it but doesnt take it back")
        lowered.append(Lowered(device: device, was: was, set: outputs.volume(device) ?? asked, asked: asked))
        save()
    }

    /// Puts each output back, unless the owner set its volume himself meanwhile (his choice stands): a volume still where
    /// FERB left it, to within half an output step, is FERB's. An output that is gone (headphones taken off) is kept, to
    /// be put back at the next end or launch if it is still lowered then.
    static func restore(_ lowered: [Lowered], _ outputs: SoundOutputs) -> [Lowered] {
        lowered.filter { entry in
            guard let now = outputs.volume(entry.device) else { return true }
            if entry.isFERBs(now) { outputs.setVolume(entry.device, entry.was) }
            return false
        }
    }

    /// Half of the coarsest volume step macOS outputs use (1/16, the built-in speakers' and the volume keys'): one press
    /// of a volume key moves further than this, so his own change is still told apart.
    static let sameVolume: Float = 1.0 / 32

    private func save() {
        if lowered.isEmpty {
            if defaults.object(forKey: Self.noteKey) != nil { defaults.removeObject(forKey: Self.noteKey) }
        } else if let data = try? JSONEncoder().encode(lowered) {
            defaults.set(data, forKey: Self.noteKey)
        }
    }
}

/// The microphone, with the Mac's other sound lowered while it listens. Every way of dictating goes through the model's
/// one microphone, so this is the one place the duck starts and ends.
@MainActor
final class DuckingVoice: VoiceCapturing {
    let inner: VoiceCapturing
    let duck: ListeningDuck
    private var quitting: NSObjectProtocol?

    init(_ inner: VoiceCapturing, duck: ListeningDuck) {
        self.inner = inner
        self.duck = duck
        duck.recover()
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                                          queue: .main) { [weak duck] _ in
            MainActor.assumeIsolated { duck?.end() }
        }
    }

    deinit { if let quitting { NotificationCenter.default.removeObserver(quitting) } }

    func start(update: @escaping (String) -> Void, level: @escaping ([VoiceFrame]) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) {
        duck.begin()
        inner.start(update: update, level: level, completion: { [duck] result in
            duck.end()
            completion(result)
        })
    }

    /// The sound comes back as the owner finishes, before the closing cue plays.
    func finish() {
        duck.end()
        inner.finish()
    }

    func cancel() {
        duck.end()
        inner.cancel()
    }
}

/// The real outputs, through Core Audio: the default output device and its main volume (the one the menu bar's slider
/// sets). Nothing is read until the duck asks.
@MainActor
final class CoreAudioOutputs: SoundOutputs {
    private var listener: AudioObjectPropertyListenerBlock?
    private static var defaultOutput = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                                  mElement: kAudioObjectPropertyElementMain)

    func current() -> String? {
        var address = Self.defaultOutput
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return Self.uid(device)
    }

    func volume(_ device: String) -> Float? {
        guard let id = Self.device(device) else { return nil }
        var address = Self.mainVolume
        guard AudioHardwareServiceHasProperty(id, &address) else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioHardwareServiceGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    func setVolume(_ device: String, _ value: Float) -> Bool {
        guard let id = Self.device(device) else { return false }
        var address = Self.mainVolume
        var settable = DarwinBoolean(false)
        guard AudioHardwareServiceIsPropertySettable(id, &address, &settable) == noErr, settable.boolValue else { return false }
        var level = Float32(min(max(value, 0), 1))
        return AudioHardwareServiceSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level) == noErr
    }

    func watch(_ changed: @escaping @MainActor () -> Void) {
        stopWatching()
        let block: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { changed() } }
        var address = Self.defaultOutput
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block) == noErr {
            listener = block
        }
    }

    func stopWatching() {
        guard let listener else { return }
        var address = Self.defaultOutput
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        self.listener = nil
    }

    private static var mainVolume: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                   mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func uid(_ device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    private static func device(_ uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return nil }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return nil }
        return devices.first { Self.uid($0) == uid }
    }
}
