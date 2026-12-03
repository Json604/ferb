import FerbDesign
import SwiftUI

// The owner's redesign (kb APP-1161, T-1369) shown screen by screen in the states his lab draws
// (~/Desktop/ferb-ui-redesign, the "Phone" groups), with the lab's own invented words, so each can be laid beside the
// lab's picture (RedesignShots) and looked at in the gallery. Every view is FerbDesign's own; nothing here is drawn
// only for the gallery.

public enum RedesignGallery {
    static let noon = 12.5, night = 22.5, dusk = 17.9, golden = 16.6, dawn = 6.1, morning = 9.0

    static func phone<P: View>(_ hour: Double, season: Bool = false, mark: LinkMark = .direct, @ViewBuilder _ page: () -> P) -> AnyView {
        AnyView(PhoneScreen(moment: .lab(hour), insets: .lab, season: season, glide: false, page: page)
            .environment(\.connection, Connection(mark: mark, label: "Connected", onClick: {})))
    }

    static func chat<Rows: View, Foot: View>(waiting: Bool = false, @ViewBuilder rows: () -> Rows, @ViewBuilder foot: () -> Foot) -> some View {
        RequestSamples.chat(waiting: waiting, rows: rows, foot: foot)
    }

    static let ask = "Find a table for four on Thursday at 8, near the office, and book it."

    static func offsite(_ a: MarkKind, _ b: MarkKind, _ c: MarkKind) -> [PlanPart] {
        [PlanPart(kind: a, title: "Find venues near London", detail: a == .running ? "Reading the venue’s page" : nil,
                  rich: a == .done ? RichBlock.plain("Three fit twelve people with a day room: Hartwell House, The Grove, Coworth Park.") : nil),
         PlanPart(kind: b, title: "Check the 14th",
                  detail: b == .waiting ? "Waiting for Find venues near London" : (b == .running ? "Asking Hartwell House for the 14th" : nil),
                  rich: b == .done ? RichBlock.plain("Hartwell House and The Grove are free; Coworth Park is booked.") : nil),
         PlanPart(kind: c, title: "Send Maya the best three",
                  detail: c == .waiting ? "Waiting for Check the 14th" : (c == .running ? "Writing the email" : nil),
                  rich: c == .done ? RichBlock.plain("Sent at 4:05 PM, with prices and links.") : nil)]
    }

    static func slip(_ title: String, _ state: SlipState, parts: [PlanPart] = [], sites: [String] = [], picture: Bool = false,
                     outcome: AnyView? = nil, foot: [String] = []) -> some View {
        RequestSamples.slip(title, state, parts: parts, sites: sites, picture: picture, outcome: outcome, foot: foot)
    }

    static func question(phase: ActionPhase = .idle) -> some View { RequestSamples.question(phase: phase) }

