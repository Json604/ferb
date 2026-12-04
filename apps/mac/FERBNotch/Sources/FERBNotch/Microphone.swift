import AppKit
import QuartzCore
import AVFoundation
import AudioCapture
import NotchCore
import FerbKit
@preconcurrency import Speech

/// Dictation is recognized on this Mac only (Task 20 / L26 ruling, final review M5): raw voice is unredacted, so it never
/// goes to Apple's servers. Without on-device recognition for the current language there is no request, and FERB says
/// so instead of listening.
enum OnDeviceSpeech {
    static let unavailable = "Dictation needs on-device speech recognition for your language, and it isn't available "
        + "on this Mac, so FERB doesn't listen (your voice never goes to Apple's servers). Please type your request."

    static func request(supportsOnDevice: Bool) -> SFSpeechAudioBufferRecognitionRequest? {
        guard supportsOnDevice else { return nil }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        return request
    }
}

@MainActor
protocol VoiceCapturing: AnyObject {
    /// `update`: everything said so far. `level`: what the microphone heard, one frame per 20 ms block as it arrives
    /// (loudness and its six bands, FerbKit's VoiceMeter; VOICE.md).
    func start(update: @escaping (String) -> Void, level: @escaping ([VoiceFrame]) -> Void,
               completion: @escaping (Result<String, Error>) -> Void)
    func finish()
    func cancel()
}

/// The tap's side of capture, on AVFAudio's audio thread: the recognition request now taking the audio (swapped when
/// a recognition task is replaced, so no buffer is lost between tasks) and what the listening shape draws: each 20 ms
/// block's loudness and its six bands (FerbKit's VoiceMeter, VOICE.md), measured here, on the tap's thread only.
final class MicrophoneFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private let levels: @Sendable ([VoiceFrame]) -> Void
    /// The measuring, made for the input's sample rate (again if a route change brings another). Tap thread only.
    private var meter: VoiceMeter?
    private var meterRate = 0.0

    init(levels: @escaping @Sendable ([VoiceFrame]) -> Void) { self.levels = levels }

    func feed(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); self.request = request; lock.unlock()
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let request = self.request; lock.unlock()
        request?.append(buffer)
        // The meter reads 20 ms blocks of the first channel, whatever buffer size the hardware delivers.
        let rate = buffer.format.sampleRate, count = Int(buffer.frameLength)
        guard rate > 0, count > 0, let channel = buffer.floatChannelData?[0] else { return }
        if meter == nil || meterRate != rate {
            meter = VoiceMeter(sampleRate: rate)
            meterRate = rate
        }
        guard let frames = meter?.take(UnsafeBufferPointer(start: channel, count: count)), !frames.isEmpty else { return }
        levels(frames)
    }
}

@MainActor
final class Microphone: VoiceCapturing {
    private let engine = AVAudioEngine()
    private var routeObserver: NSObjectProtocol?
    private let routeRecovery = MicrophoneRouteRecovery()
    private var recognizer: SFSpeechRecognizer?
    private var updateTranscript: ((String) -> Void)?
    private var updateLevel: (([VoiceFrame]) -> Void)?
    /// Everything said in this dictation, and which recognition task takes the audio (APP-673).
    private var dictation = DictationCapture()
    private var feed: MicrophoneFeed?
    private var captureStarted = false
    private var isFinishing = false
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var permissionTask: Task<Void, Never>?
    private var finishingTask: Task<Void, Never>?
    private var completion: ((Result<String, Error>) -> Void)?
    private var generation = UUID()
    private var hasTap = false

