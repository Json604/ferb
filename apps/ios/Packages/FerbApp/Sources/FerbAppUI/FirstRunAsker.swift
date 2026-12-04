import AVFoundation
import FerbDesign
import FerbAppModel
import Observation
import Speech
import SwiftUI
import UserNotifications

/// The first run's asks on iPhone (owner kb PHN-635; PHN-636..639; Android's rememberFirstRun): Continue brings iOS's
/// own questions one after another; each answer, yes or no, is kept so it is never asked again; the location's Yes
/// turns on sharing the city (what he is granting). When-in-use only; the exact spot is still asked per task
/// (GATE-613). An ask iOS already decided is never on the page (iOS would not ask again anyway). The page never waits
/// on an answer iOS doesn't give (some simulators never gave one, journal 358): notifications' settings answer is
/// waited for at most `answerWait`, and until it comes notifications count as not decided yet. One of iOS's questions
/// is waited for however long he takes over its prompt, but the buttons wait only `answerWait`: then both work again.
/// Not now skips; Continue, which he can press only with nothing of iOS's over FERB, means iOS isn't asking: it opens
/// FERB's page in iOS's Settings, where he decides. An answer that comes later still lands.
@MainActor
@Observable
final class FirstRunAsker {
    /// What the asker needs from iOS (the tests give their own).
    struct System {
        /// Whether notifications are still undecided (iOS's settings answer).
        var notificationsNotAsked: @MainActor () async -> Bool
        /// iOS's own question for an ask: true when allowed.
        var ask: @MainActor (FirstRun.Ask) async -> Bool
        /// FERB's page in iOS's Settings.
        var openSettings: @MainActor () -> Void

        static func live(_ sensors: Sensors) -> System {
            System(
                notificationsNotAsked: { await NotificationPoster.notAsked() },
                ask: { a in
                    switch a {
                    case .notifications: return await NotificationPoster.ask()
                    case .location:
                        return await withCheckedContinuation { c in sensors.ask { c.resume(returning: $0) } }
                    case .camera: return await CameraAccess.ask()
                    case .microphone: return await AppleSpeech.ask()
                    }
                },
                openSettings: {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                })
        }
    }

    private(set) var pending: [FirstRun.Ask] = []
    /// Each ask while Continue brings iOS's questions (the redesign's phone.firstrun): asking, then allowed or refused.
    private(set) var states: [FirstRun.Ask: AskState] = [:]
    /// The buttons wait (the page's working state): from Continue, and from each of iOS's questions until it answers
    /// or `answerWait` has passed.
    private(set) var asking = false
    /// Continue's questions are under way; the page keeps its rows until they end.
    private(set) var running = false
    /// The last ask was answered: Continue says "All set" with its tick for a moment before the page rises away.
    private(set) var allSet = false
    @ObservationIgnored private let prefs: Prefs
    @ObservationIgnored private let sensors: Sensors
    @ObservationIgnored private let system: System
    /// The profile sheet reads the city switch again (set by the shell once its model exists).
    @ObservationIgnored var refreshProfile: () -> Void = {}
    /// iOS's answer about notifications: nil until one comes (not decided yet: on the page); a late one still lands.
    @ObservationIgnored private var notificationsDecided: Bool?
    /// How long the buttons wait for iOS (its settings answer comes in milliseconds, a question's as he answers it).
    @ObservationIgnored var answerWait: Duration = .seconds(1)
    /// How long "All set" shows before the page rises away (tests: zero, TEST-508).
    @ObservationIgnored var allSetPause: Duration = .milliseconds(400)
    /// iOS's questions not answered yet, one per ask (never asked twice); each answer is kept whenever it comes.
    @ObservationIgnored private var questions: [FirstRun.Ask: Task<Bool, Never>] = [:]
    /// Continue's run under way; a stop starts the count again, so a run waiting on iOS ends when it wakes.
    @ObservationIgnored private var runID = 0

    init(prefs: Prefs, sensors: Sensors, system: System? = nil) {
        self.prefs = prefs
        self.sensors = sensors
        self.system = system ?? .live(sensors)
    }

