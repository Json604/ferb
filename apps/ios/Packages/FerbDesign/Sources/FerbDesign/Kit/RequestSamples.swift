import SwiftUI

// The redesign's request on the phone with the lab's own invented words (re.phone.request, re.phone.parts,
// phonechat.question.private), for the gallery's sample screens and the comparison pictures. Every piece is the kit's;
// nothing here is drawn only for samples. The question's lines are in the one order both phones use (header · task,
// question, why, the exact thing, Yes first, the unlock line under the answers).

public enum RequestSamples {
    public static let ask = "Find a table for four on Thursday at 8, near the office, and book it."
    public static let sites = ["lanternkitchen.example", "tablemap.example", "cityeats.example", "reviews.example"]

    /// A chat page as the app lays it out: the bar, the conversation at its foot, then the foot (the composer).
    public static func chat<Rows: View, Foot: View>(waiting: Bool = false, @ViewBuilder rows: () -> Rows, @ViewBuilder foot: () -> Foot) -> some View {
        VStack(spacing: 0) {
            TopBar(chosen: .chat, waiting: waiting ? .tasks : nil, onTab: { _ in }, onProfile: {},
                   temporary: TemporaryToggle(on: false, label: "Temporary chat") {})
            Spacer(minLength: 40)
            VStack(spacing: 12) { rows() }.padding(.horizontal, 16).padding(.bottom, 12)
            VStack(spacing: 8) { foot() }.padding(.horizontal, 16).padding(.bottom, PhoneInsets.lab.bottom + 8)
        }
    }

    public static func slip(_ title: String, _ state: SlipState, parts: [PlanPart] = [], sites: [String] = [], picture: Bool = false,
                            outcome: AnyView? = nil, foot: [String] = []) -> some View {
        let done = parts.filter { $0.kind == .done }.count
        let notDone: (Int, Int)? = state == .done && !parts.isEmpty && done < parts.count ? (done, parts.count) : nil
        return PhoneSlip(title, state: state, hasParts: !parts.isEmpty, partsNotDone: notDone, hasFoot: !sites.isEmpty || !foot.isEmpty) {
            if picture { LiveCircle(stand: 30) }
        } parts: {
            PhonePartsList(parts: parts, cooled: { if case .paused = state { return true } else { return false } }(),
                           watching: parts.map { $0.kind == .running }, pictures: parts.map { _ in nil })
        } outcome: {
            if let outcome { outcome }
        } foot: {
            if !sites.isEmpty { SlipSites(sites: sites) }
            Spacer(minLength: 0)
            ForEach(foot, id: \.self) { Text($0).phone(.note, $0.hasPrefix("Delivered") ? PhoneTone.amber : PhoneTone.onFerbDim) }
        }
    }

    /// The card hold's lines, in the order both phones draw a question (the dock's and Home's card).
    @ViewBuilder public static func holdLines(phase: ActionPhase = .idle) -> some View {
        AskHeader("Check before FERB goes on", context: "A table for Thursday")
        Text("Hold the table with your Everyday card?").phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
        Text("Nothing is charged unless you don’t turn up. Yes covers only this booking.").phone(.note, CardTint.asking.phoneInkDim)
            .fixedSize(horizontal: false, vertical: true)
        ExactBox("Lantern Kitchen · Thu 10 Dec, 8 PM · Everyday card")
        HStack(spacing: 8) {
            VerbPill("Hold it", symbol: "faceid", look: .main, phase: phase, grows: true).layoutPriority(phase == .idle ? 0 : 1)
            VerbPill("Find another place", look: .wash, grows: phase != .idle).opacity(phase == .idle ? 1 : 0.45)
        }
        .padding(.top, 4)
        Text("Yes asks for Face ID.").phone(.caption, CardTint.asking.phoneInkDim)
    }

    /// The question docked on the composer (re.phone.request · Needs you).
    public static func question(phase: ActionPhase = .idle) -> some View {
        AskDock {
            holdLines(phase: phase)
        } field: {
            PhoneComposer(placeholder: "Or tell FERB what to do instead…", attach: false, docked: true)
        }
    }

    /// A login code on the composer (phonechat.question.private · Code): the boxes, the card's own keypad, the private line.
    public static func codeQuestion(filled: Int = 4) -> some View {
        AskDock {
            AskHeader("Private input needed", context: "Check my course assignments")
            Text("otp.example.com asks for a login code").phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
            Text("The 6-digit code the site just sent to your phone.").phone(.note, CardTint.asking.phoneInkDim)
            SecretCodeBoxes(filled: filled)
            SecretKeypad(bottomInset: 0)
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lock.fill")
                Text("Private: it goes straight to your Mac and is not kept on this phone.")
            }
            .phone(.caption, CardTint.asking.phoneInkDim)
            HStack(spacing: 8) {
                VerbPill("Fill in", look: .main, grows: true)
                VerbPill("Don’t fill in", look: .wash)
            }
        } field: {
            PhoneComposer(placeholder: "Or tell FERB what to do instead…", attach: false, docked: true)
        }
    }

    /// The request at work (re.phone.request · Working).
    public static var working: some View {
        chat {
            OwnerBubble(ask)
            slip("A table for Thursday", .working(done: 1, total: 4, line: "Comparing three places near the office"),
                 sites: Array(sites.prefix(3)), picture: true)
        } foot: {
            PhoneComposer(placeholder: "Ask anything…", onStop: {})
        }
    }

    /// The request waiting for him, its question on the composer (re.phone.request · Needs you).
    public static func needsYou(phase: ActionPhase = .idle) -> some View {
        chat(waiting: true) {
            OwnerBubble(ask)
            slip("A table for Thursday", .asks("Lantern Kitchen needs a card to hold the table."), sites: sites)
        } foot: {
            question(phase: phase)
        }
    }

    /// A private code asked for (phonechat.question.private · Code).
    public static var privateCode: some View {
        chat(waiting: true) {
            OwnerBubble("Check my course assignments")
        } foot: {
            codeQuestion()
        }
    }
}