    public static var all: [(String, AnyView)] {
        var out: [(String, AnyView)] = []
        for (name, hour) in [("noon", noon), ("night", night)] {
            out.append(("kit-topbar-\(name)", phone(hour) {
                VStack(spacing: 18) {
                    TopBar(chosen: .chat, waiting: nil, onTab: { _ in }, onProfile: {},
                           temporary: TemporaryToggle(on: false, label: "Temporary chat") {})
                    TopBar(chosen: .tasks, waiting: nil, onTab: { _ in }, onProfile: {})
                    TopBar(chosen: .files, waiting: .tasks, onTab: { _ in }, onProfile: {})
                    TopBar(chosen: .mac, waiting: .tasks, onTab: { _ in }, onProfile: {})
                    Spacer()
                }
            }))
            // re.phone.home · Busy
            out.append(("re.phone.home--busy-\(name)", phone(hour) {
                HomePage(temporary: TemporaryToggle(on: false, label: "Temporary chat") {}, texts: HomeTexts(greeting: hour > 20 ? "Good evening" : "Good afternoon", subline: "Three things running on your Mac.",
                                          placeholder: "Ask anything…"),
                         running: [HomeRun(title: "A table for Thursday", done: 1, total: 4, line: "Comparing three places near the office"),
                                   HomeRun(title: "The Q3 report to Maya", done: 0, total: 3, line: "Making the two charts"),
                                   HomeRun(title: "A summary of the lease", done: 2, total: 5, line: "Reading page 9 of 12")],
                         runningCount: "3 on your Mac",
                         back: [HomeRow(kind: .done, title: "Electricity paid", detail: "$84.20 to Northgrid")])
            }))
            // re.phone.home · Needs you (answered on Home)
            out.append(("re.phone.home--needs-you-\(name)", phone(hour) {
                HomePage(temporary: TemporaryToggle(on: false, label: "Temporary chat") {}, texts: HomeTexts(greeting: "Good evening", subline: "One thing needs your answer.", placeholder: "Ask anything…"),
                         needs: AnyView(FerbCard(.asking, padding: 18) { RequestSamples.holdLines() }),
                         running: [HomeRun(title: "The Q3 report to Maya", done: 0, total: 3, line: "Making the two charts")],
                         back: [HomeRow(kind: .done, title: "Electricity paid", detail: "$84.20 to Northgrid")])
            }))
            // re.phone.home · Loading
            out.append(("re.phone.home--loading-\(name)", phone(hour, mark: .connecting) {
                HomePage(temporary: TemporaryToggle(on: false, label: "Temporary chat") {}, texts: HomeTexts(greeting: "Good afternoon", subline: "Reaching your Mac", placeholder: "Ask anything…"), back: [], loading: true)
            }))
            // re.phone.home · Mac asleep
            out.append(("re.phone.home--mac-asleep-\(name)", phone(hour, mark: .unreachable) {
                HomePage(temporary: TemporaryToggle(on: false, label: "Temporary chat") {}, texts: HomeTexts(greeting: "Good morning", subline: "Your Mac is asleep.", placeholder: "Ask anything…"),
                         running: [HomeRun(title: "Renew the car insurance", line: "Waits for your Mac", waits: true)],
                         back: [HomeRow(kind: .done, title: "Morning brief", detail: "Three lines today")],
                         awayNote: "Nothing new can start until it wakes. What came back is all here, and anything you ask now waits and starts by itself.")
            }))
            // re.phone.home · Earlier days
            out.append(("re.phone.home--earlier-days-\(name)", phone(hour) {
                HomePage(temporary: TemporaryToggle(on: false, label: "Temporary chat") {}, texts: HomeTexts(greeting: "Good afternoon", subline: "Nothing needs you.", placeholder: "Ask anything…"),
                         back: [HomeRow(kind: .done, title: "Morning brief", detail: "Three lines today"),
                                HomeRow(kind: .failed, title: "Book the table for Friday", detail: "The restaurant’s page didn’t load")],
                         earlier: "Earlier messages", onEarlier: {})
            }))
            // re.phone.request · Working, Needs you, Done
            out.append(("re.phone.request--working-\(name)", phone(hour) {
                chat {
                    OwnerBubble(ask)
                    slip("A table for Thursday", .working(done: 1, total: 4, line: "Comparing three places near the office"),
                         sites: ["lanternkitchen.example", "tablemap.example", "cityeats.example"], picture: true)
                } foot: {
                    PhoneComposer(placeholder: "Ask anything…", onStop: {})
                }
            }))
            out.append(("re.phone.request--needs-you-\(name)", phone(hour) {
                chat(waiting: true) {
                    OwnerBubble(ask)
                    slip("A table for Thursday", .asks("Lantern Kitchen needs a card to hold the table."),
                         sites: ["lanternkitchen.example", "tablemap.example", "cityeats.example", "reviews.example"])
                } foot: {
                    question()
                }
            }))
            out.append(("re.phone.request--answering-\(name)", phone(hour) {
                chat(waiting: true) {
                    OwnerBubble(ask)
                    slip("A table for Thursday", .asks("Lantern Kitchen needs a card to hold the table."),
                         sites: ["lanternkitchen.example", "tablemap.example", "cityeats.example", "reviews.example"])
                } foot: {
                    question(phase: .working("Holding it"))
                }
            }))
            out.append(("re.phone.request--done-\(name)", phone(hour) {
                chat {
                    OwnerBubble(ask)
                    slip("A table for Thursday", .done,
                         sites: ["lanternkitchen.example", "tablemap.example", "cityeats.example", "reviews.example"],
                         outcome: AnyView(Text("Booked Lantern Kitchen for Thursday at 8 PM, a table for four under your name.")
                            .phone(.body, .white).fixedSize(horizontal: false, vertical: true)))
                } foot: {
                    PhoneComposer(placeholder: "Ask anything…")
                }
            }))
            // re.phone.parts
            out.append(("re.phone.parts--running-\(name)", phone(hour) {
                chat {
                    OwnerBubble("Plan the offsite for the 14th and send Maya the options")
                    slip("Plan the offsite", .working(done: 1, total: 3, line: nil), parts: offsite(.done, .running, .waiting),
                         sites: ["hartwellhouse.example", "thegrove.example", "coworthpark.example"])
                } foot: {
                    PhoneComposer(placeholder: "Add to this", onStop: {})
                }
            }))
            out.append(("re.phone.parts--done-\(name)", phone(hour) {
                chat {
                    OwnerBubble("Plan the offsite for the 14th and send Maya the options")
                    slip("Plan the offsite", .done, parts: offsite(.done, .done, .done), sites: ["hartwellhouse.example", "thegrove.example"])
                } foot: {
                    PhoneComposer(placeholder: "Add to this")
                }
            }))
            out.append(("re.phone.parts--a-part-couldnt-\(name)", phone(hour) {
                chat {
                    OwnerBubble("Tidy my Desktop")
                    slip("Tidy the Desktop", .done, parts: [
                        PlanPart(kind: .failed, title: "Move the screenshots", detail: "Couldn’t do it: the folder is protected. Allow FERB in Privacy & Security, then try again.", display: "failed"),
                        PlanPart(kind: .failed, title: "Empty the old downloads", detail: "Stopped by you.", display: "stopped"),
                        PlanPart(kind: .done, title: "Sort the PDFs", rich: RichBlock.plain("12 PDFs moved to Documents/PDFs.")),
                    ], foot: ["1 of 3 done · 1 couldn’t · 1 stopped by you"])
                } foot: {
                    PhoneComposer(placeholder: "Add to this")
                }
            }))
            out.append(("re.phone.parts--paused-\(name)", phone(hour) {
                chat {
                    OwnerBubble("Tidy my Desktop")
                    slip("Tidy the Desktop", .paused("your Mac’s screen is in use."), parts: [
                        PlanPart(kind: .done, title: "Move the screenshots", rich: RichBlock.plain("48 screenshots moved to Pictures/Screenshots.")),
                        PlanPart(kind: .waiting, title: "Empty the old downloads", detail: "Paused · your Mac’s screen is in use.", tone: .blue, display: "paused"),
                        PlanPart(kind: .waiting, title: "Sort the PDFs", detail: "Waiting for Empty the old downloads"),
                    ])
                } foot: {
                    PhoneComposer(placeholder: "Add to this")
                }
            }))
            out.append(("re.phone.parts--updated-\(name)", phone(hour) {
                chat {
                    OwnerBubble("Tidy my Desktop")
                    slip("Tidy the Desktop", .updated("you asked for Documents"), parts: [
                        PlanPart(kind: .done, title: "Move the screenshots", rich: RichBlock.plain("48 screenshots moved to Pictures/Screenshots.")),
                        PlanPart(kind: .done, title: "Empty the old downloads", rich: RichBlock.plain("1.2 GB of installers removed.")),
                        PlanPart(kind: .done, title: "Sort the PDFs", rich: RichBlock.plain("12 PDFs moved to Documents/PDFs."), updated: true),
                    ])
                } foot: {
                    PhoneComposer(placeholder: "Add to this")
                }
            }))
            out.append(("re.phone.parts--wont-run-\(name)", phone(hour) {
                chat {
                    OwnerBubble("Renew my domain")
                    slip("Renew the domain", .failed("The card was declined, so nothing was renewed."), parts: [
                        PlanPart(kind: .failed, title: "Pay the renewal", detail: "Couldn’t do it: the card was declined.", display: "failed"),
                        PlanPart(kind: .failed, title: "Update the DNS", detail: "Won’t run: an earlier step couldn’t be done", display: "wontRun"),
                    ])
                } foot: {
                    PhoneComposer(placeholder: "Add to this")
                }
            }))
            out.append(("re.phone.parts--stopped-\(name)", phone(hour) {
                chat {
                    OwnerBubble("Find a table for four on Thursday at 8")
                    slip("A table for Thursday", .stopped("Stopped, as you asked. Nothing was booked."), sites: ["lanternkitchen.example", "hartwell.example"],
                         outcome: AnyView(Text("Two places had a table: Lantern Kitchen and Hartwell.").phone(.body, .white)))
                } foot: {
                    PhoneComposer(placeholder: "Add to this")
                }
            }))
            // Getting in
            out.append(("phone.unlock--face-id-\(name)", phone(hour) { UnlockPage() }))
            out.append(("phone.pair--resting-\(name)", phone(hour) { PairPage() }))
            out.append(("phone.pair--wrong-code-\(name)", phone(hour) { PairPage(problem: "That code didn’t work. Check it on your Mac and try again.") }))
            out.append(("phone.pair--reaching-your-mac-\(name)", phone(hour) { PairPage(reaching: true) }))
            out.append(("phone.pair--reason:-removed-\(name)", phone(hour) {
                PairPage(reason: "Your Mac no longer lists this phone. Pair it again to keep using FERB here.")
            }))
            out.append(("phone.codes--waiting-\(name)", phone(hour) { CodesPage() }))
            out.append(("phone.gates--couldn’t-start-\(name)", phone(hour) {
                MessagePage(title: "FERB couldn’t start", text: "Something on this phone stopped FERB from opening. Try again; if it keeps happening, restart the phone.",
                            action: "Try again", dot: Lamp.red)
            }))
            out.append(("phone.signin--resting-\(name)", phone(hour) {
                SignInPage(title: "Welcome to FERB", text: "Sign in to use FERB on your phone. Use the same account as on your Mac.",
                           google: "Continue with Google", apple: "Continue with Apple",
                           footnote: "FERB keeps your account to know who uses FERB and to link your phone and Mac. It doesn’t send you emails.")
            }))
            out.append(("phone.signin--google,-in-your-browser-\(name)", phone(hour) {
                SignInPage(title: "Welcome to FERB", text: "Sign in to use FERB on your phone. Use the same account as on your Mac.",
                           google: "Continue with Google", apple: "Continue with Apple",
                           footnote: "FERB keeps your account to know who uses FERB and to link your phone and Mac. It doesn’t send you emails.",
                           working: true, googlePhase: .working("Finishing in your browser"))
            }))
            out.append(("phone.firstrun--four-asks-\(name)", phone(hour) {
                PermissionsPage(title: "Before you start",
                                intro: "FERB asks your phone for a few things. You can say no to any of them: FERB still works, and says what is missing when you need it.",
                                rows: [AskRow(symbol: "bell", title: "Notifications", why: "So FERB can tell you about its questions and finished tasks when you’re outside the app."),
                                       AskRow(symbol: "location", title: "Your city", why: "So the sky and FERB’s times match where you are."),
                                       AskRow(symbol: "camera", title: "Camera", why: "To scan the pairing code on your Mac."),
                                       AskRow(symbol: "mic", title: "Microphone and speech", why: "So you can hold the microphone and speak to FERB.")],
                                continueTitle: "Continue", notNowTitle: "Not now")
            }))
            out.append(("phone.macfirst--resting-\(name)", phone(hour) {
                MacFirstPage(title: "FERB runs on your Mac", text: "Your phone works with FERB on your Mac. Install FERB on your Mac, sign in there as sam@example.com, then pair this phone.",
                             address: "ferb.kartikey.xyz", pairTitle: "I’ve installed it — pair now", signedInAs: "You’re signed in as sam@example.com.",
                             otherTitle: "Use another account", onAddress: {})
            }))
            // Tasks, Files, Mac
            out.append(("phonemore.tasks--three-groups-\(name)", phone(hour) {
                TasksPage(groups: [
                    WorkGroup(label: "Waiting for you", rows: [WorkRow(kind: .asking, title: "Pay the electricity bill", detail: "Asks before paying $84.20 to Northgrid Energy")]),
                    WorkGroup(label: "Running", rows: [
                        WorkRow(kind: .running, title: "Compare standing desks", detail: "Comparing price and delivery", done: 1, total: 3),
                        WorkRow(kind: .running, title: "Book a table for Friday", detail: "Checking times for four at 8 PM", done: 2, total: 4),
                    ]),
                    WorkGroup(label: "Earlier", rows: [
                        WorkRow(kind: .done, title: "Back up the thesis folder", detail: "Copied to the external drive"),
                        WorkRow(kind: .failed, title: "Download the October invoice",
                                detail: "The site asked for a code sent by text, and none arrived. Ask again when your phone can get texts, or download it from the billing page yourself."),
                    ]),
                ], waiting: nil, onTab: { _ in }, onProfile: {})
            }))
            out.append(("phonemore.files--places-and-recent-\(name)", phone(hour) { FilesPage(transfer: nil, onTab: { _ in }, onProfile: {}) }))
            out.append(("phonemore.mac--connected-directly-\(name)", phone(hour) {
                MacPage(link: .direct, ownRelay: nil, settingsDetail: "Each change asks for Face ID", waiting: nil, onTab: { _ in }, onProfile: {},
                        terminal: ("Terminal", "Opening it asks for Face ID"))
            }))
            out.append(("phonemore.mac--can’t-be-reached-\(name)", phone(hour, mark: .unreachable) {
                MacPage(link: .offline, ownRelay: nil, settingsDetail: "Each change asks for Face ID", status: "Can’t be reached right now", waiting: nil,
                        onTab: { _ in }, onProfile: {}, terminal: ("Terminal", "Opening it asks for Face ID"))
            }))
            out.append(("phonemore.sheet.phone--top-\(name)", phone(hour) {
                ZStack { MacPage(link: .direct, ownRelay: nil, waiting: nil); ProfileSheet() }
            }))
        }
        return out
    }
}
