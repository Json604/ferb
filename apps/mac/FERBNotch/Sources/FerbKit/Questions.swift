import SwiftUI

// What a question is made of, shared by the Mac and both phones (PHN-855: every kind shows the same lines in the
// same order everywhere; PHN-739: a phone reads a question exactly as FERB.app's card). The words are the
// gateway's own (engine/fixtures/question-cards/cards.json); only the layout of the answers is each platform's.
//
// Two safety rules live here so every surface draws them the same way:
//   - A hard-to-undo question (money, sending as the owner to someone new, a terminal, deleting for good, account
//     security, certificate checks turned off, a value found only in outside content) is never answered by Return.
//     Esc is always the safe answer. A routine question answers its first choice with Return.
//   - The lock screen never shows the words of a money, deletion or account-security question (PHN-422), and every
//     answer but the plain No needs the phone unlocked first (PHN-854).

// MARK: - Who asks

/// The header the gateway sends by the question's structure (GATE-566), FERB's exact words.
public enum QuestionHead: Equatable {
    /// A confirmation before an action: “Check before FERB goes on”.
    case check
    /// Before trying an action again that may already have worked: “Check before FERB retries”.
    case retry
    /// A task's own typed question or choices: “Your task has a question”.
    case taskQuestion
    /// A check-in on a long task: “Your task needs a decision”.
    case decision
    /// A password or code for one page: “Private — only the page gets this”.
    case privatePage
    /// The Mac password for one approved command: “Private — only the command gets this”.
    case privateCommand
    /// Any other question: “FERB needs your answer”.
    case answer

    public var words: String {
        switch self {
        case .check: return "Check before FERB goes on"
        case .retry: return "Check before FERB retries"
        case .taskQuestion: return "Your task has a question"
        case .decision: return "Your task needs a decision"
        case .privatePage: return "Private — only the page gets this"
        case .privateCommand: return "Private — only the command gets this"
        case .answer: return "FERB needs your answer"
        }
    }

    /// A hidden input: typed only through the sealed field, never shown, never on a phone's lock screen.
    public var isPrivate: Bool { self == .privatePage || self == .privateCommand }
}

/// What a question is about, as far as the safety rules care. Code knows this from the question's structure
/// (its capability), never from its words.
public enum QuestionTopic: Equatable {
    case money, sending, terminal, deletion, accountSecurity, certificates
    /// Typing a value FERB found only in outside content (the sink rule).
    case outsideValue
    /// Opening a link that carries something of the owner's.
    case link
    /// Taking the owner's screen or keyboard (the foreground question).
    case screen
    case retry, checkIn
    /// A task's own question: typed words or one of its choices.
    case taskQuestion
    /// A password, a code, the Mac password.
    case secret
    /// The list of things to approve into memory (MEM-460).
    case review
    case other

    /// Hard to undo: Return never answers it, and the 30-minute “don't ask” never covers it (GATE-207, GATE-585).
    public var hardToUndo: Bool {
        switch self {
        case .money, .sending, .terminal, .deletion, .accountSecurity, .certificates, .outsideValue: return true
        default: return false
        }
    }

    /// The lock screen never shows this question's words (PHN-422).
    public var wordsHiddenWhenLocked: Bool {
        switch self {
        case .money, .deletion, .accountSecurity: return true
        default: return self == .secret
        }
    }
}

/// The typed box under a question, if it has one.
public enum QuestionField: Equatable {
    case none
    /// A task's typed question: “Or type your answer…”, with Skip when there are no choices.
    case answer
    /// A confirmation: “Or tell FERB what to do instead…”; the words steer the task and set the question aside.
    case correction
    /// A hidden input: its label, its decline and its send, in the gateway's words.
    case secret(label: String, decline: String, send: String)

    public var hint: String? {
        switch self {
        case .none: return nil
        case .answer: return "Or type your answer…"
        case .correction: return "Or tell FERB what to do instead…"
        case .secret(let label, _, _): return label
        }
    }
}

// MARK: - The question

