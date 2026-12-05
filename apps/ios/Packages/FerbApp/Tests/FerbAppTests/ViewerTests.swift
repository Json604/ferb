#if canImport(UIKit)
@testable import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import PDFKit
import SwiftUI
import UIKit
import XCTest
@testable import FerbAppUI

/// The chat's viewer (the owner, 2026-12-05: "a smooth curved box on teh chat view only ... the smae viewer in phone
/// apps too ... i wanna see evey sent/attached all"; Android's ViewerTest): a tap on a thing in the chat opens it in
/// the chat's own box, its bytes come the way the phone already fetches files, and closing it tidies what it fetched.
@MainActor
final class ViewerTests: XCTestCase {
    private var rig: Rig!
    private var phone: FakePhone { rig.phone }
    private var session: Session { rig.session }

    override func setUp() async throws {
        rig = Rig()
        session.unlocked()
        session.foreground(true)
    }

    override func tearDown() async throws { rig.tearDown() }

    // decision: PHN-113, PHN-515
    func testATapOnHisSentPictureOpensItInTheChatsViewerFetchedOffTheFilesTabAndCloseClearsIt() async throws {
        let m = rig.model()
        phone.fetchBytes = Self.png()
        // the bubble's tap (Tabs.swift SentThingsBubble onThing) calls this
        m.view(.macFile(path: "/Users/someone/Desktop/Venue.png", name: "Venue.png", size: Int64(phone.fetchBytes.count)))
        let v = try XCTUnwrap(m.viewer)
        XCTAssertEqual(v.kind, .picture)
        await eventually("the picture comes") { m.viewerFile?.phase == .done }
        let t = try XCTUnwrap(m.viewerFile)
        XCTAssertTrue(t.viewer)
        XCTAssertTrue(phone.calls.contains("fetch:/Users/someone/Desktop/Venue.png@0:false"), "\(phone.calls)")
        XCTAssertTrue(groups(m.transfers.list).isEmpty, "a viewer's fetch is never on the Files tab")
        guard case .picture = ViewerShown.of(v, model: m).body else { return XCTFail("the picture is drawn") }
        m.closeViewer()
        XCTAssertNil(m.viewer)
        XCTAssertTrue(FileManager.default.fileExists(atPath: t.local), "a finished fetch stays in the cache till the lock")
        // opened again: the same copy, nothing fetched twice
        let fetches = phone.calls.filter { $0.hasPrefix("fetch:") }.count
        m.view(.macFile(path: "/Users/someone/Desktop/Venue.png", name: "Venue.png"))
        XCTAssertEqual(m.viewerFile?.key, t.key)
        XCTAssertEqual(phone.calls.filter { $0.hasPrefix("fetch:") }.count, fetches)
    }