    private var run: FirstRun {
        FirstRun(decided: { [unowned self] in decided($0) }, asked: { [prefs] in prefs.firstRunAsked },
                 record: { [prefs] in prefs.firstRunAsked = $0 })
    }

    private func decided(_ a: FirstRun.Ask) -> Bool {
        switch a {
        case .notifications: notificationsDecided ?? false
        case .location: sensors.authorization != .notDetermined
        case .camera: CameraAccess.now != .notAsked
        case .microphone:
            AVAudioApplication.shared.recordPermission != .undetermined && SFSpeechRecognizer.authorizationStatus() != .notDetermined
        }
    }

    /// Reads what iOS has decided, then what the page asks for. Notifications' answer is asynchronous: this waits for
    /// it or `answerWait`, whichever comes first; an answer that comes after still lands.
    func refresh() async {
        let system = system
        var waiting: Task<Void, Never>?
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let once = Once(c)
            Task { [weak self] in
                let decided = !(await system.notificationsNotAsked())
                self?.notificationsDecided = decided
                self?.showWhatIsLeft()
                once.resume()
            }
            waiting = Task { [answerWait] in
                try? await Task.sleep(for: answerWait)
                once.resume()
            }
        }
        waiting?.cancel()
        showWhatIsLeft()
    }

    private func showWhatIsLeft() {
        if !running { pending = Self.skippedForUITests ? [] : run.pending() }
    }

    /// The UI tests about other pages start past the first run (`-FERBUITestFirstRunDone YES`; Debug, simulator only).
    private static var skippedForUITests: Bool {
        #if DEBUG && targetEnvironment(simulator)
        UserDefaults.standard.bool(forKey: "FERBUITestFirstRunDone")
        #else
        false
        #endif
    }

    /// Continue: iOS's questions, one after another. Pressed again while one is still open (iOS's prompt would be over
    /// FERB, so iOS isn't asking): FERB's page in iOS's Settings, where he decides; everything is kept as asked.
    func start() {
        guard !asking else { return }
        if running {
            AppLog.i("first run: iOS gave no answer; Settings")
            stop()
            run.notNow()
            pending = []
            system.openSettings()
            return
        }
        running = true
        asking = true
        runID += 1
        let me = runID
        Task {
            for a in run.pending() {
                guard runID == me else { return }
                states[a] = .asking
                asking = true
                let question = question(a)
                let buttons = Task { [answerWait] in
                    try? await Task.sleep(for: answerWait)
                    if !Task.isCancelled && runID == me { asking = false }   // both buttons work while it stays open
                }
                let granted = await question.value
                buttons.cancel()
                guard runID == me else { return }
                states[a] = granted ? .allowed : .refused
            }
            allSet = true
            if allSetPause > .zero { try? await Task.sleep(for: allSetPause) }
            allSet = false
            guard runID == me else { return }
            running = false
            asking = false
            states = [:]
            showWhatIsLeft()
        }
    }

    /// The ask iOS is asking now (its row shows the spinner).
    var current: FirstRun.Ask? { states.first { $0.value == .asking }?.key }

    /// Not now: passed over; each feature explains itself when it is used.
    func notNow() {
        stop()
        run.notNow()
        pending = []
    }

    /// Ends Continue's run; a question still open stays with iOS and its answer still lands.
    private func stop() {
        runID += 1
        running = false
        asking = false
        states = [:]
    }

    /// iOS's question for an ask: the one still open, or a new one. Its answer is kept whenever it comes.
    private func question(_ a: FirstRun.Ask) -> Task<Bool, Never> {
        if let open = questions[a] { return open }
        let q = Task { [system] in
            let granted = await system.ask(a)
            questions[a] = nil
            answered(a, granted)
            return granted
        }
        questions[a] = q
        return q
    }

    /// iOS answered one of its questions, in time or late: kept so it is never asked again.
    private func answered(_ a: FirstRun.Ask, _ granted: Bool) {
        run.answered(a)
        if a == .location && granted {
            prefs.shareCity = true
            sensors.cityStateChanged()
            refreshProfile()
        }
        showWhatIsLeft()
    }
}

/// A continuation resumed once, by whichever comes first.
@MainActor
private final class Once {
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