/// One question, line by line, in the order every surface shows them (PHN-855): header, the task's title, “from the
/// task”, the question (its basis behind an info icon), the task's reason, the payment page, the detail, the exact
/// thing, the evidence, the answers, the note, the field.
public struct Question: Equatable {
    public var head: QuestionHead
    public var topic: QuestionTopic
    /// The task's short title. On the Mac the slip above carries it, so the dock leaves it out.
    public var context: String?
    /// The “from the task” tag: the task asks this itself (GATE-225).
    public var fromTask: Bool
    /// The one question, in plain words.
    public var question: String
    /// Code's line on why FERB counts a value as the owner's, behind the info icon by the question (GATE-635).
    public var basis: String?
    /// The task's reason, said as the task said it. Shown as “The task's reason: …” (“The task's note: …” on a
    /// retry), right under the question (GATE-635).
    public var reason: String?
    /// FERB's own line on what a Yes does and why FERB asks (GATE-513).
    public var detail: String?
    /// The exact thing approved, to the letter: a command, an address, an amount, a path (GATE-513).
    public var exact: String?
    /// A payment's page: nil for none, "" when it was captured, else why it couldn't be (GATE-579).
    public var picture: String?
    /// “App-use evidence”, behind a disclosure: what FERB tried before asking for the screen.
    public var evidence: [String]
    /// The answers, the likely one first; for two, the second is the safe one.
    public var options: [String]
    /// What a Yes covers, under the answers (GATE-566, GATE-585).
    public var note: String?
    public var field: QuestionField

    public init(head: QuestionHead = .answer, topic: QuestionTopic = .other, context: String? = nil, fromTask: Bool = false,
                question: String, basis: String? = nil, reason: String? = nil, detail: String? = nil, exact: String? = nil,
                picture: String? = nil, evidence: [String] = [], options: [String] = ["Yes", "No"], note: String? = nil,
                field: QuestionField = .correction) {
        self.head = head
        self.topic = topic
        self.context = context
        self.fromTask = fromTask
        self.question = question
        self.basis = basis
        self.reason = reason
        self.detail = detail
        self.exact = exact
        self.picture = picture
        self.evidence = evidence
        self.options = options
        self.note = note
        self.field = field
    }

    /// The reason as its line says it.
    public var reasonLine: String? {
        reason.map { (topic == .retry ? "The task’s note: " : "The task’s reason: ") + $0 }
    }

    public var hardToUndo: Bool { topic.hardToUndo }

    /// The safe answer: the decline of a two-answer question; nil when there is no single safe choice.
    public var safeIndex: Int? { options.count == 2 ? 1 : nil }

    /// The key written quietly inside answer `index` on the Mac, or nil for none. Esc always gives the safe answer.
    /// Return gives the first answer only on a routine question; on a hard-to-undo one Return does nothing, so a
    /// Return meant for another window can never pay, send, run or delete. From three answers a digit picks one,
    /// except on a hard-to-undo question.
    public func key(for index: Int) -> String? {
        if index == safeIndex { return "esc" }
        if hardToUndo { return nil }
        if options.count == 2 { return index == 0 ? "↩" : nil }
        return options.count >= 3 ? "\(index + 1)" : (index == 0 ? "↩" : nil)
    }

    /// A phone's answer needs the phone unlocked first: every answer but the plain No (PHN-854).
    public func needsUnlock(_ index: Int) -> Bool { index != safeIndex }

    /// The lines in order, as one shared list (PHN-855): each line's role and its words.
    public var lines: [(role: String, text: String)] {
        var out: [(String, String)] = [("header", head.words)]
        if let context { out.append(("context", context)) }
        if fromTask { out.append(("from_task", "from the task")) }
        out.append(("question", question))
        if let basis { out.append(("basis", basis)) }
        if let reasonLine { out.append(("why", reasonLine)) }
        if let picture { out.append(("picture", picture)) }
        if let detail { out.append(("detail", detail)) }
        if let exact { out.append(("exact", exact)) }
        if !evidence.isEmpty { out.append(("evidence", evidence.joined(separator: "\n"))) }
        if !head.isPrivate {
            out += options.map { ("option", $0) }
            if let note { out.append(("note", note)) }
        }
        switch field {
        case .none: break
        case .answer:
            out.append(("field", "Or type your answer…"))
            if options.isEmpty { out.append(("decline", "Skip")) }
            out.append(("send", "Send"))
        case .correction:
            out.append(("field", "Or tell FERB what to do instead…"))
            out.append(("send", "Send"))
        case .secret(let label, let decline, let send):
            out += [("field", label), ("decline", decline), ("send", send)]
        }
        return out
    }
}

