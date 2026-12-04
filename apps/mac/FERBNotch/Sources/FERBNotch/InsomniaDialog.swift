import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// Insomnia mode's warning on the Mac (APP-980): only the owner turns the mode on, after it. The same words as the
/// phone's sheet (InsomniaWords). FERB's own alert (setup.alerts): Cover the screen is the default choice, with the one Yes (APP-984) switched on under it;
/// Keep it working starts the mode with the owner's choice, Not now does nothing.
@MainActor
enum InsomniaDialog {
    /// Shows the warning and, on Keep it working, starts the mode through `model`. `helper`: the packaged app's root
    /// helper (APP-986), registered first when macOS doesn't list it; nil (a development build): the Mac sleeps with a
    /// closed lid on battery, as the line says.
    static func run(_ model: NotchModel, helper: PowerHelper?) {
        Task { @MainActor in
            let closedLid = await helper?.prepare() ?? .sleeps
            await model.refreshInsomnia()        // the daemon's lid line and the helper's problem, after that attempt
            show(model, helper: helper, closedLid: closedLid)
        }
    }

    private static func show(_ model: NotchModel, helper: PowerHelper?, closedLid: PowerHelperPlan.ClosedLid) {
        let minutes = model.insomniaStatus?.graceMinutes ?? InsomniaStatus.defaultGraceMinutes
        let form = Form()
        // APP-1165: the daemon's fix beside the lid line or the helper's problem (Open Login Items…)
        let fix = (model.insomniaStatus?.lidFix ?? model.insomniaStatus?.helper?.fix)
            .flatMap { $0.buttons(resends: false).first }
        let titles = buttons(closedLid, fix: fix?.label)
        let ranks: [ButtonRank] = [.primary, .regular, .quiet]
        let lid = lidText(InsomniaWords.lidLine(model.insomniaStatus, local: closedLid),
                          problem: model.insomniaStatus?.helper?.problem)
        // FERB's own alert (setup.alerts, Keep working while away), on this Space (APP-796)
        let picked = FerbAlert.show(InsomniaWords.title, message: InsomniaWords.lead,
                                    buttons: titles.enumerated().map { .init(title: $1, rank: ranks[min($0, 2)]) },
                                    width: 400,
                                    accessory: AnyView(Choices(form: form, lidLine: lid, ends: InsomniaWords.ends(minutes: minutes))))
        switch picked {
        case 0: model.startInsomnia(form.choice)
        case 2:                                                      // he turns it on, then turns the mode on again
            if let fix { model.perform(fix, key: "insomnia|warning", message: nil) } else { helper?.openLoginItems() }
        default: break
        }
    }

    /// Three paragraphs (cards.insomnia, Asking first): what it does; the closed lid's line (the daemon's `lid_line`)
    /// with the helper's problem when there is one; when it ends.
    static func informative(minutes: Int, lidLine: String, problem: String? = nil) -> String {
        InsomniaWords.lead + "\n\n" + lidText(lidLine, problem: problem) + "\n\n" + InsomniaWords.ends(minutes: minutes)
    }

    /// The closed lid's line with the helper's problem under it, the faint line after the options.
    static func lidText(_ lidLine: String, problem: String?) -> String {
        lidLine + (problem.map { "\n" + $0 } ?? "")
    }

    /// Keep it working (the default), Not now, and Open Login Items… while the helper waits for his switch, or the
    /// daemon's fix for the helper (`fix`, its label: APP-1165) whenever it offers one.
    static func buttons(_ closedLid: PowerHelperPlan.ClosedLid, fix: String? = nil) -> [String] {
        let third = fix ?? (closedLid == .needsApproval ? InsomniaWords.openLoginItems : nil)
        return [InsomniaWords.keepWorking, InsomniaWords.notNow] + (third.map { [$0] } ?? [])
    }

    /// The two choices and the switch under Cover the screen (setup.alerts, Keep working while away).
    @MainActor
    final class Form: ObservableObject {
        @Published var variant: InsomniaChoice.Variant = .shield
        /// The one Yes for apps under the cover (APP-984): on by default, shown only under Cover the screen.
        @Published var screenYes = true

        /// What the owner chose (and what `insomnia.start` is sent).
        var choice: InsomniaChoice { InsomniaChoice(variant: variant, screenYes: variant == .shield && screenYes) }

        /// Picks a choice as a click does (tests).
        func pick(_ variant: InsomniaChoice.Variant) { self.variant = variant }
    }

    /// The options as the lab draws them: a row per choice (a ring, its name and what it means; the chosen one lit and
    /// holding the switch), then the closed lid's line and when it ends, faint.
    struct Choices: View {
        @ObservedObject var form: Form
        let lidLine: String
        let ends: String

        var body: some View {
            VStack(alignment: .leading, spacing: Space.s) {
                option(.shield, InsomniaWords.coverChoice, InsomniaWords.coverDetail) {
                    HStack(spacing: Space.s) {
                        FerbSwitch(InsomniaWords.screenYes, isOn: $form.screenYes)
                        Text(InsomniaWords.screenYes).ink(.caption, .dim).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, Space.xs)
                }
                option(.locked, InsomniaWords.lockChoice, InsomniaWords.lockDetail) { EmptyView() }
                Text(lidLine).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true).padding(.top, Space.xs)
                Text(ends).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
        }

        private func option<Extra: View>(_ variant: InsomniaChoice.Variant, _ title: String, _ detail: String,
                                         @ViewBuilder extra: () -> Extra) -> some View {
            let chosen = form.variant == variant
            return HStack(alignment: .top, spacing: Space.s) {
                Circle().strokeBorder(chosen ? Lamp.blue : Tone.textFaint, lineWidth: chosen ? 4.5 : 1.3)
                    .frame(width: 14, height: 14).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).ink(.strong)
                    Text(detail).ink(.caption, .dim).fixedSize(horizontal: false, vertical: true)
                    if chosen { extra() }
                }
            }
            .padding(Space.s + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(chosen ? Tone.fill2 : Tone.fill0, in: Radius.shape(Radius.inner))
            .contentShape(Radius.shape(Radius.inner))
            .onTapGesture { withAnimation(Motion.panel) { form.pick(variant) } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        }
    }
}
