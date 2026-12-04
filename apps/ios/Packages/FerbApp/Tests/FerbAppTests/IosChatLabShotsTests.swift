#if canImport(UIKit)
@testable import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppUI

/// The iPhone's real views in the states the owner's redesign lab draws (kb APP-1192, T-1373), written as
/// `<screen-id>--<state>.png` into the folder `FERB_LAB_SHOTS` names, to lie beside the lab's own pictures. Not a check:
/// it runs only when the folder is given, and compares nothing.
@MainActor
final class IosChatLabShotsTests: XCTestCase {
    private var folder: URL?
    private var rig: Rig!

    override func setUp() async throws {
        folder = ProcessInfo.processInfo.environment["FERB_LAB_SHOTS"].map { URL(fileURLWithPath: $0) }
        rig = Rig()
    }

    override func tearDown() async throws { rig.tearDown() }

    private func write<V: View>(_ name: String, hour: Double = 12.5, @ViewBuilder _ view: () -> V) {
        guard let folder else { return }
        let content = PhoneScreen(moment: .lab(hour), glide: false) { view() }
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(PhoneInsets.labSize)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    /// A question docked on the chat's composer, as the chat draws it.
    private func docked(_ m: AppModel, _ q: Question, ask: String) -> some View {
        RequestSamples.chat(waiting: true) {
            OwnerBubble(ask)
        } foot: {
            AskDock {
                QuestionCard(model: m, approvalId: q.approvalId, title: q.title, reason: nil, count: nil)
                    .environment(\.questions, [q])
            } field: {
                PhoneComposer(placeholder: QuestionCard.fieldHint(q) ?? L.s("question_instead"), attach: false, docked: true)
            }
        }
    }

    /// A page with one of the app's sheets over it, as the lab draws its sheet states.
    private func writeSheet<P: View, S: View>(_ name: String, hour: Double = 12.5, @ViewBuilder page: () -> P, @ViewBuilder sheet: () -> S) {
        guard let folder else { return }
        let content = PhoneScreen(moment: .lab(hour), glide: false, sheet: sheet, page: page)
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(PhoneInsets.labSize)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    /// Memory on the phone (re.phone.memory, IC-G35, IC-G36): his kept words marked with the capsule and its Undo, the
    /// memory named under the answer that used it, its sheet and Forget's question; and a request that picks one up.
    func testMemory() async throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        func row(_ r: ChatRow) -> some View { ChatRowView(model: m, row: r, today: 0, olderLoading: false) }
        let brief = "Here\u{2019}s this morning\u{2019}s brief: the supplier call moved to 11, two decisions are waiting on you, and Sam\u{2019}s venue answer is in."
        let said = "Good, but keep morning briefs short, with decisions first."
        let kept = KeptMark(words: "keep morning briefs short, with decisions first.", note: nil, undo: .memory("m-1"))
        func marked() -> some View {
            chat {
                FerbBubble(brief)
                row(.owner(key: "m1", text: said, files: [], note: nil, kept: kept))
                FerbBubble("Will do.")
            }
        }
        write("re.phone.memory--marked") { marked() }
        write("re.phone.memory--in-ferb\u{2019}s-words") {
            chat {
                FerbBubble(brief)
                row(.owner(key: "m2", text: "That was too long. Three lines at most, and start with what I have to decide.", files: [], note: nil,
                           kept: KeptMark(words: "Three lines at most, and start with what I have to decide.", note: "briefs short, decisions first",
                                          undo: .memory("m-2"))))
                FerbBubble("Will do.")
            }
        }
        await m.undo(.memory("m-1")).value
        write("re.phone.memory--undone") { marked() }
        let used = UsedShown(id: "m-office", words: "keep morning briefs short, with decisions first", keptAt: Date().addingTimeInterval(-86400 * 4))
        var ui = AnswerUi(bubble: true, blocks: Present.richNow("Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier.\n\nNothing else needs you."),
                          copy: "", note: nil, lines: [], details: [], sites: [], above: [], below: [], pages: [], files: [], statusWords: nil)
        ui.used = [used]
        func usedPage() -> some View {
            chat {
                row(.owner(key: "u1", text: "Morning brief", files: [], note: nil))
                row(.answer(key: "u1:answer", ui: ui))
            }
        }
        write("re.phone.memory--used") { usedPage() }
        writeSheet("re.phone.memory--changing-it", page: { usedPage() }) {
            MemorySheet(model: m, memory: used, insets: .lab, close: {})
        }
        await m.forgetMemory("m-office").value
        writeSheet("re.phone.memory--forget-asks-first", page: { usedPage() }) {
            MemorySheet(model: m, memory: used, insets: .lab, close: {})
        }
        // a request that carries an ended one on: the plan's sentence, grey, before its slip (e3 §9g)
        write("re.phone.request--picking-up") {
            chat {
                OwnerBubble("Finish the venue notes")
                row(.line(key: "p1:picking", text: "Picking up \u{201C}Venue notes\u{201D} from 27 Nov.", quotes: []))
                RequestSamples.slip("Venue notes", .working(done: 1, total: 3, line: "Reading the three replies"), outcome: AnyView(EmptyView()))
            }
        }
    }

    /// What he gave in his sent message and the pictures in FERB's answer (re.phone.given, re.given.phone; e3 §10c..e,
    /// IC-G1..3): a pasted address as its page's tile, a long paste as its slab, a document and a photo; a picture
    /// under FERB's words.
    func testGiven() async throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        func row(_ r: ChatRow) -> some View { ChatRowView(model: m, row: r, today: 0, olderLoading: false) }
        func picture(_ top: UInt32, _ bottom: UInt32) -> Data {
            UIGraphicsImageRenderer(size: CGSize(width: 480, height: 320)).image { c in
                UIColor(Color(hex: top)).setFill(); c.fill(CGRect(x: 0, y: 0, width: 480, height: 200))
                UIColor(Color(hex: bottom)).setFill(); c.fill(CGRect(x: 0, y: 200, width: 480, height: 120))
                UIColor.white.withAlphaComponent(0.8).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 70, y: 60, width: 60, height: 60))
            }.pngData()!
        }
        let decide = "Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier."
        let url = "https://lanternkitchen.example/menus/autumn"
        let pdf = "/Users/invented/Documents/Lease agreement.pdf", photo = "/Users/invented/Pictures/Shopfront.jpg"
        rig.phone.things = [pdf: GivenThing(path: pdf, name: "Lease agreement.pdf", kind: "document", size: 2_100_000, pages: 12, closed: false, gone: false),
                            photo: GivenThing(path: photo, name: "Shopfront.jpg", kind: "picture", size: 900_000, pages: nil, closed: false, gone: false)]
        rig.phone.pictures = [photo: picture(0xE9B97F, 0x6F4E6E)]
        rig.phone.linkPages = [url: LinkPage(url: url, site: "lanternkitchen.example", read: true, title: "Lantern Kitchen \u{00B7} Menu",
                                             summary: "Squash, pears and slow bread.", why: nil, picture: nil)]
        await m.askGiven([pdf, photo])?.value
        await m.askLinkPages([url])?.value
        func link(_ words: String) -> (String, [GivenPart]) {
            let text = url + " " + words
            return (text, GivenPart.of([GivenItem(kind: "link", path: nil, name: nil, fileKind: nil, ext: nil, size: nil, children: nil, gone: false,
                                                  start: 0, end: UInt32(url.utf16.count), lines: nil, site: "lanternkitchen.example", url: url)], in: text))
        }
        func sent<R: View>(@ViewBuilder _ owner: () -> R) -> some View {
            chat { FerbBubble(decide); owner(); TypingDots() }
        }
        let several = link("Book this place for Thursday at 8 and check the lease allows a sign outside.")
        write("re.phone.given--sent", hour: 22.5) {
            sent { row(.owner(key: "g1", text: several.0, files: [pdf, photo], note: nil, given: several.1)) }
        }
        let one = link("What time do they close on Thursdays?")
        write("re.phone.given--a-link", hour: 22.5) {
            sent { row(.owner(key: "g2", text: one.0, files: [], note: nil, given: one.1)) }
        }
        let pasted = "The supplier confirmed the Tuesday slot, but only if we take the full pallet.\nThey can hold the price until Friday.\nAfter that it goes up by about eight percent.\nSam wants a yes or no by Thursday noon.\nThe Wednesday slot is still open but costs more."
        let pasteText = pasted + "\n\nTurn this into three lines for Sam."
        let paste = GivenPart.of([GivenItem(kind: "paste", path: nil, name: nil, fileKind: nil, ext: nil, size: nil, children: nil, gone: false,
                                            start: 0, end: UInt32(pasted.utf16.count), lines: 5, site: nil, url: nil)], in: pasteText)
        write("re.phone.given--a-long-paste", hour: 22.5) {
            sent { row(.owner(key: "g3", text: pasteText, files: [], note: nil, given: paste)) }
        }
        // an address whose page the Mac couldn't read, and one still being read (ours: the lab draws them in the composer)
        rig.phone.linkPages[url] = LinkPage(url: url, site: "lanternkitchen.example", read: false, title: nil, summary: nil, why: "sign_in", picture: nil)
        let m2 = rig.model()
        await m2.askLinkPages([url])?.value
        write("ours.given--couldn’t-read-the-page", hour: 22.5) {
            chat { FerbBubble(decide); ChatRowView(model: m2, row: .owner(key: "g4", text: one.0, files: [], note: nil, given: one.1), today: 0, olderLoading: false) }
        }
        // a picture in FERB's answer (e3 §10c)
        rig.phone.shownPictures = ["pic-a1": picture(0xC9A27E, 0x5B4636)]
        await m.askPictures(["pic-a1"])?.value
        var ui = AnswerUi(bubble: true, blocks: Present.richNow("This is the back room. It seats twelve and has its own door to the street."),
                          copy: "", note: nil, lines: [], details: [], sites: [], above: [], below: [], pages: [], files: [], statusWords: nil)
        ui.pictures = [PictureShown(id: "pic-a1", name: "The back room", window: false)]
        let shown = ui
        func answer() -> some View {
            chat {
                OwnerBubble("What does the back room look like?")
                row(.answer(key: "a1:answer", ui: shown))
            }
        }
        write("re.given.phone--in-ferb’s-answer") { answer() }
        write("re.given.phone--in-ferb’s-answer-night", hour: 22.5) { answer() }
    }

    private func chat<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        RequestSamples.chat { rows() } foot: { PhoneComposer(placeholder: L.s("chat_placeholder")) }
    }

    func testGettingIn() throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        write("phone.unlock--cancelled") {
            UnlockPage(insets: .lab, cancelled: "Face ID was closed, so FERB is still locked.", unlockTitle: "Unlock with Face ID")
        }
        write("phone.unlock--prompt-appears") { UnlockPage(insets: .lab, phase: .working("Unlocking"), unlockTitle: "Unlock with Face ID") }
        write("phone.unlock--unlocked") { UnlockPage(insets: .lab, phase: .done("Unlocked"), unlockTitle: "Unlock with Face ID") }
        write("phone.gates--trying-again", hour: 8) {
            MessagePage(title: L.s("failed_title"), text: L.s("failed_text"), action: L.s("try_again"), insets: .lab,
                        phase: .working("Trying again"), dot: Lamp.red)
        }
        let mismatch = "This phone is signed in as sam@example.com, but FERB on this Mac is signed in as sam.k@example.com. Sign in with the same account on both."
        write("phone.removed--another-account-on-the-mac", hour: 8) {
            MessagePage(title: "Use the same account", text: mismatch, action: L.s("pair_again"), insets: .lab,
                        other: AnyView(PhonePill(L.s("account_other"), look: .grey, height: PhoneMetric.hitTarget)))
        }
        write("phone.removed--signing-out", hour: 8) {
            MessagePage(title: "Use the same account", text: mismatch, action: L.s("pair_again"), insets: .lab,
                        other: AnyView(PhonePill(L.s("account_other"), look: .grey, phase: .working(L.s("account_signing_out")),
                                                 height: PhoneMetric.hitTarget)),
                        actionUnavailable: true)
        }
        for (name, state) in [("not-asked", ScanState.notAsked), ("asking", .asking), ("camera-off", .denied), ("no-camera", .none),
                              ("live-camera", .live), ("code-read", .found)] {
            write("phone.scan--\(name)") {
                ScanPageLayout(state: state, insets: .lab, onAllow: {}, onTypeCode: {}, onCancel: {}) {
                    Color(white: 0.35)
                }
            }
        }
        write("phone.scan--update-fingerprint", hour: 8) {
            ScanPageLayout(state: .live, update: true, insets: .lab, onAllow: {}, onTypeCode: {}, onCancel: {}) { Color(white: 0.35) }
        }
        write("phone.codes--matched") { CodesPage(code: "482719", insets: .lab, stage: .matched) }
        write("phone.codes--said-no") { CodesPage(code: "482719", insets: .lab, stage: .refused) }
        write("phone.codes--cancelling") { CodesPage(code: "482719", insets: .lab, cancelling: true) }
        write("phone.signin--signed-in") {
            SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"), apple: L.s("signin_apple"),
                       footnote: L.s("signin_footnote"), insets: .lab, googlePhase: .done("Signed in"),
                       done: "You’re signed in as sam@example.com.")
        }
        write("phone.signin--resting") {
            SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"), apple: L.s("signin_apple"),
                       footnote: L.s("signin_footnote"), insets: .lab)
        }
        write("phone.signin--google,-in-your-browser") {
            SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"), apple: L.s("signin_apple"),
                       footnote: L.s("signin_footnote"), working: true, insets: .lab, googlePhase: .working(L.s("signin_finishing")))
        }
        let rows = [AskRow(symbol: "bell.fill", title: L.s("first_run_notifications"), why: L.s("first_run_notifications_why")),
                    AskRow(symbol: "location.fill", title: L.s("first_run_location"), why: L.s("first_run_location_why")),
                    AskRow(symbol: "camera.fill", title: L.s("first_run_camera"), why: L.s("first_run_camera_why")),
                    AskRow(symbol: "mic.fill", title: L.s("first_run_microphone"), why: L.s("first_run_microphone_why"))]
        write("phone.firstrun--asking") {
            PermissionsPage(title: L.s("first_run_title"), intro: L.s("first_run_intro"), rows: rows, continueTitle: L.s("first_run_continue"),
                            notNowTitle: L.s("first_run_not_now"), insets: .lab, states: [rows[0]: .asking],
                            phase: .working("Asking for notifications"))
        }
        write("phone.firstrun--one-refused") {
            PermissionsPage(title: L.s("first_run_title"), intro: L.s("first_run_intro"), rows: rows, continueTitle: L.s("first_run_continue"),
                            notNowTitle: L.s("first_run_not_now"), insets: .lab,
                            states: [rows[0]: .allowed, rows[1]: .allowed, rows[2]: .refused, rows[3]: .allowed], phase: .done("All set"))
        }
        write("phone.privacy--recorded-or-mirrored", hour: 22.5) { PrivacyCover.Cover(recording: true) }
        write("phone.privacy--app-switcher", hour: 22.5) { PrivacyCover.Cover(recording: false) }
    }

    func testQuestions() throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        let choices = QuestionCards.question(QuestionCards.named("choices"))
        write("phonechat.question.choose--multiple-choice") { docked(m, choices, ask: "Order the running jacket in my basket") }
        let evidence = QuestionCards.question(QuestionCards.named("evidence"))
        write("phonechat.question.more--evidence") { docked(m, evidence, ask: "Email Sam the slides for Thursday") }
        let link = QuestionCards.question(QuestionCards.named("link"))
        write("phonechat.question.more--basis") {
            RequestSamples.chat(waiting: true) { OwnerBubble("Open the thesis draft Maya sent") } foot: {
                AskDock {
                    QuestionCard(model: m, approvalId: link.approvalId, basisShownAtFirst: true).environment(\.questions, [link])
                } field: { PhoneComposer(placeholder: L.s("question_instead"), attach: false, docked: true) }
            }
        }
        write("phonechat.question.more--before-it-is-known") {
            RequestSamples.chat(waiting: true) { OwnerBubble("Clear some space on my Mac") } foot: {
                AskDock {
                    QuestionCard(model: m, approvalId: "q-unknown", title: "FERB has a question", reason: "FERB needs your answer")
                        .environment(\.questions, [])
                } field: { PhoneComposer(placeholder: L.s("question_instead"), attach: false, docked: true) }
            }
        }
        // the Home shelf with two questions waiting: the second as the stacked edge
        let routine = QuestionCards.question(QuestionCards.named("check_in"))
        write("re.phone.home--two-questions") {
            HomePage(needs: AnyView(HomeQuestion(model: m, q: routine, count: (1, 2)).environment(\.questions, [routine])), back: [])
        }
        write("re.phone.home--sending") {
            HomePage(needs: AnyView(QuestionCard(model: m, approvalId: routine.approvalId, title: routine.title, reason: nil, count: nil)
                .environment(\.questions, [routine]).environment(\.busy, ["answer:\(routine.approvalId)"])
                .environment(\.sendingWords, "Holding it")), back: [])
        }
    }

    func testSecretAndNotices() throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let phases: [(String, SecretPhase, Bool)] = [
            ("kept", .kept, false), ("asking-for-face-id", .asking, false),
            ("shown", .shown(value: "hT7-q2Vx-91mR", until: now.addingTimeInterval(24)), false),
            ("copied", .shown(value: "hT7-q2Vx-91mR", until: now.addingTimeInterval(19)), true),
            ("couldn’t-show", .failed("Face ID was cancelled."), false),
        ]
        for (name, phase, copied) in phases {
            write("phonechat.secret--\(name)") {
                chat {
                    OwnerBubble("What’s the Wi-Fi password at the studio?")
                    FerbBubble("It’s in your Mac’s Keychain. Show it here:")
                    SecretCardView(name: "Studio Wi-Fi", place: "studio-5g", phase: phase, now: now, copied: copied)
                }
            }
        }
        write("re.phone.notices--a-reminder-or-timer-goes-off", hour: 17.5) {
            chat {
                OwnerBubble("Remind me to call Sam at 6.")
                ArrivalBox(kind: "Reminder", title: "Call Sam", when: "Now, 6:00 PM")
                ArrivalBox(kind: "Timer done", title: "Tea", when: "4 minutes", timer: true)
            }
        }
        write("re.phone.notices--notices", hour: 22.5) {
            chat {
                NoticeRow(key: "n-1", text: "Maya asked about Thursday. You haven’t replied yet:",
                          quotes: [Quote(text: "Are we still on for Thursday? I can bring the slides.", origin: "Maya · Messages, 4:12 PM")],
                          ui: NoticeUi(boxSays: false, above: [], notes: [], pages: []))
            }
        }
        write("re.phone.notices--the-day’s-memory-note", hour: 8) {
            chat {
                NoticeRow(key: "n-2", text: "I learned 8 things about you. Review them when you like.", quotes: [],
                          ui: NoticeUi(boxSays: false, above: [], notes: [], pages: [], review: "Review"), onReview: {})
            }
        }
    }
    func testChat() async throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        func row(_ r: ChatRow) -> some View { ChatRowView(model: m, row: r, today: 0, olderLoading: false) }
        write("phonechat.lines--live-line") {
            chat {
                OwnerBubble("Find a venue for the offsite: twelve people, within an hour of London, on the 14th")
                row(.line(key: "l", text: "Choosing what to check first", quotes: [], live: true))
            }
        }
        write("phonechat.lines--small-words") {
            chat {
                OwnerBubble("Summarise the school newsletter")
                FerbBubble("Sports day moved to Friday 20 June; bring a packed lunch.")
                row(.small(key: "e:draft", text: "Draft · still responding", amber: false))
                row(.small(key: "e:status", text: "Delivered, with parts not done", amber: true))
            }
        }
        write("phonechat.owner--not-sent") {
            chat {
                OutboxRow(model: m, item: OutboxItem(id: "o-1", text: "Move my 3 pm to Thursday", createdAt: "2026-11-14T06:00:00Z",
                                                     state: "failed", waitingFor: nil, reason: nil, tried: true, attachments: [], replyTo: nil))
            }
        }
        write("phonechat.reply--sent-and-lit") {
            chat {
                FerbBubble("It’s at 10 am. Wednesday has 9:30 or 2:15 free; which one?")
                OwnerBubble("The 9:30, please", quote: QuoteShown(line: "It’s at 10 am. Wednesday has 9:30 or 2:15 free; which one?", label: "Quote"))
                    .bubbleReply(nil, lit: true)
            }
        }
        write("phonechat.macneed--still-reaching") {
            chat { OwnerBubble("What did I ask you yesterday?") }
                .overlay(alignment: .top) { MacNeedCard(need: .lapsed, busy: true, onUnlock: {}, stillReaching: true).padding(.top, 60) }
        }
        write("phonechat.macneed--after-12-hours") {
            chat { OwnerBubble("What did I ask you yesterday?") }
                .overlay(alignment: .top) { MacNeedCard(need: .lapsed, busy: false, onUnlock: {}).padding(.top, 60) }
        }
        write("phonechat.toasts--stack-open") {
            chat {
                OwnerBubble("Keep an eye on the flight price")
                AlertStackCard(rows: [.init(id: "a", words: "The flight to Lisbon dropped to $212."),
                                      .init(id: "b", words: "Your parcel is out for delivery."),
                                      .init(id: "c", words: "Sam replied to your email.")], countLabel: "3 alerts")
            }
        }
        write("phonechat.answers--sites-and-files") {
            chat {
                OwnerBubble("Find last year’s tax return")
                FerbBubble("Found it in Documents/Tax. It’s the one you filed on 28 January.")
                FerbCard(padding: 12) {
                    VStack(spacing: 0) {
                        TaskFileLine(name: "Statement November 2026.pdf", state: .getting(0.44, "1.1 of 2.5 MB"))
                        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                        TaskFileLine(name: "Tax return 2025.pdf", state: .paused(0.62))
                        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                        TaskFileLine(name: "P60 2025.pdf", state: .onMac("On your Mac in Documents/Tax"))
                        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                        TaskFileLine(name: "Receipts.zip", state: .problem("Couldn’t get it: it was moved on the Mac. Ask FERB to find it again."))
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
        // FERB's words as blocks (IC-G12): headings and lists, code, a table and links
        func rich(_ ask: String, _ blocks: [FerbDesign.RichBlock], hour: Double = 12.5, name: String) {
            write(name, hour: hour) {
                chat {
                    OwnerBubble(ask)
                    FerbRichBubble { RichBlocksView(blocks, look: .onBlack, key: name) }
                }
            }
        }
        rich("Plan a quiet weekend in the Cotswolds", [
            .heading(2, [RichRun("Saturday")]),
            .item(marker: "•", level: 0, [RichRun("Walk from "), RichRun("Bourton", bold: true), RichRun(" to the Slaughters, about two hours, flat.")]),
            .item(marker: "•", level: 0, [RichRun("Lunch at the Old Mill; they take bookings until noon.")]),
            .heading(2, [RichRun("Sunday")]),
            .item(marker: "1.", level: 0, [RichRun("Market in Stow from 9.")]),
            .item(marker: "2.", level: 0, [RichRun("Train back from Moreton at 4:12.")]),
        ], name: "phonechat.ferb--rich")
        rich("How do I make the Mac stop sleeping while it downloads?", [
            .paragraph([RichRun("Run this in Terminal; it keeps the Mac awake until the download finishes:")]),
            .code("caffeinate -i -w $(pgrep -n curl)", language: "Terminal"),
            .paragraph([RichRun("It stops by itself when "), RichRun("curl", code: true), RichRun(" ends.")]),
        ], hour: 17.5, name: "phonechat.ferb--rich-code")
        rich("Compare the three standing desks", [
            .paragraph([RichRun("All three fit your desk space. The "), RichRun("Flexispot E7", bold: true), RichRun(" is the best value.")]),
            .table(header: [[RichRun("Desk")], [RichRun("Price")], [RichRun("Delivery")]], rows: [
                [[RichRun("Flexispot E7")], [RichRun("$399")], [RichRun("2 days")]],
                [[RichRun("Fully Jarvis")], [RichRun("$549")], [RichRun("5 days")]],
                [[RichRun("IKEA Bekant")], [RichRun("$375")], [RichRun("8 days")]],
            ]),
            .paragraph([RichRun("Prices from "), RichRun("flexispot.co.uk", link: "https://flexispot.co.uk"), RichRun(" and two others.")]),
        ], hour: 23, name: "phonechat.ferb--rich-table-and-links")
        // Results as things (IC-G9), from the card words the Mac sends (invented here)
        let sixPM = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_797_000_000))!
        let thu = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_796_947_200))!
        func result(_ ask: String, _ title: String, _ card: ResultShown) -> some View {
            chat {
                OwnerBubble(ask)
                RequestSamples.slip(title, .done, outcome: AnyView(ResultCardView(card).environment(\.inSlip, true).environment(\.onFerb, true)))
            }
            .environment(\.cardClock, sixPM.addingTimeInterval(-3600 * 3))
        }
        write("re.phone.results--a-reminder") {
            result("Remind me to call Sam at 6.", "A reminder", .reminder(timer: false, title: "Call Sam", words: nil, due: "Today at 6:00 PM",
                                                                          repeats: false, countdown: nil, at: sixPM))
        }
        // Undo under a result (e3 §9f), and after it
        let um = rig.model()
        func undoable(_ undone: Bool) -> some View {
            chat {
                OwnerBubble("Remind me to call Sam at 6.")
                RequestSamples.slip("A reminder", .done, outcome: AnyView(VStack(alignment: .leading, spacing: 8) {
                    ResultCardView(.reminder(timer: false, title: "Call Sam", words: nil, due: "Today at 6:00 PM", repeats: false, countdown: nil, at: sixPM))
                    UndoLine(model: um, target: .reminder("rem-1"))
                }.environment(\.inSlip, true).environment(\.onFerb, true)))
            }
            .environment(\.cardClock, sixPM.addingTimeInterval(-3600 * 3))
        }
        write("re.phone.results--a-reminder-with-undo") { undoable(false) }
        await um.undo(.reminder("rem-1")).value
        write("re.phone.results--a-reminder-undone") { undoable(true) }
        write("re.phone.results--a-timer") {
            result("Set a tea timer for 4 minutes.", "Tea timer", .event(meta: "Timer set", symbol: "timer", what: "Tea", day: nil, time: nil, repeats: false,
                                                                          rule: nil, changes: [], countdown: CountdownShown(at: sixPM.addingTimeInterval(-3600 * 3 + 192), caption: "", dueCaption: ""), at: nil))
        }
        write("re.phone.results--an-event,-changed") {
            result("Move parents’ evening to 6.", "Parents’ evening", .event(meta: "Schedule changed", symbol: "calendar", what: "Parents’ evening", day: "Thursday",
                                                                              time: "6:00 PM", repeats: false, rule: nil,
                                                                              changes: ["Was: Thursday at 5:40 PM", "Now: Thursday at 6:00 PM"], countdown: nil, at: thu))
        }
        write("re.phone.results--schedules") {
            result("What runs on a schedule?", "2 schedules", .schedules(meta: "2 schedules", rows: [
                ScheduleShown(name: "Morning news", rule: "Every day at 8:00 AM", state: nil, day: "Tomorrow", time: "8:00 AM"),
                ScheduleShown(name: "Plant check", rule: "Every Sunday", state: nil, day: "Sun", time: "10:00 AM"),
            ]))
        }
        write("re.phone.results--a-payment") {
            result("Pay the electricity bill.", "Electricity bill", .payment(title: "Northgrid Energy", site: "northgrid.example", savedCard: "Everyday card", amount: "$84.20",
                                                                             receipt: "https://northgrid.example/receipt"))
        }
        // the worker's booking (e3 §11a): the lab's BookingThing, from the card's place, when, detail, foot and address
        let thu8 = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_796_947_200))!
        let booking = ResultShown.booking(place: "Lantern Kitchen", at: thu8,
                                          lines: [Present.clock(thu8) + " \u{00B7} table for four", "Under your name \u{00B7} 4 Mill Lane"],
                                          directions: Present.directions("4 Mill Lane"))
        write("re.phone.results--a-booking") { result("Find a table for four on Thursday at 8, near the office, and book it.", "A table for Thursday", booking) }
        write("re.phone.results--a-booking-night", hour: 22.5) {
            result("Find a table for four on Thursday at 8, near the office, and book it.", "A table for Thursday", booking)
        }
        write("re.phone.results--forgotten") {
            result("Forget my gym address.", "Forgotten", .note(meta: "Forgotten", text: "Gym: 14 Market Street", forgotten: true))
        }
        // Came back as the things they are (PH-G1), with invented things till the Mac sends them (e3 contract §2)
        write("re.phone.home--busy") {
            HomePage(back: [
                HomeRow(kind: .done, title: "Table for four on Thursday", detail: "Lantern Kitchen · 8:00 PM",
                        thing: ThingFace.of(kind: "booking", at: "2026-12-10T20:00:00+05:30", amount: nil, docType: nil)),
                HomeRow(kind: .done, title: "Electricity bill", detail: "Paid to Northgrid Energy",
                        thing: ThingFace.of(kind: "receipt", at: nil, amount: "$84.00", docType: nil)),
                HomeRow(kind: .done, title: "Call Sam", detail: "Today at 6:00 PM",
                        thing: ThingFace.of(kind: "reminder", at: "2026-11-14T18:00:00+05:30", amount: nil, docType: nil)),
                HomeRow(kind: .done, title: "Lease summary.pdf", detail: "2 pages · Documents",
                        thing: ThingFace.of(kind: "document", at: nil, amount: nil, docType: "PDF")),
            ])
        }
        write("phonechat.voice--finishing") {
            RequestSamples.chat { OwnerBubble("Book a table for two at Nori tonight") } foot: {
                PhoneComposer(placeholder: "Add to this", listening: true, listeningText: "Getting your last words…", micState: .finishing)
            }
        }
    }
}
#endif