// MARK: - Every kind, in the lab's world

/// One of each kind the gateway asks (the fixture's twelve and the memory review), in FERB's sentences, set in the
/// lab's small world (the table at Lantern Kitchen, the electricity bill, Sam and Maya). Every surface draws these.
public enum Questions {
    public static let secret = Question(head: .privatePage, topic: .secret, context: "Check in for Lisbon",
        question: "airline.example: type your password or answer",
        reason: "Sign in to check you in for Friday’s flight.",
        detail: "The page asks: “Password”. FERB types it into that page once and doesn’t keep it. It never reaches the service FERB thinks with.",
        options: [], field: .secret(label: "Type it here", decline: "Don’t fill in", send: "Fill in"))

    public static let code = Question(head: .privatePage, topic: .secret, context: "Pay the electricity bill",
        question: "northgrid.example asks for a login code",
        reason: "The site sent a code to finish signing in.",
        detail: "The page asks for “Enter the 6-digit code”. Type the code the site sent you (by email or text). FERB enters it on that page once and doesn’t keep it; it never reaches the service FERB thinks with.",
        options: [], field: .secret(label: "Code", decline: "Don’t enter", send: "Enter code"))

    public static let admin = Question(head: .privateCommand, topic: .secret, context: "Update Figma",
        question: "Your Mac password, for the admin command",
        detail: "macOS needs it to run the one command you just allowed as administrator. It goes only to that command and isn’t saved; it never reaches the service FERB thinks with.",
        exact: "softwareupdate --install --all",
        options: [], field: .secret(label: "Mac password", decline: "Cancel", send: "Run command"))

    public static let ask = Question(head: .taskQuestion, topic: .taskQuestion, context: "A table for Thursday", fromTask: true,
        question: "Anything Lantern Kitchen should know?", options: [], field: .answer)

    public static let choices = Question(head: .taskQuestion, topic: .taskQuestion, context: "A table for Thursday", fromTask: true,
        question: "Three places have a table. Which one?",
        options: ["Lantern Kitchen · 8:00", "The Harbour Room · 8:30", "Old Mill · 7:45"], field: .answer)

    public static let sink = Question(head: .check, topic: .outsideValue, context: "Tell Sam about Thursday",
        question: "Type this email address on mail.example?",
        reason: "Add Sam as the main recipient.",
        detail: "FERB found it only in outside content (the web page on mail.example), not in your words, your answers or your own files.",
        exact: "sam.r@studio-mail.example", options: ["Type it", "Don’t type it"])

    public static let link = Question(head: .check, topic: .link, context: "Start the venue notes",
        question: "Open docs.example? The link includes “ceae41”",
        basis: "FERB treats “ceae41” as yours because it read it in your signed-in mail.example page.",
        reason: "Open the notes template from Maya’s email so I can start the draft.",
        detail: "Opening this link shows it to docs.example. Yes also lets FERB open docs.example in later tasks.",
        exact: "https://docs.example/templates/ceae41", options: ["Open it", "Don’t open"])

    public static let money = Question(head: .check, topic: .money, context: "Pay the electricity bill",
        question: "Pay $84.20 to Northgrid Energy?",
        detail: "Money leaves your account. Yes covers only this payment.",
        exact: "$84.20 → northgrid.example", picture: "", options: ["Pay $84.20", "Don’t pay"])

    public static let terminal = Question(head: .check, topic: .terminal, context: "Update Figma",
        question: "Run this command in Terminal?",
        detail: "FERB types it into Terminal and presses Return.",
        exact: "brew upgrade --cask figma", options: ["Run it", "Don’t run"],
        note: "Your Yes covers Terminal for the rest of this task.")

