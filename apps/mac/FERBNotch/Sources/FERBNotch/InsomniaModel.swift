import Foundation
import NotchCore

/// Insomnia mode in the notch and the menu bar (APP-980): the daemon's status as FERB.app shows it, the owner's start
/// (after the warning, InsomniaDialog.swift) and end. The cover itself is InsomniaCover.swift; the logic is NotchCore's
/// InsomniaController.
@MainActor
extension NotchModel {
    /// The notch's line shows while the mode is on (the daemon's line, with End), and while the owner's start waits
    /// for his OK to FERB's helper (APP-1162: Open Login Items… and End).
    var showsInsomniaLine: Bool { insomniaStatus?.on == true || insomniaWaiting }

    /// APP-1162: the owner asked for the mode and macOS waits for his OK to FERB's helper in Login Items.
    var insomniaWaiting: Bool { insomniaStatus.map { !$0.on && $0.waiting } ?? false }

    var insomniaLine: String {
        if insomniaWaiting { return InsomniaWords.waitingLine }
        let line = insomniaStatus?.line ?? ""
        return line.isEmpty ? InsomniaWords.workingLine : line
    }

    /// The notch offers Open Login Items… while the start waits, and while the mode runs plugged in with the helper
    /// still waiting for his OK (a closed Mac on battery needs it).
    var insomniaAsksOK: Bool {
        guard let status = insomniaStatus else { return false }
        return insomniaWaiting
            || (status.on && status.helper?.state == "requires_approval" && status.closedLid != "ready")
    }

    /// The notch's Open Login Items… (System Settings at Login Items).
    func openLoginItemsForInsomnia() { powerHelper?.openLoginItems() }

    /// A status from the daemon reached the controller.
    func insomniaChanged(_ status: InsomniaStatus) {
        let showed = showsInsomniaLine
        changeIfNeeded(\.insomniaStatus, status)
        if let powerHelper { Task { await powerHelper.modeChanged(status) } }   // a phone start registers it too
        // the end's words ("Welcome back. …") are the daemon's alert on every device (APP-1108); FERB.app adds none
        if showed != showsInsomniaLine { onBackgroundChange?(true) }
    }

    /// At each (re)connect: the mode as the daemon has it, so a restarted FERB.app raises its cover again. A daemon
    /// without insomnia mode answers an error: nothing shows.
    func refreshInsomnia() async {
        guard let reply = try? await rpc.call("insomnia.status", params: [:]) else { return }
        insomnia.apply(reply)
    }

    /// The warning's Keep it working. With the cover, FERB.app asks for the camera now (for the phone's Show me), when
    /// the owner is at the Mac and before the cover goes up, never at the moment of an alert.
    func startInsomnia(_ choice: InsomniaChoice) {
        Task {
            if choice.variant == .shield { await InsomniaCamera.askAccessIfNeeded() }
            do { try await insomnia.start(choice) } catch { showProblem(error, otherwise: FixWords.insomniaNotStarted) }
        }
    }

    /// The notch's End: while a task runs (the daemon's own count) it asks first, in the line's place (APP-1168: the Mac
    /// may sleep and the task stop); otherwise it ends at once.
    func askEndInsomnia() {
        if (insomnia.status?.working ?? 0) > 0 { askingFirst = .endInsomnia } else { endInsomnia() }
    }

    /// His answer to the notch's question (`askingFirst`): Keep leaves everything as it was; the act does it.
    func answerAsk(_ yes: Bool) {
        guard let ask = askingFirst else { return }
        askingFirst = nil
        guard yes else { return }
        switch ask {
        case .endTemporary: toggleTemporaryChat()
        case .endInsomnia: endInsomnia()
        }
    }

    /// The notch's End once answered, the menu bar's End keeping my Mac working.
    func endInsomnia() {
        insomniaEnding = true                  // End turns into "Ending" with the spinner (cards.insomnia)
        Task {
            defer { insomniaEnding = false }
            do { try await insomnia.end() } catch { showProblem(error, otherwise: FixWords.insomniaNotEnded) }
        }
    }
}
