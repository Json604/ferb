import AVFoundation
import FerbAppModel
import FerbDesign
@preconcurrency import Speech

/// Apple's speech recogniser behind `VoiceInput` (kb PHN-604; FERB.app's Microphone.swift on the phone). Where this
/// iPhone recognises the language on the phone itself (`supportsOnDeviceRecognition`) every request requires it
/// (`requiresOnDeviceRecognition`) and nothing leaves the phone. Where it can't, Apple's speech service is used: it may
/// send the sound of the voice to Apple. The owner is told which before his first use of each (`.voice`). The microphone
/// runs only from his tap to the cross (a minute at most, PHN-899); its buffers go to the request in memory and nowhere
/// else: nothing is written, kept or sent to the Mac.
@MainActor
final class AppleSpeech: VoiceInput {
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private let feed = Feed()
    private var running = false

    /// The tap's side, on AVFAudio's audio thread: the request now taking the sound (swapped when a task is replaced).
    final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var heard: (@Sendable (Float) -> Void)?
        private var framed: (@Sendable ([VoiceFrame]) -> Void)?
        /// The measuring (loudness and six bands a 20 ms block, VOICE.md), used only on the audio thread.
        private var meter: VoiceMeter?
        func set(_ r: SFSpeechAudioBufferRecognitionRequest?) { lock.lock(); request = r; lock.unlock() }
        /// What the microphone hears, measured here off the main thread (kb PHN-657): each 20 ms block's loudness and
        /// six bands, handed on as they come (Silk draws the last second of them); never the sound itself.
        func onLevel(_ f: (@Sendable (Float) -> Void)?, frames: (@Sendable ([VoiceFrame]) -> Void)? = nil) {
            lock.lock(); heard = f; framed = frames; lock.unlock()
        }
        /// A new microphone: a new meter at its sample rate (its smoothing starts from silence).
        func start(sampleRate: Double) { lock.lock(); meter = VoiceMeter(sampleRate: sampleRate); lock.unlock() }
        func receive(_ buffer: AVAudioPCMBuffer) {
            lock.lock()
            let r = request, f = heard, g = framed, m = meter
            lock.unlock()
            r?.append(buffer)
            guard let m, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let frames = m.take(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
            guard let last = frames.last else { return }
            f?(Float(last.level))
            g?(frames)
        }
    }

    /// Both of iOS's questions were answered yes: the microphone and speech recognition.
    static var allowed: Bool {
        AVAudioApplication.shared.recordPermission == .granted && SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    /// iOS's two questions, each only if it isn't answered; true when both are yes.
    static func ask() async -> Bool {
        let mic = await AVAudioApplication.requestRecordPermission()
        guard mic else { return false }
        let speech = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        return speech == .authorized
    }

    func kind() -> SpeechKind {
        guard let r = SFSpeechRecognizer(locale: .current), r.isAvailable else { return .none }
        return r.supportsOnDeviceRecognition ? .onDevice : .service
    }

    func startTask(kind: SpeechKind, task: Int, events: @escaping @MainActor (VoiceEvent) -> Void) {
        if recognizer == nil { recognizer = SFSpeechRecognizer(locale: .current) }
        guard let recognizer, recognizer.isAvailable else {
            events(.failed(task: task, noSpeech: false, languageMissing: false, code: -1))
            return
        }
        if kind == .onDevice && !recognizer.supportsOnDeviceRecognition {
            // the phone was told on-device and can't now: never fall back to Apple's service without the owner's word
            events(.failed(task: task, noSpeech: false, languageMissing: true, code: -2))
            return
        }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = kind == .onDevice
        r.shouldReportPartialResults = true
        r.addsPunctuation = true
        request?.endAudio()
        request = r
        feed.set(r)
        recognition = recognizer.recognitionTask(with: r) { result, error in
            let heard = result.map { res -> RecognizedSpeech in
                let best = res.bestTranscription
                let first = best.segments.first, last = best.segments.last
                return RecognizedSpeech(best.formattedString, isFinal: res.isFinal, utteranceEnded: res.speechRecognitionMetadata != nil,
                                        start: first.map(\.timestamp), end: last.map { $0.timestamp + $0.duration })
            }
            let ns = error as NSError?
            // "no speech detected" (the same fact the Mac reads)
            let noSpeech = ns.map { $0.domain == "kAFAssistantErrorDomain" && $0.code == 1110 } ?? false
            Task { @MainActor in
                if let heard { events(.heard(task: task, heard)) }
                if heard?.isFinal != true, let ns { events(.failed(task: task, noSpeech: noSpeech, languageMissing: false, code: ns.code)) }
            }
        }
        feed.onLevel({ l in Task { @MainActor in events(.level(task: task, l)) } },
                     frames: { f in Task { @MainActor in events(.frames(task: task, f)) } })
        if !running { startMicrophone(task: task, events: events) }
        // the sound goes to this task's request from now: FERB may say "Listening…" (kb PHN-643)
        if running { events(.ready(task: task)) }
    }

    private func startMicrophone(task: Int, events: @escaping @MainActor (VoiceEvent) -> Void) {
        do {
            let session = AVAudioSession.sharedInstance()
            // other sound keeps playing, lowered, and is back at its volume after (the owner, 2026-12-04: "lower volume
            // all on devices and not stop"): `.record` silences every other app whatever its options, so the category
            // that plays and records, ducking the others; FERB's own ticks still come from the speaker
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            let feed = self.feed
            feed.start(sampleRate: input.outputFormat(forBus: 0).sampleRate)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in feed.receive(buffer) }
            engine.prepare()
            try engine.start()
            running = true
        } catch {
            stop()
            // the microphone couldn't start: another app holds it, or a call is on
            events(.failed(task: task, noSpeech: false, languageMissing: false, code: AppModel.micStartFailed))
        }
    }

    func finishAudio() {
        stopMicrophone()
        feed.set(nil)
        request?.endAudio()
    }

    func stop() {
        stopMicrophone()
        feed.set(nil)
        feed.onLevel(nil)
        request?.endAudio()
        request = nil
        recognition?.cancel()
        recognition = nil
        recognizer = nil
    }

    private func stopMicrophone() {
        guard running else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        running = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