    public static let retry = Question(head: .retry, topic: .retry, context: "Send the invoice",
        question: "Try sending again?",
        reason: "I found no sent copy; try again?",
        detail: "FERB lost track of the last try, so it may already have worked; trying again could do it twice.",
        options: ["Try again", "Don’t retry"])

    public static let checkIn = Question(head: .decision, topic: .checkIn, context: "A table for Thursday",
        question: "I’ve tried 5 times and haven’t got this done yet: A table for Thursday. Keep going?",
        options: ["Yes", "No"], field: .none)

    public static let evidence = Question(head: .check, topic: .screen, context: "Write the shopping list",
        question: "Use your screen to type in Notes?",
        detail: "Notes takes typing only while it is in front, so FERB needs your screen for this step.",
        evidence: ["Typing into Notes in the background changed nothing.", "Notes’ window is behind Safari."],
        options: ["Use the screen", "Don’t"])
}

// MARK: - Its parts, on the Mac

/// A key's name, said quietly inside the button it presses.
public struct KeyHint: View {
    public var key: String
    public var onIvory: Bool
    public init(_ key: String, onIvory: Bool = false) {
        self.key = key
        self.onIvory = onIvory
    }
    public var body: some View {
        Text(key)
            .font(.system(size: Ink.caption.size, weight: .medium, design: .rounded))
            .foregroundStyle(onIvory ? Tone.ink0.opacity(0.42) : Tone.textFaint)
            .accessibilityHidden(true)
    }
}

/// The question in plain words; with a basis, the info icon after it that shows the basis under the pointer or
/// on a click (GATE-635). `basisShown` draws it open, for a still picture.
public struct QuestionWords: View {
    public var question: String
    public var basis: String?
    public var basisShown: Bool
    @State private var hovered = false

    public init(_ question: String, basis: String? = nil, basisShown: Bool = false) {
        self.question = question
        self.basis = basis
        self.basisShown = basisShown
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(question).ink(.strong).fixedSize(horizontal: false, vertical: true)
                if basis != nil {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(basisShown || hovered ? Tone.text : Tone.textFaint)
                        .ferbHover(pointing: true) { hovered = $0 }
                        .accessibilityLabel("Why FERB counts this as yours")
                }
            }
            if let basis, basisShown || hovered {
                Text(basis).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.s).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Tone.floating, in: Radius.shape(Radius.inner))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                    .transition(.arrive)
            }
        }
        .animation(Motion.enter, value: hovered)
    }
}

/// “App-use evidence”: what FERB tried before it asks for the screen, folded until opened.
public struct EvidenceFold: View {
    public var lines: [String]
    public var open: Bool
    public init(_ lines: [String], open: Bool = false) {
        self.lines = lines
        self.open = open
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text("App-use evidence").ink(.caption, weight: .medium, .dim)
            }
            .contentShape(Rectangle())
            .pointingHand()
            if open {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines, id: \.self) { Text($0).ink(.caption, .dim).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(.leading, 12)
                .transition(.arrive)
            }
        }
        .animation(Motion.move, value: open)
    }
}

/// Every line of a question above its answers, in the shared order: “from the task”, the question with its basis,
/// the task's reason, the payment page's problem, the detail, the exact thing, the evidence. The header and the
/// answers are the surface's own.
public struct QuestionBody<Picture: View>: View {
    public var question: Question
    public var basisShown: Bool
    public var evidenceOpen: Bool
    @ViewBuilder public var picture: Picture

    public init(_ question: Question, basisShown: Bool = false, evidenceOpen: Bool = false,
                @ViewBuilder picture: () -> Picture = { EmptyView() }) {
        self.question = question
        self.basisShown = basisShown
        self.evidenceOpen = evidenceOpen
        self.picture = picture()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if question.fromTask { Tag("from the task") }
            QuestionWords(question.question, basis: question.basis, basisShown: basisShown)
            if let reason = question.reasonLine {
                Text(reason).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = question.picture {
                if problem.isEmpty { picture } else { Text(problem).ink(.note, .faint).fixedSize(horizontal: false, vertical: true) }
            }
            if let detail = question.detail {
                Text(detail).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
            }
            if let exact = question.exact { CodeBox(exact) }
            if !question.evidence.isEmpty { EvidenceFold(question.evidence, open: evidenceOpen) }
        }
    }
}

