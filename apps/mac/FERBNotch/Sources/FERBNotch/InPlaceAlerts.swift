import AppKit
import Combine
import NotchCore

/// The button an alert of FERB.app's own carries: its words and what it does (live state only).
struct AlertFix {
    let label: String
    let run: @MainActor () -> Void
}

/// The owner, 2026-12-04 ("not only, BUT also. so its in both places"): every problem Settings › In place finds is
/// also said once in the chat, as an alert with In place's own one button. It stays until he acts or puts it away
/// (APP-1109's alerts that need him); fixed, it leaves by itself, and it is said again only if it comes back. Nothing
/// is judged here: the problems are In place's, from what FERB last reported.
@MainActor
final class InPlaceAlerts {
    static let prefix = "inplace-"

    private let store: FERBWindowStore
    private let actions: FERBAppActions
    let models: SettingsModels
    private weak var notch: NotchModel?
    private let open: (SettingsTab, SettingsInside?) -> Void
    /// The problems said in the chat (by In place's id) and not yet fixed.
    private(set) var said = Set<String>()
    private var watching: [AnyCancellable] = []
    private var timer: Timer?
    private var lastRead = Date.distantPast

    init(store: FERBWindowStore, actions: FERBAppActions, models: SettingsModels, notch: NotchModel,
         open: @escaping (SettingsTab, SettingsInside?) -> Void) {
        self.store = store
        self.actions = actions
        self.models = models
        self.notch = notch
        self.open = open
    }

    /// Reads at launch, when FERB comes forward (at most once a minute) and every five minutes; any change to what In
    /// place reads is looked at again at once.
    func start() {
        watching = [
            models.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.recompute() } },
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
                .sink { [weak self] _ in Task { await self?.read() } },
        ]
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.read(force: true) }
        }
        Task { await read(force: true) }
    }

    func read(force: Bool = false) async {
        guard force || Date().timeIntervalSince(lastRead) > 60 else { return }
        lastRead = Date()
        actions.loginItems?.refresh()
        await models.readNotificationsNow()
        if let setup = actions.setup {
            await setup.refreshPermissions()
            await setup.refreshAI()
            await setup.refreshBrowsers()
        }
        await models.phone.load()
        recompute()
    }

    func recompute() {
        guard let notch else { return }
        // a Mac still in setup is taken through it by the tour, never by alerts
        guard actions.setup?.permissions?.setupDone == true else { return }
        let report = SettingsReport(store: store, actions: actions, models: models)
        // a phone asking to pair has its own alert already (PhoneAlerts)
        let problems = report.problems.filter { $0.id != "pairing" }
        let now = Set(problems.map(\.id))
        for id in said.subtracting(now) {              // fixed: its alert goes; it may be said again if it comes back
            said.remove(id)
            notch.takeBackOwnAlert(Self.prefix + id)
        }
        for problem in problems {
            let id = Self.prefix + problem.id
            let fix = AlertFix(label: problem.button) { [weak self] in
                guard let self else { return }
                problem.perform(actions: self.actions, open: self.open)
            }
            if said.contains(problem.id) {
                // still shown (not put away): the same alert says its newest words and does its newest fix
                guard notch.alerts.contains(where: { $0.id == id }) else { continue }
                notch.alertFixes[id] = fix
                notch.showOwnAlert(id: id, text: problem.title)
            } else {
                said.insert(problem.id)
                notch.alertFixes[id] = fix
                notch.showOwnAlert(id: id, text: problem.title)
            }
        }
    }
}

extension NotchModel {
    /// FERB.app's own alert taken back because what it said is no longer so (an In place problem fixed).
    func takeBackOwnAlert(_ id: String) {
        alertFixes[id] = nil
        guard alerts.contains(where: { $0.id == id }) else { return }
        changeAlerts { $0.removeAll { $0.id == id } }
        if alerts.count < 2 { alertsExpanded = false }
    }
}