    init() {
        routeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // Never rebuild on Core Audio's internal notification queue.
            Task { @MainActor in self?.audioConfigurationChanged() }
        }
    }

    deinit { if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) } }

    private func audioConfigurationChanged() {
        guard captureStarted, !isFinishing, completion != nil, !engine.isRunning else { return }
        stopCapture()
        // The old task gets the end of its audio and may still revise its words; they stay in its own slot.
        dictation.leaveTask()
        feed?.feed(nil)
        request?.endAudio(); request = nil
        recognition = nil
        let token = generation
        routeRecovery.schedule { [weak self] in
            guard let self, self.generation == token, !self.isFinishing, self.captureStarted else { return }
            if let error = FERBResetMicrophoneEngine(self.engine) {
                self.complete(.failure(error))
                return
            }
            NSLog("FERB voice: audio configuration changed; rebuilding microphone capture.")
            self.runCapture(token: token)
        }
    }

    func start(update: @escaping (String) -> Void, level: @escaping ([VoiceFrame]) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) {
        cancel()
        self.completion = completion
        updateTranscript = update
        updateLevel = level
        let token = generation
        permissionTask = Task { [weak self] in
            let microphone = await AVCaptureDevice.requestAccess(for: .audio)
            guard let self, self.generation == token, !Task.isCancelled else { return }
            guard microphone else {
                self.fail("Allow Microphone access for \(AppName.current) in System Settings → Privacy & Security.", pane: "microphone")
                return
            }
            let speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard self.generation == token, !Task.isCancelled else { return }
            guard speech == .authorized else {
                self.fail("Allow Speech Recognition for \(AppName.current) in System Settings → Privacy & Security.",
                          pane: "speech_recognition")
                return
            }
            self.beginCapture(token: token)
        }
    }

    private func beginCapture(token: UUID) {
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.isAvailable else {
            fail("Speech recognition is unavailable for your current language. Try again or type your request.",
                 pane: "dictation")
            return
        }
        // Checked before the microphone is tapped: no audio is captured for a request that would leave the Mac.
        guard recognizer.supportsOnDeviceRecognition else {
            fail(OnDeviceSpeech.unavailable, pane: "dictation")
            return
        }
        self.recognizer = recognizer
        captureStarted = true
        // AVFAudio calls the feed on its audio thread; the loudness hops to the main actor, for this dictation only.
        feed = MicrophoneFeed(levels: { [weak self] frames in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.updateLevel?(frames)
            }
        })
        runCapture(token: token)
    }

    /// A recognition task, the tap and the engine: at the start and after an audio route change.
    private func runCapture(token: UUID) {
        guard let feed, startRecognition(token: token) else { return }
        // AVFAudio invokes this on its audio thread; it must not inherit MainActor.
        if let error = FERBInstallMicrophoneTap(engine, { @Sendable buffer, _ in feed.receive(buffer) }) {
            complete(.failure(error))
            return
        }
        hasTap = true
        if let error = FERBStartMicrophoneEngine(engine) { complete(.failure(error)) }
    }

    /// A new recognition task takes the audio from the next buffer on; earlier tasks keep their words.
    @discardableResult
    private func startRecognition(token: UUID) -> Bool {
        guard let recognizer,
              let request = OnDeviceSpeech.request(supportsOnDevice: recognizer.supportsOnDeviceRecognition) else {
            fail(OnDeviceSpeech.unavailable, pane: "dictation")
            return false
        }
        self.request?.endAudio()
        let task = dictation.beginTask()
        self.request = request
        feed?.feed(request)
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let heard = result.map(Self.recognized)
            let noSpeech = (error as NSError?).map(Self.isNoSpeech) ?? false
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.answered(task: task, heard: heard, error: error, noSpeech: noSpeech, token: token)
            }
        }
        return true
    }

    private func answered(task: Int, heard: RecognizedSpeech?, error: Error?, noSpeech: Bool, token: UUID) {
        var step = DictationCapture.Step.keepListening
        if let heard {
            step = dictation.receive(heard, task: task)
            updateTranscript?(dictation.text)
        }
        if heard?.isFinal != true, let error {
            let nsError = error as NSError
            step = dictation.fail(task: task, noSpeech: noSpeech)
            if step != .keepListening {
                NSLog("FERB voice: recognition ended (%@ %ld).", nsError.domain, nsError.code)
            }
        }
        switch step {
        case .keepListening: break
        case .restart:
            // The recognizer ended while the owner is still dictating: a new task on the running microphone.
            guard captureStarted, !isFinishing, hasTap else { return }
            NSLog("FERB voice: recognition ended mid-dictation; continuing with a new recognition task.")
            startRecognition(token: token)
        case .finished(let text): complete(.success(text))
        case .failed:
            complete(.failure(error ?? NSError(domain: "FERBVoice", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Dictation stopped unexpectedly. Try again or type your request."])))
        }
    }

    nonisolated private static func recognized(_ result: SFSpeechRecognitionResult) -> RecognizedSpeech {
        let best = result.bestTranscription
        let first = best.segments.first, last = best.segments.last
        return RecognizedSpeech(best.formattedString, isFinal: result.isFinal,
                                utteranceEnded: result.speechRecognitionMetadata != nil,
                                start: first.map(\.timestamp), end: last.map { $0.timestamp + $0.duration })
    }

    /// Apple Speech's "no speech detected": the recognizer heard nothing in its audio (the same fact hearing reads).
    nonisolated private static func isNoSpeech(_ error: NSError) -> Bool {
        error.domain == "kAFAssistantErrorDomain" && error.code == 1110
    }

    func finish() {
        isFinishing = true
        routeRecovery.cancel()
        // Releasing the chord during a permission prompt must never start recording later.
        guard captureStarted else { complete(.success(dictation.text)); return }
        stopCapture()
        feed?.feed(nil)
        request?.endAudio()
        // The current task's last answer completes the dictation; without one, what was said so far does.
        if case .finished(let text) = dictation.finish() { complete(.success(text)); return }
        finishingTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self else { return }
            self.complete(.success(self.dictation.text))
        }
    }

    func cancel() {
        generation = UUID()
        captureStarted = false
        isFinishing = false
        routeRecovery.cancel()
        updateTranscript = nil
        updateLevel = nil
        recognizer = nil
        permissionTask?.cancel(); permissionTask = nil
        finishingTask?.cancel(); finishingTask = nil
        stopCapture()
        feed?.feed(nil); feed = nil
        request?.endAudio(); request = nil
        recognition?.cancel(); recognition = nil
        completion = nil
        dictation = DictationCapture()
    }

    private func stopCapture() {
        if FERBStopMicrophoneEngine(engine, hasTap) != nil {
            NSLog("FERB voice: microphone cleanup encountered an audio device change.")
        }
        hasTap = false
    }

    private func complete(_ result: Result<String, Error>) {
        let callback = completion
        cancel()
        callback?(result)
    }

    /// `pane`: the System Settings pane that fixes it (APP-1165), drawn as a button beside the words.
    private func fail(_ message: String, pane: String? = nil) {
        var info: [String: Any] = [NSLocalizedDescriptionKey: message]
        if let pane { info[FixPanes.paneInfo] = pane }
        complete(.failure(NSError(domain: "FERBVoice", code: 1, userInfo: info)))
    }
}

/// What the listening shape draws (VOICE.md, Silk): the microphone's last second as 20 ms frames, newest first, and how
/// much voice there has been since listening began (`travel`, which runs Silk's ripples). Only the shape observes it, so
/// the microphone's frames never redraw the rest of the notch; and in silence nothing in it changes, so the shape lies
/// still and nothing is drawn again ("it should move when voice comes").
///
/// The tap brings frames five at a time, ten times a second (VoicePlayout); they are shown on the display's own frames,
/// one display frame at a time, so the shape moves smoothly instead of jumping by 100 ms of voice (owner 2026-12-04:
/// "the animation is lagging a LOT"). The display link runs only while there is voice still to show.
@MainActor
final class ListeningSignal: ObservableObject {
    @Published private(set) var signal = VoiceSignal.silent
    private var playout = VoicePlayout()
    private let clock: () -> CFTimeInterval
    private let ticker: FrameTicker

    /// Below this a loudness or a band is silence: the shape lies still instead of drifting on room noise, and a
    /// level easing toward zero ends there instead of moving the ripples forever.
    static let quiet = 0.002

    init(clock: @escaping () -> CFTimeInterval = CACurrentMediaTime, ticker: FrameTicker? = nil) {
        self.clock = clock
        let ticker = ticker ?? DisplayTicker()
        self.ticker = ticker
        ticker.tick = { [weak self] in self?.tick() }
    }

    func add(_ frames: [VoiceFrame]) {
        guard !frames.isEmpty else { return }
        playout.add(frames.map(Self.floored), at: clock())
        tick()
    }

    /// One display frame: what shows now, and whether another frame is needed.
    func tick() {
        let now = clock()
        let next = playout.signal(at: now)
        if next != signal { signal = next }
        if playout.moving(at: now) { ticker.start() } else { ticker.stop() }
    }

    func reset() {
        playout = VoicePlayout()
        ticker.stop()
        if signal != .silent { signal = .silent }
    }

    static func floored(_ frame: VoiceFrame) -> VoiceFrame {
        VoiceFrame(level: frame.level < quiet ? 0 : frame.level, bands: frame.bands.map { $0 < quiet ? 0 : $0 })
    }
}

/// Calls `tick` once per display frame while started.
@MainActor
protocol FrameTicker: AnyObject {
    var tick: (() -> Void)? { get set }
    func start()
    func stop()
}

/// The main display's frames (CADisplayLink), or 60 a second when there is no display.
@MainActor
final class DisplayTicker: NSObject, FrameTicker {
    var tick: (() -> Void)?
    private var link: CADisplayLink?
    private var timer: Timer?

    func start() {
        guard link == nil, timer == nil else { return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let link = screen.displayLink(target: self, selector: #selector(frame))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick?() }
            }
        }
    }

    func stop() {
        link?.invalidate(); link = nil
        timer?.invalidate(); timer = nil
    }

    @objc private func frame(_ link: CADisplayLink) { tick?() }
}