/// The line under the answers that says what a Yes covers (GATE-566; a terminal's, GATE-585).
public struct AnswerNote: View {
    public var words: String
    public init(_ words: String) { self.words = words }
    public var body: some View {
        Text(words).ink(.caption, .dim).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - A payment page

/// A small picture of the page FERB is about to press Pay on. Opens larger on a click.
public struct PageThumb: View {
    public var amount: String
    public var large: Bool
    public init(amount: String, large: Bool = false) {
        self.amount = amount
        self.large = large
    }

    public var body: some View {
        // Drawn once at 100 by 76 and scaled, so the larger picture is the same page.
        let scale: CGFloat = large ? 2.8 : 1
        page
            .frame(width: 100, height: 76, alignment: .top)
            .background(Color(hex: 0xFAFAFC))
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: 100 * scale, height: 76 * scale, alignment: .topLeading)
            .clipShape(Radius.shape(large ? Radius.chip + 2 : Radius.chip))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 16, height: 16).background(.black.opacity(0.55), in: Circle()).padding(4)
            }
            .help(large ? "Smaller" : "See the page larger")
            .accessibilityLabel("The payment page")
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Favicon("northgrid.example", size: 7)
                Rectangle().fill(.black.opacity(0.55)).frame(width: 34, height: 3)
            }
            .padding(.horizontal, 6).frame(height: 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0xEDEEF2))
            VStack(alignment: .leading, spacing: 4) {
                Rectangle().fill(.black.opacity(0.18)).frame(width: 46, height: 3)
                Rectangle().fill(.black.opacity(0.12)).frame(width: 60, height: 3)
                HStack(spacing: 0) {
                    Text("Total").font(.system(size: 6)).foregroundStyle(.black.opacity(0.5))
                    Spacer(minLength: 0)
                    Text(amount).font(.system(size: 9, weight: .bold)).foregroundStyle(.black.opacity(0.85))
                }
                .padding(.top, 2)
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color(hex: 0x1D1D1F)).frame(height: 13)
                    .overlay(Text("Pay now").font(.system(size: 6, weight: .semibold)).foregroundStyle(.white))
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Lamp.amber, lineWidth: 1.2).padding(-2.5))
            }
            .padding(6)
        }
    }
}

// MARK: - A confirmation over a window

/// A question over the window, asked before something that can’t be undone (forgetting for good, deleting): its
/// title, what exactly goes, Cancel and the act. The act is red and has no Return; Esc is Cancel (`Question.key`).
/// The window behind dims while it waits.
public struct ConfirmSheet: View {
    public let title: String
    public let message: String
    public let confirm: String
    public var destructive: Bool
    /// Where the sheet sits in the window: from its top, and from its leading edge (the page beside the sidebar).
    public var top: CGFloat
    public var leading: CGFloat

    public init(title: String, message: String, confirm: String, destructive: Bool = true, top: CGFloat = 150, leading: CGFloat = 224) {
        self.title = title
        self.message = message
        self.confirm = confirm
        self.destructive = destructive
        self.top = top
        self.leading = leading
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.32).clipShape(Radius.shape(Radius.window))
            VStack(alignment: .leading, spacing: Space.m) {
                FerbMark(size: 40, mood: .ready)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(title).ink(.heading).fixedSize(horizontal: false, vertical: true)
                    Text(message).ink(.note, .dim).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: Space.s) {
                    Spacer(minLength: 0)
                    Button {} label: { HStack(spacing: 6) { Text("Cancel"); KeyHint("esc") } }.buttonStyle(.ferb(.regular))
                    Button(confirm) {}.buttonStyle(.ferb(destructive ? .destructive : .primary))
                }
                .padding(.top, Space.xs)
            }
            .padding(Space.l)
            .frame(width: 380, alignment: .leading)
            .background(Tone.floating, in: Radius.shape(Radius.surface))
            .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
            .padding(.top, top)
            .padding(.leading, leading)
            .transition(.arrive)
        }
        .environment(\.colorScheme, .dark)
    }
}