    // decision: PHN-11, PHN-121
    func testAKeyPlacesFileAsksForFaceIdAndGoesWhenTheViewerCloses() async throws {
        let m = rig.model()
        m.view(.macFile(path: "/Users/someone/.ssh/notes.txt", name: "notes.txt", size: 10, closed: true))
        await eventually("the fetch") { m.viewerFile?.phase == .done }
        let t = try XCTUnwrap(m.viewerFile)
        XCTAssertTrue(t.keyPlace)
        XCTAssertEqual(rig.prompts.signers.map(\.kind), [.strong])
        XCTAssertTrue(phone.calls.contains("fetch:/Users/someone/.ssh/notes.txt@0:true"))
        m.closeViewer()
        XCTAssertNil(m.viewer)
        XCTAssertTrue(m.transfers.list.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.local))
    }

    func testClosingWhileItComesStopsTheFetchAndDropsItsPart() async throws {
        let m = rig.model()
        phone.fetchGate = Latch()
        m.view(.macFile(path: "/Users/someone/Movies/Talk.mov", name: "Talk.mov", size: 10))
        await eventually("under way") { (m.viewerFile?.done ?? 0) > 0 }
        guard case .fetching = ViewerShown.of(try XCTUnwrap(m.viewer), model: m).body else { return XCTFail("the bar shows") }
        m.closeViewer()
        XCTAssertTrue(m.transfers.list.isEmpty)
        await eventually("cancelled") { !phone.cancelled.isEmpty }
    }

    func testWhatCantBeDrawnIsNotFetchedTillOpenWith() async throws {
        let m = rig.model()
        m.view(.macFile(path: "/Users/someone/Desktop/Archive.zip", name: "Archive.zip", size: 2_000_000))
        await settle()
        XCTAssertNil(m.viewerFile)
        XCTAssertFalse(phone.calls.contains { $0.hasPrefix("fetch:") })
        guard case .other(_, _, true, .idle) = ViewerShown.of(try XCTUnwrap(m.viewer), model: m).body else { return XCTFail("name, size, Open with") }
        m.viewerOpenWith()
        XCTAssertEqual(m.viewer?.sharing, true)
        await eventually("fetched for Open with") { m.viewerFile?.phase == .done }
        m.viewerShared()
        XCTAssertEqual(m.viewer?.sharing, false)
    }

    func testAGoneFileSaysSoAndOffersNothing() throws {
        let m = rig.model()
        m.view(.macFile(path: "/Users/someone/Desktop/Old.pdf", name: "Old.pdf", gone: true))
        XCTAssertNil(m.viewerFile)
        let shown = ViewerShown.of(try XCTUnwrap(m.viewer), model: m)
        XCTAssertEqual(shown.detail, L.s("given_gone"))
        guard case .other(_, _, false, _) = shown.body else { return XCTFail("no Open with for a gone file") }
    }

    func testHisPhonesOwnCopyAPasteAndAPdfAreDrawnStraightAway() throws {
        let m = rig.model()
        let dir = rig.root.appendingPathComponent("held")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text = dir.appendingPathComponent("notes.md")
        try Data("# Notes\nTwo lines".utf8).write(to: text)
        m.view(.held(path: text.path, name: "notes.md", size: 17))
        guard case .text(let words, false, false) = ViewerShown.of(try XCTUnwrap(m.viewer), model: m).body else { return XCTFail("its text") }
        XCTAssertEqual(words, "# Notes\nTwo lines")
        let pdf = dir.appendingPathComponent("Brief.pdf")
        try Self.pdf(pages: 3).write(to: pdf)
        m.view(.held(path: pdf.path, name: "Brief.pdf", size: 3000))
        guard case .pdf(let doc) = ViewerShown.of(try XCTUnwrap(m.viewer), model: m).body else { return XCTFail("its pages") }
        XCTAssertEqual(doc.pageCount, 3)
        let part = GivenPart(kind: .paste(first: "line one", lines: 2), at: 6..<23)
        m.view(ChatRowView.viewing(part, in: "Read: line one\nline two  please"))
        guard case .text(let pasted, _, _) = ViewerShown.of(try XCTUnwrap(m.viewer), model: m).body else { return XCTFail("the paste") }
        XCTAssertEqual(pasted, "line one\nline two")
        XCTAssertTrue(phone.calls.filter { $0.hasPrefix("fetch:") }.isEmpty, "nothing here is fetched")
    }

    // A picture FERB showed that the Mac no longer holds (it lives in the daemon's memory only, ORCH-807; a restart loses
    // it): its place with FERB.app's own line, as the Mac draws it (the owner, 2026-12-05: "on phone there is no error
    // message like this, shouldnt there be???"). Android's ViewerTest, the same.
    // decision: ORCH-807
    // decision: PHN-894, PHN-896
    func testAPictureTheMacNoLongerHoldsSaysSoWhereItWas() async {
        let m = rig.model()
        await m.askPictures(["pic-gone"])?.value
        XCTAssertTrue(phone.calls.contains("picture:pic-gone"))
        XCTAssertTrue(m.picturesGone.contains("pic-gone"))
        XCTAssertNil(m.answerPictures["pic-gone"])
        XCTAssertEqual(L.s("answer_picture_gone"), "This picture is no longer available.")
        var ui = AnswerUi(bubble: true, blocks: Present.richNow("Here is the back room."),
                          copy: "", note: nil, lines: [], details: [], sites: [], above: [], below: [], pages: [], files: [], statusWords: nil)
        ui.pictures = [PictureShown(id: "pic-gone", name: "The back room", window: false)]
        AppSnapshot.assert(ChatRowView(model: m, row: .answer(key: "a1:answer", ui: ui), today: 0, olderLoading: false)
                            .padding(16).frame(width: 390).background(Color(white: 0.85)),
                           size: nil, path: "app/viewer/answer-picture-gone.png")
    }

    // The owner, 2026-12-05: "i didnt wanted an abrupt open ... it shoudl be smooth expanded transition with curved
    // borders": half way out of the tile he tapped, the box is between the tile and the whole box, its corners between
    // the tile's and the box's, what it shows fading in.
    // decision: PHN-894, APP-1227
    func testTheBoxHalfWayOutOfItsTile() throws {
        let size = CGSize(width: 390, height: 700)
        let tile = CGRect(x: 134, y: 440, width: 240, height: 160)
        let image = try XCTUnwrap(UIImage(data: Self.png()))
        func frame(_ p: CGFloat) -> some View {
            ZStack {
                Color(white: 0.2)
                ViewerBox(shown: ViewerShown(name: "Venue.png", detail: "1.2 MB", body: .picture(image)), drag: .constant(0))
                    .modifier(Growing(p: p, from: tile, fromRadius: PhoneRadius.chip, drag: 0, size: size, reduce: false))
            }
            .frame(width: size.width, height: size.height)
        }
        AppSnapshot.assert(frame(0.5), size: size, path: "app/viewer/viewer-opening.png")
    }

    func testViewerOriginsGiveTheTappedThingOnce() {
        let o = ViewerOrigins()
        XCTAssertNil(o.take())
        o.tap("sent:m1:0")
        XCTAssertEqual(o.take(), "sent:m1:0")
        XCTAssertNil(o.take(), "the viewer takes it once")
        XCTAssertNil(o.frame("sent:m1:0"), "a thing never laid out has no place")
    }

    // decision: PHN-15, PHN-515
    func testTheLockClosesTheViewer() async {
        let m = rig.model()
        m.view(.pasted(text: "words", name: "words"))
        XCTAssertNotNil(m.viewer)
        session.lockNow()
        await eventually("closed with the lock") { m.viewer == nil }
    }

    // MARK: Pictures for the owner's look (FERB_VIEWER_SHOTS names the folder; nothing is written without it)

    func testViewerPictures() async throws {
        guard let shots = ProcessInfo.processInfo.environment["FERB_VIEWER_SHOTS"] else {
            throw XCTSkip("pictures only when FERB_VIEWER_SHOTS is set")
        }
        let folder = URL(fileURLWithPath: shots)
        let m = rig.model()
        let png = Self.png()
        let dir = rig.root.appendingPathComponent("held")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let held = dir.appendingPathComponent("Checklist.md")
        try Data("""
        # Offsite checklist

        - Book the room for twelve, with a day room
        - Send Maya the three venues with prices
        - Ask about vegetarian lunch
        - Projector and a long HDMI cable
        - Taxis back to the station at 6

        Notes from Tuesday's call: Hartwell House is free on the 14th, The Grove holds the date until Friday, \
        Coworth Park is booked. Keep the budget under £4,000 including travel.
        """.utf8).write(to: held)
        func page(_ name: String) {
            write(folder, name) {
                Self.chat(model: m) {
                    SentThingsBubble("Here are the venue photo, the brief and my list", things: [
                        SentThing(name: "Venue.png", detail: "1.2 MB", picture: true, image: png),
                        SentThing(name: "Offsite brief.pdf", detail: "3 pages · 48 KB"),
                        SentThing(name: "Checklist.md", detail: "1 KB"),
                        SentThing(name: "Archive.zip", detail: "2 MB"),
                    ])
                    FerbBubble("Got them. The Grove fits best: it holds the 14th until Friday.")
                }
            }
        }
        // before: the chat as it is, nothing open (today a tap on these did nothing)
        page("ios-chat--before")
        phone.fetchBytes = png
        m.view(.macFile(path: "/Users/someone/Desktop/Venue.png", name: "Venue.png", size: Int64(png.count)))
        await eventually("the picture") { m.viewerFile?.phase == .done }
        page("ios-viewer--picture")
        phone.fetchBytes = Self.pdf(pages: 3)
        m.view(.macFile(path: "/Users/someone/Documents/Offsite brief.pdf", name: "Offsite brief.pdf", size: Int64(phone.fetchBytes.count)))
        await eventually("the pdf") { m.viewerFile?.phase == .done }
        page("ios-viewer--pdf")
        m.view(.held(path: held.path, name: "Checklist.md", size: 412))
        page("ios-viewer--text")
        m.view(.macFile(path: "/Users/someone/Desktop/Archive.zip", name: "Archive.zip", size: 2_000_000))
        page("ios-viewer--cant-show")
        phone.fetchGate = Latch()
        phone.fetchBytes = Data(count: 4_000_000)
        m.view(.macFile(path: "/Users/someone/Movies/Talk.mov", name: "Talk.mov", size: 4_000_000))
        await eventually("under way") { (m.viewerFile?.done ?? 0) > 0 }
        page("ios-viewer--getting")
        m.closeViewer()
    }

    /// The chat's page as ChatView lays it: the tabs, the rows, the viewer over the rows' place, the composer.
    private static func chat<Rows: View>(model: AppModel, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(spacing: 0) {
            TopBar(chosen: .chat, waiting: nil, onTab: { _ in }, onProfile: {},
                   temporary: TemporaryToggle(on: false, label: "Temporary chat") {})
            ZStack {
                VStack(spacing: 12) { rows() }
                    .padding(.horizontal, 16).padding(.top, 56)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .overlay { ChatViewerHost(model: model) }
            PhoneComposer(placeholder: L.s("chat_placeholder")).padding(.horizontal, 16).padding(.bottom, PhoneInsets.lab.bottom + 8)
        }
    }

    private func write<V: View>(_ folder: URL, _ name: String, @ViewBuilder _ view: () -> V) {
        let size = PhoneInsets.labSize
        let content = PhoneScreen(moment: .lab(12.5), glide: false) { view() }
            .frame(width: size.width, height: size.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(size)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    /// An invented photo: a sky over hills and a house.
    static func png() -> Data {
        let r = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        return r.pngData { c in
            let g = c.cgContext
            let colors = [UIColor(red: 0.45, green: 0.68, blue: 0.93, alpha: 1).cgColor, UIColor(red: 0.98, green: 0.85, blue: 0.65, alpha: 1).cgColor]
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
            g.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: 420), options: [])
            UIColor(red: 0.30, green: 0.55, blue: 0.30, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: -200, y: 380, width: 900, height: 500)).fill()
            UIColor(red: 0.22, green: 0.45, blue: 0.25, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 350, y: 420, width: 700, height: 400)).fill()
            UIColor(red: 0.93, green: 0.90, blue: 0.84, alpha: 1).setFill()
            UIBezierPath(rect: CGRect(x: 300, y: 330, width: 200, height: 130)).fill()
            UIColor(red: 0.62, green: 0.25, blue: 0.20, alpha: 1).setFill()
            let roof = UIBezierPath()
            roof.move(to: CGPoint(x: 280, y: 335)); roof.addLine(to: CGPoint(x: 400, y: 260)); roof.addLine(to: CGPoint(x: 520, y: 335)); roof.close()
            roof.fill()
            UIColor(red: 1, green: 0.93, blue: 0.6, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 620, y: 60, width: 90, height: 90)).fill()
        }
    }

    /// An invented PDF of `pages` letter pages of words.
    static func pdf(pages: Int) -> Data {
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        return r.pdfData { c in
            for i in 0..<pages {
                c.beginPage()
                let title = i == 0 ? "Offsite brief" : "Offsite brief, page \(i + 1)"
                (title as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 28)])
                let body = String(repeating: "Twelve people, one day room, the 14th. Lunch for everyone, two vegetarian. A projector and a long cable. ", count: 9)
                (body as NSString).draw(in: CGRect(x: 60, y: 120, width: 492, height: 600), withAttributes: [.font: UIFont.systemFont(ofSize: 15)])
            }
        }
    }
}
#endif
