#if canImport(UIKit)
import SwiftUI
import XCTest
@testable import FerbDesign

/// The chat's new pieces as the owner sees them (kb PHN-626..PHN-628; Android's ChatStateShotsTest): the waiting look
/// while the first page comes, a day's start, the "new message" pill, and the home screen's way back to earlier days.
@MainActor
final class ChatPiecesTests: XCTestCase {
    // decision: PHN-696, PHN-628
    func testTheWaitingLookADaysStartAndThePill() {
        let view = PhoneScreen(moment: .lab(22.5), glide: false) {
            VStack(spacing: 16) {
                ChatWaiting("Getting your chat from your Mac…")
                DayDivider("Yesterday")
                DayDivider("Today")
                NewMessagePill("New message") {}
                Spacer()
            }
            .padding(.top, 60)
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
        Snapshot.assert(view, size: PhoneInsets.labSize, path: "components/chat-pieces-night.png")
    }

    /// A picture's bytes as the Mac sends them (a small PNG of one colour).
    private func picture(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 48, height: 32)).image { c in
            color.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        }.pngData()!
    }

    // decision: APP-1189, PHN-888
    /// His message with what he gave, as the things they are (the redesign's PhoneThingBubble; Android's
    /// LabCompareShotsTest `given_things_sent`, the same): two pictures as a block, a PDF's pages and size, a file gone.
    func testHisMessageShowsWhatHeGaveAsTheThings() {
        let things = [
            SentThing(name: "room one.jpg", detail: "", picture: true, image: picture(UIColor(red: 0.56, green: 0.66, blue: 0.77, alpha: 1))),
            SentThing(name: "room two.jpg", detail: "", picture: true, image: picture(UIColor(red: 0.79, green: 0.71, blue: 0.54, alpha: 1))),
            SentThing(name: "Site visit.pdf", detail: "12 pages · 2.1 MB"),
            SentThing(name: "old notes.txt", detail: "No longer on your Mac"),
        ]
        let view = PhoneScreen(moment: .lab(12.5), glide: false) {
            VStack {
                SentThingsBubble("Everything from the site visit. Which room fits twelve?", things: things)
                Spacer()
            }
            .padding(.top, 120).padding(.horizontal, 16)
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
        Snapshot.assert(view, size: PhoneInsets.labSize, path: "components/given-things-sent-noon.png")
    }

    // decision: PHN-626
    func testANewDaysHomeScreenOffersTheEarlierMessages() {
        let view = PhoneScreen(moment: .lab(22.5), glide: false) {
            HomePage(insets: .lab, earlier: "Earlier messages", onEarlier: {})
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
        Snapshot.assert(view, size: PhoneInsets.labSize, path: "screens/home-earlier-night.png")
    }

    // MARK: the status line (kb PHN-660, PHN-661) and the way back to the latest messages (PHN-662, PHN-663)

    private func statusStates(_ hour: Double) -> some View {
        PhoneScreen(moment: .lab(hour), glide: false) {
            VStack(spacing: 14) {
                StatusLine("Reaching your Mac…", tone: .working)
                StatusLine("Still reaching your Mac…", tone: .working)
                StatusLine("FERB may use your Mac's screen until you're back", tone: .info)
                StatusLine("Can't reach your Mac. Messages wait for it.", tone: .attention)
                FerbBubble("Your desk arrives Thursday.").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                Spacer()
            }
            .padding(.top, 90)
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
    }

    // decision: PHN-660, PHN-661
    func testTheStatusLineAtDawnNoonAndNight() {
        Snapshot.assert(statusStates(6.1), size: PhoneInsets.labSize, path: "components/status-line-dawn.png")
        Snapshot.assert(statusStates(12.5), size: PhoneInsets.labSize, path: "components/status-line-noon.png")
        Snapshot.assert(statusStates(22.5), size: PhoneInsets.labSize, path: "components/status-line-night.png")
    }

    // decision: PHN-662, PHN-663
    func testTheWayBackAndTheDayHeIsIn() {
        let view = PhoneScreen(moment: .lab(22.5), glide: false) {
            VStack(spacing: 18) {
                StickyDay("Yesterday")
                FerbBubble("Yesterday, line 10.").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                JumpPill("Today", label: "Go to the latest messages") {}
                JumpPill(nil, label: "Go to the latest messages") {}
                NewMessagePill("New message") {}
                Spacer()
            }
            .padding(.top, 90)
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
        Snapshot.assert(view, size: PhoneInsets.labSize, path: "components/chat-way-back-night.png")
    }

    // decision: PHN-662
    func testWhatTheWayBackShows() {
        XCTAssertEqual(ChatJump.of(atEnd: true, unseen: true, shownDay: 9, endDay: 10), .none)
        XCTAssertEqual(ChatJump.of(atEnd: false, unseen: true, shownDay: 9, endDay: 10), .newMessage)
        XCTAssertEqual(ChatJump.of(atEnd: false, unseen: false, shownDay: 9, endDay: 10), .day)
        XCTAssertEqual(ChatJump.of(atEnd: false, unseen: false, shownDay: 10, endDay: 10), .latest)
        XCTAssertEqual(ChatJump.of(atEnd: false, unseen: false, shownDay: nil, endDay: nil), .latest)
        // in the earlier days: the way back to today, at their end too (kb PHN-698)
        XCTAssertEqual(ChatJump.of(atEnd: true, unseen: false, shownDay: 9, endDay: 9, earlier: true), .today)
        XCTAssertEqual(ChatJump.of(atEnd: false, unseen: false, shownDay: 8, endDay: 9, earlier: true), .today)
    }

    // MARK: files in the message box and a message with files on its way (kb PHN-690, PHN-691)

    private func chip(_ name: String, _ size: Int64, remove: Bool = true) -> AttachmentChip {
        AttachmentChip(name, detail: ByteCountFormatter.string(fromByteCount: size, countStyle: .file),
                       removeLabel: remove ? "Remove \(name)" : nil, onRemove: remove ? {} : nil)
    }

    // decision: PHN-690, APP-1161, PHN-863
    func testFilesWaitInTheMessageBox() {
        let view = PhoneScreen(moment: .lab(12.5), glide: false) {
            VStack(spacing: 24) {
                Spacer()
                // the app's own row: the lab's 64-point tiles in one row that runs past the edge and fades there (the owner's
                // choice of 2026-12-03 over PHN-772's chips; Android's the same); the words as typed (no text field drawn)
                PhoneComposer(placeholder: "Add a note or just send", onSend: {}, onAttach: {},
                              attachments: AnyView(AttachmentRow { chip("IMG-20261118-WA0011.jpg", 2_400_000) }))
                PhoneComposer(placeholder: "Add a note or just send", typed: "Rename these by date", onSend: {}, onAttach: {},
                              attachments: AnyView(AttachmentRow {
                                  chip("Lease agreement.pdf", 1_100_000)
                                  chip("IMG_2041.jpg", 3_200_000)
                                  chip("Budget 2027.xlsx", 84_000)
                              }))
            }
            .padding(.horizontal, 16).padding(.bottom, 40)
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
        Snapshot.assert(view, size: PhoneInsets.labSize, path: "components/composer-files-noon.png")
    }

    // decision: PHN-691
    func testMessagesWithFilesOnTheirWay() {
        let view = PhoneScreen(moment: .lab(22.5), glide: false) {
            VStack(spacing: 18) {
                FilesMessage(files: [(name: "IMG_2041.jpg", detail: "3.2 MB", thumbnail: nil), (name: "IMG_2042.jpg", detail: "2.9 MB", thumbnail: nil)],
                             text: "Here are the photos from the site", status: nil, bad: false, actions: [],
                             upload: .init(fractions: [nil, 0.44], words: { "Sending to your Mac · \(Int($0 * 100))%" }, stopLabel: "Cancel", stop: {}))
                FilesMessage(files: [(name: "Lease agreement.pdf", detail: "1.1 MB", thumbnail: nil)], text: "And the lease",
                             status: "Files wait for a direct connection or your own relay", bad: false,
                             actions: [("Send text only", {}), ("Remove", {})], quiet: ["Remove"])
                FilesMessage(files: [(name: "Scan 3.pdf", detail: "640 KB", thumbnail: nil)], text: "",
                             status: "Not sent: FERB closed before it was sent", bad: true, actions: [("Try again", {}), ("Remove", {})], quiet: ["Remove"])
                Spacer()
            }
            .padding(.horizontal, 16).padding(.top, 80)
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
        Snapshot.assert(view, size: PhoneInsets.labSize, path: "components/files-messages-night.png")
    }

    // MARK: the connection control and its sheet (kb PHN-751, PHN-752)

    private func controls(_ hour: Double) -> some View {
        PhoneScreen(moment: .lab(hour), glide: false) {
            VStack(spacing: 22) {
                ForEach([LinkMark.connecting, .direct, .ownRelay, .sharedRelay, .unreachable], id: \.self) { m in
                    TopBar(chosen: .chat, waiting: nil, onTab: { _ in }, onProfile: {})
                        .environment(\.connection, Connection(mark: m, label: "\(m)", onClick: {}))
                }
                Spacer()
            }
            .padding(.top, 20)
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
    }

    // decision: PHN-801
    func testTheConnectionControlAtDawnNoonAndNight() {
        Snapshot.assert(controls(6.1), size: PhoneInsets.labSize, path: "components/connection-dawn.png")
        Snapshot.assert(controls(12.5), size: PhoneInsets.labSize, path: "components/connection-noon.png")
        Snapshot.assert(controls(22.5), size: PhoneInsets.labSize, path: "components/connection-night.png")
    }

    private func sheet(_ mark: LinkMark, _ state: String, path: String?, reason: String?, relay: RelayCopy?, tryAgain: Bool) -> some View {
        PhoneScreen(moment: .lab(22.5), glide: false) {
            ConnectionSheet(mac: "Your Mac", mark: mark, state: state, path: path, reason: reason, relay: relay,
                            tryAgain: tryAgain ? "Try again" : nil, onTryAgain: {}, more: "More on the Mac tab", onMore: {}, onClose: {})
        }
        .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
        .stillMotion()
    }

    /// While it connects there is no Try again (the redesign's phonemore.sheet.connection: the mark is the spinner and the
    /// words say it is connecting); Try again only when the Mac can't be reached.
    // decision: PHN-752, APP-1161
    func testTheConnectionSheet() {
        Snapshot.assert(sheet(.connecting, "Connecting to your Mac…", path: nil, reason: nil, relay: nil, tryAgain: false),
                        size: PhoneInsets.labSize, path: "components/connection-sheet-connecting.png")
        Snapshot.assert(sheet(.sharedRelay, "Connected", path: "Through the shared relay", reason: nil, relay: LabSample.relay, tryAgain: false),
                        size: PhoneInsets.labSize, path: "components/connection-sheet-shared.png")
        Snapshot.assert(sheet(.unreachable, "Can't reach your Mac", path: nil, reason: "Your Mac didn't answer. It may be asleep or off the network.",
                              relay: nil, tryAgain: true), size: PhoneInsets.labSize, path: "components/connection-sheet-unreachable.png")
    }

    /// Owner 2026-12-04, of the bold task name at a card's top: "ofc remove it" (APP-1187), and, shown how a request looked
    /// before the redesign, "yeah its good" (APP-1188): no row at a card's top; how far it got is a line at its bottom.
    // decision: APP-1187, APP-1188
    func testACardHasNoTopRow() {
        let words = SlipWords()
        XCTAssertNil(PhoneSlip<EmptyView, EmptyView, EmptyView>.progress(.done, words: words, partsNotDone: nil))
        XCTAssertNil(PhoneSlip<EmptyView, EmptyView, EmptyView>.progress(.working(done: 0, total: 1, line: "Running a command"), words: words, partsNotDone: nil))
        XCTAssertEqual(PhoneSlip<EmptyView, EmptyView, EmptyView>.progress(.working(done: 1, total: 3, line: nil), words: words, partsNotDone: nil), "1 of 3")
        XCTAssertEqual(PhoneSlip<EmptyView, EmptyView, EmptyView>.progress(.done, words: words, partsNotDone: (1, 2)), "1 of 2 done")
        func height<V: View>(_ view: V) -> CGFloat {
            Snapshot.render(view.frame(width: 360).stillMotion(), size: nil).size.height
        }
        let bare = Text("Which phone?").phone(.body, .white).padding(16).frame(maxWidth: .infinity, alignment: .leading)
        for state: SlipState in [.done, .failed(nil)] {
            let card = PhoneSlip("Pair phone with ADB", state: state) { EmptyView() } outcome: {
                Text("Which phone?").phone(.body, .white)
            } foot: { EmptyView() }
            XCTAssertEqual(height(card), height(bare), accuracy: 0.5, "nothing at its top: \(state)")
        }
    }

    /// The pixels near FERB's green (Lamp.green, 0x60DB89) in `view`, drawn still.
    private func greens<V: View>(_ view: V) -> Int {
        let p = Snapshot.pixels(Snapshot.render(view.frame(width: 360).stillMotion(), size: nil).cgImage!)
        var n = 0
        for i in stride(from: 0, to: p.bytes.count, by: 4) where p.bytes[i + 3] > 200 {
            let r = Int(p.bytes[i]), g = Int(p.bytes[i + 1]), b = Int(p.bytes[i + 2])
            if abs(r - 0x60) < 40 && abs(g - 0xDB) < 40 && abs(b - 0x89) < 40 { n += 1 }
        }
        return n
    }

    /// Owner 2026-12-04: "remove this green tick from phone and mac app both. i dont want it anywhere" (a finished
    /// request's card, its title with a green tick at the right): a request that ended well has its title alone at its
    /// head; one that ended with parts not done still says so.
    // decision: APP-1185
    func testAFinishedRequestsHeadIsItsTitleAlone() {
        let done = PhoneSlip("A table for Thursday", state: .done) { EmptyView() } outcome: { EmptyView() } foot: { EmptyView() }
        XCTAssertEqual(greens(done), 0, "no green tick at a finished request's head")
        let ticked = HStack { Text("A table for Thursday"); Tick(size: 14, color: Lamp.green) }.padding(16).background(PhoneTone.ferb)
        XCTAssertGreaterThan(greens(ticked), 10, "the count sees a green tick where there is one")
    }
}
#endif
