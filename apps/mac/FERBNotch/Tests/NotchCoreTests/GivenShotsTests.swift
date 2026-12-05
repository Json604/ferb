import AppKit
import AVFoundation
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// What the owner gives FERB, as FERB.app draws it (APP-1192: re.given.paste, re.given.sent, re.given.many,
/// re.given.open, re.given.drop), for the owner to compare with the lab's pictures. Each is the real view over the real
/// model, drawn off screen over FERB's black into the folder FERB_REDESIGN_SHOTS names, called like the lab's pictures.
/// Invented data only. Nothing is compared here: the Mac keeps no pixel goldens.
@MainActor
final class GivenShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_REDESIGN_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
    }

    static let address = "https://lanternkitchen.example/menus/autumn?utm_source=share&ref=maya"
    static let booking = "Booked. Lantern Kitchen, Thursday at 8 pm."

    private func model(_ name: String) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-given-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        return model
    }

    /// Invented files: two pictures, a twelve-page PDF, a big film, a Sketch file, a folder.
    private func files() throws -> (photo: URL, dusk: URL, pdf: URL, clip: URL, sketch: URL, folder: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-given-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func picture(_ name: String, _ top: NSColor, _ bottom: NSColor) throws -> URL {
            let image = NSImage(size: CGSize(width: 1200, height: 900), flipped: false) { rect in
                NSGradient(starting: top, ending: bottom)?.draw(in: rect, angle: -90)
                NSColor.white.withAlphaComponent(0.85).setFill()
                NSBezierPath(ovalIn: CGRect(x: 780, y: 560, width: 160, height: 160)).fill()
                return true
            }
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let url = dir.appendingPathComponent(name)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
            return url
        }
        let photo = try picture("IMG_2041.png", .systemTeal, .systemYellow)
        let dusk = try picture("Back room.png", .systemPurple, .systemOrange)
        let pdf = dir.appendingPathComponent("Lease agreement.pdf")
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for page in 0..<12 {
            context.beginPDFPage(nil)
            context.setFillColor(NSColor.black.withAlphaComponent(0.7).cgColor)
            context.fill(CGRect(x: 60, y: 740, width: 300, height: 26))
            for line in 0..<18 {
                context.setFillColor(NSColor.black.withAlphaComponent(0.2).cgColor)
                context.fill(CGRect(x: 60, y: 690 - line * 30, width: line % 4 == 3 ? 260 : 470, height: 8))
            }
            _ = page
            context.endPDFPage()
        }
        context.closePDF()
        try (data as Data).write(to: pdf)
        let clip = dir.appendingPathComponent("Site visit.mov")
        try Data(repeating: 1, count: 4_000).write(to: clip)
        let sketch = dir.appendingPathComponent("Sign outside.sketch")
        try Data(repeating: 2, count: 64_000).write(to: sketch)
        let folder = dir.appendingPathComponent("Site photos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in 0..<24 { try Data(repeating: 3, count: 90_000).write(to: folder.appendingPathComponent("p\(n).jpg")) }
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return (photo, dusk, pdf, clip, sketch, folder)
    }

    /// A link held in the composer as pasting one does, in the phase given.
    @discardableResult
    private func holdLink(_ model: NotchModel, _ phase: GivenLinkPages.Phase, picture: NSImage? = nil) -> UUID {
        model.holdPaste(Self.address, at: 0)
        let id = model.heldPastes.last!.id
        model.heldLinks.insert(id)
        GivenLinkPages.shared.set(Self.address, GivenLinkPages.Page(
            phase: phase, site: "lanternkitchen.example", title: phase == .read ? "Autumn menu" : nil,
            summary: phase == .read ? "Small plates from the wood oven, a set menu for groups of six or more, and the back room for private dinners." : nil,
            picture: picture))
        return id
    }

    private func answered(_ model: NotchModel) {
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: "Find a table for four on Thursday at 8.", sources: [], date: Date().addingTimeInterval(-300))
        archive.finish(id: id, answer: Self.booking, status: "done", artifacts: [])
        model.savedConversation = archive
    }

    // MARK: re.given.paste

    func testPastingALink() throws {
        let pasted = model("paste-pasted")
        pasted.session.draft = Self.address
        try open(pasted, "re.given.paste--pasted")

        let recognised = model("paste-recognised")
        holdLink(recognised, .reading)
        try open(recognised, "re.given.paste--recognised")

        let read = model("paste-read")
        holdLink(read, .read)
        try open(read, "re.given.paste--page-read")

        let words = model("paste-words")
        holdLink(words, .read)
        words.session.draft = "Can you book a table here for Thursday at 8?"
        try open(words, "re.given.paste--with-your-words")

        let unread = model("paste-unread")
        holdLink(unread, .unread)
        unread.session.draft = "Can you book a table here for Thursday at 8?"
        try open(unread, "re.given.paste--couldn’t-read-the-page")

        let stay = model("paste-stay")
        holdLink(stay, .read)
        stay.session.draft = "Sam can’t make it before 8, so ask for 8:30 instead."
        try open(stay, "re.given.paste--words-stay-words")
    }

    // MARK: re.given.sent

    func testYourSentMessage() throws {
        let f = try files()
        GivenLinkPages.shared.set(Self.address, GivenLinkPages.Page(phase: .read, site: "lanternkitchen.example",
                                                                     title: "Autumn menu"))
        func sent(_ model: NotchModel, _ words: String, _ sources: [URL], links: Bool) -> UUID {
            var archive = ConversationArchive()
            let id = UUID()
            let request = links ? Self.address + "\n" + words : words
            archive.begin(id: id, request: request, sources: sources, date: Date().addingTimeInterval(-60))
            if links { archive.give(id: id, [.link(Self.address)]) }
            model.savedConversation = archive
            return id
        }
        let with = model("sent-with")
        _ = sent(with, "Can you book a table here for Thursday at 8?", [f.pdf], links: true)
        try open(with, "re.given.sent--with-words")

        let sending = model("sent-sending")
        let id = sent(sending, "Everything from the site visit.", [f.photo, f.clip, f.pdf], links: false)
        sending.sendingTurns.insert(id)
        try open(sending, "re.given.sent--still-sending")

        let failed = model("sent-failed")
        let gone = sent(failed, "Everything from the site visit.", [f.photo, f.clip, f.pdf], links: false)
        failed.unsentTurns[gone] = "FERB isn’t running, so your message wasn’t sent."
        try open(failed, "re.given.sent--couldn’t-send")

        let alone = model("sent-alone")
        _ = sent(alone, "", [], links: true)
        try open(alone, "re.given.sent--one-thing-alone")

        let paste = model("sent-paste")
        var archive = ConversationArchive()
        let pid = UUID()
        let long = (0..<48).map { "Line \($0 + 1) of the notes before Thursday: the venue changed and we need the projector." }
            .joined(separator: "\n")
        archive.begin(id: pid, request: "Tidy these notes.\n" + long, sources: [], date: Date())
        archive.give(id: pid, [.paste(long)])
        paste.savedConversation = archive
        try open(paste, "re.given.sent--a-long-paste")
    }

    /// His message from his picture (2026-12-05): a screen recording and two links, in the chat at its narrowest and at
    /// a wide width; every tile inside his blue (APP-1232).
    func testHisVideoAndTwoLinksFitTheBubble() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-given-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let clip = dir.appendingPathComponent("Screen Recording 2026-12-05 at 11.42.07 AM.mov")
        try writeTestMovie(to: clip, seconds: 3)
        let youtube = MessageBoxesFitTests.youtube, x = MessageBoxesFitTests.x
        GivenLinkPages.shared.set(youtube, GivenLinkPages.Page(phase: .unread, site: "www.youtube.com"))
        GivenLinkPages.shared.set(x, GivenLinkPages.Page(phase: .unread, site: "x.com"))
        for (width, name) in [(360, "narrow"), (640, "wide")] as [(CGFloat, String)] {
            let model = model("fit-\(name)")
            model.resizePanel(width: width, transcriptHeight: 300)
            var archive = ConversationArchive()
            let id = UUID()
            archive.begin(id: id, request: youtube + "\n" + x, sources: [clip], date: Date().addingTimeInterval(-60))
            archive.give(id: id, [.link(youtube), .link(x)])
            model.savedConversation = archive
            GivenFileFacts.shared.load(clip)
            for _ in 0..<20 where GivenFileFacts.shared.facts(clip)?.length == nil {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            try open(model, "re.given.sent--video-and-two-links-\(name)")
        }
    }

    // MARK: re.given.open

    func testLookingBeforeSending() throws {
        let f = try files()
        func composer(_ name: String) -> NotchModel {
            let model = model(name)
            answered(model)
            model.session.attach([f.photo, f.pdf])
            model.session.draft = "Check the lease allows a sign outside."
            return model
        }
        // a picture, a document or a link waiting here opens as a sent one does (the viewer's box over the chat,
        // FileViewerShotsTests; the browser): only a long paste opens above the row, to edit
        let paste = composer("open-paste")
        paste.holdPaste((0..<48).map { "Hi all, a few notes before Thursday, line \($0 + 1)." }.joined(separator: "\n"), at: 0)
        paste.toggleShownPaste(paste.heldPastes.last!.id)
        try open(paste, "re.given.open--a-long-paste")

        // the chat at its narrowest, a paste with a long unbroken line and a long name beside it: nothing runs wider
        // than the chat or pushes it sideways
        let narrow = composer("open-paste-narrow")
        narrow.availableSurfaceSize = CGSize(width: 360, height: 900)
        narrow.holdPaste(String(repeating: "https://lanternkitchen.example/menus/autumn/", count: 6) + "\n"
                         + (0..<40).map { "Line \($0 + 1) of the brief." }.joined(separator: "\n"), at: 0)
        narrow.toggleShownPaste(narrow.heldPastes.last!.id)
        try open(narrow, "re.given.open--a-long-paste-narrow")
    }

    // MARK: re.given.drop

    private final class Arriving: PromisedFile {
        let name: String?
        init(_ name: String) { self.name = name }
        func receive(into folder: URL, arrived: @escaping @MainActor (Result<URL, Error>) -> Void) {}
    }

    func testDroppedOnTheNotch() throws {
        let f = try files()
        let begins = model("drop-begins")
        begins.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        try closed(begins, "re.given.drop--a-drag-begins")

        let over = model("drop-over")
        over.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        over.isDropTarget = true
        try closed(over, "re.given.drop--over-ferb")

        let refused = model("drop-refused")
        refused.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        refused.session.beginVoicePreview()
        refused.session.collapse()
        try closed(refused, "re.given.drop--refused")

        let dropped = model("drop-dropped")
        answered(dropped)
        _ = dropped.drop(DroppedItems(files: [f.photo], promises: [Arriving("Lease agreement.pdf"), Arriving("Site photos")]))
        try open(dropped, "re.given.drop--dropped")
    }

    /// The drop place the closed notch grows, as it sits on the Mac: the notch's own backdrop (its tint; the frost's
    /// blur isn't drawn off screen) over a dusk desktop, so what is black and what lets the desktop through shows. Over
    /// FERB's black (above) the two look alike. One thing as well as three: the owner's own drag carried one.
    // decision: APP-1212
    func testTheDropPlaceOnTheDesktop() throws {
        let f = try files()
        let begins = model("desk-begins")
        begins.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        try onDesktop(begins, "re.given.drop--a-drag-begins,-on-the-desktop")

        let over = model("desk-over")
        over.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        over.isDropTarget = true
        try onDesktop(over, "re.given.drop--over-ferb,-on-the-desktop")

        let refused = model("desk-refused")
        refused.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        refused.session.beginVoicePreview()
        refused.session.collapse()
        try onDesktop(refused, "re.given.drop--refused,-on-the-desktop")

        let one = model("desk-one")
        one.dropWell = DropWellState(count: 1, files: [f.pdf])
        try onDesktop(one, "re.given.drop--one-thing,-on-the-desktop")

        let onePicture = model("desk-one-over")
        onePicture.dropWell = DropWellState(count: 1, files: [f.dusk])
        onePicture.isDropTarget = true
        try onDesktop(onePicture, "re.given.drop--one-picture,-over-ferb,-on-the-desktop")
    }

    /// The closed notch as the panel stacks it (PanelCoordinator.configurePanel): the backdrop, SwiftUI's host in it,
    /// docked under the camera at the top of a dusk desktop.
    private func onDesktop(_ model: NotchModel, _ name: String) throws {
        let presentation = NotchPresentation()
        presentation.cutoutHeight = model.cutoutHeight
        let size = model.surfaceSize
        let panel = CGSize(width: size.width + 16, height: size.height + 12)
        let canvas = CGSize(width: 560, height: size.height + 80)
        let desktop = DuskDesktop(frame: CGRect(origin: .zero, size: canvas))
        let backdrop = presentation.backdrop
        backdrop.docked = model.isNotchDocked
        backdrop.frame = CGRect(x: (canvas.width - panel.width) / 2, y: 0, width: panel.width, height: panel.height)
        desktop.addSubview(backdrop)
        let host = NSHostingView(rootView: NotchView(model: model, presentation: presentation).environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: .darkAqua)
        host.sizingOptions = []
        host.frame = backdrop.bounds
        backdrop.addSubview(host)
        let window = NSWindow(contentRect: desktop.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = desktop                                  // never ordered front
        presentation.destination = CGPoint(x: 8, y: 0)
        presentation.present(size: size, expanded: true, animate: false) {}
        for _ in 0..<10 {
            desktop.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let rep = try XCTUnwrap(desktop.bitmapImageRepForCachingDisplay(in: desktop.bounds), name)
        desktop.cacheDisplay(in: desktop.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(window) {}
    }

    /// An invented dusk desktop, as the lab's stage has it: deep blue at the top, warming further down.
    private final class DuskDesktop: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSGradient(colorsAndLocations: (NSColor(red: 0.07, green: 0.06, blue: 0.16, alpha: 1), 0),
                       (NSColor(red: 0.22, green: 0.13, blue: 0.32, alpha: 1), 0.55),
                       (NSColor(red: 0.55, green: 0.27, blue: 0.36, alpha: 1), 1))?
                .draw(in: bounds, angle: 90)
        }
    }

    /// The drop place over the open chat (owner, after APP-930:"a crop only box that opens on teh same height no matter
    /// wiht ferb chat thign??? it comes forward whenver im dragging???"), what a drop leaves, and words and a link dropped.
    // decision: APP-1212
    func testTheDropPlaceWithTheChatOpen() throws {
        let f = try files()
        let open = model("drop-open")
        answered(open)
        open.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        try self.open(open, "re.given.drop--a-drag-begins,-chat-open")

        let overOpen = model("drop-over-open")
        answered(overOpen)
        overOpen.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        overOpen.isDropTarget = true
        try self.open(overOpen, "re.given.drop--over-ferb,-chat-open")

        let refusedOpen = model("drop-refused-open")
        refusedOpen.dropWell = DropWellState(count: 3, files: [f.photo, f.pdf, f.folder])
        refusedOpen.expand()
        refusedOpen.session.beginVoicePreview()
        try self.open(refusedOpen, "re.given.drop--refused,-chat-open")

        let here = model("drop-here")
        answered(here)
        _ = here.drop(DroppedItems(files: [f.photo, f.pdf, f.folder]))
        for url in [f.photo, f.pdf, f.folder] { GivenFileFacts.shared.load(url) }
        let until = Date().addingTimeInterval(10)
        while Date() < until, [f.photo, f.pdf, f.folder].contains(where: { GivenFileFacts.shared.facts($0) == nil }) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        try self.open(here, "re.given.drop--all-here")

        let words = model("drop-words")
        answered(words)
        GivenLinkPages.shared.set(Self.address, GivenLinkPages.Page(phase: .read, site: "lanternkitchen.example",
                                                                     title: "Autumn menu"))
        _ = words.drop(DroppedItems(words: ["Tables of six or more need a card to hold the booking.", Self.address]))
        try self.open(words, "re.given.drop--words-and-a-link-dropped")
    }

    // MARK: re.given.kinds, re.given.inuse (words that wholly are a place, a time, a person, a number, a colour)

    private func held(_ model: NotchModel, _ texts: [String]) {
        for text in texts { model.holdPaste(text, at: (model.session.draft as NSString).length) }
    }

    func testTheNewKindsInTheComposer() throws {
        let f = try files()
        let dir = f.photo.deletingLastPathComponent()

        let place = model("inuse-place")
        held(place, ["14 Wharf Street, London SE1 2BX", "Thu 10 Dec, 8pm"])
        place.session.draft = "Book a table for four here."
        try open(place, "re.given.inuse--a-place-and-a-time")

        let card = dir.appendingPathComponent("Maya Chen.vcf")
        try "BEGIN:VCARD\nVERSION:3.0\nN:Chen;Maya;;;\nFN:Maya Chen\nEMAIL:maya@studio.example\nTEL;TYPE=CELL:+44 7700 900456\nEND:VCARD\n"
            .write(to: card, atomically: true, encoding: .utf8)
        let guests = dir.appendingPathComponent("Guests.csv")
        try ("Name,Email,Diet,Table\n" + (1...12).map { "Guest \($0),guest\($0)@studio.example,none,\($0 % 3 + 1)" }
            .joined(separator: "\n")).write(to: guests, atomically: true, encoding: .utf8)
        for url in [card, guests] { GivenFileFacts.shared.load(url) }
        let until = Date().addingTimeInterval(10)
        while Date() < until, GivenFileFacts.shared.facts(card) == nil || GivenFileFacts.shared.facts(guests) == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        let person = model("inuse-person")
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: "Book Lantern Kitchen for four on Thursday at 8.", sources: [], date: Date().addingTimeInterval(-300))
        archive.finish(id: id, answer: "Booked. Lantern Kitchen, Thursday at 8 pm, a table for four.", status: "done", artifacts: [])
        person.savedConversation = archive
        person.session.attach([card])
        held(person, ["+44 7700 900123"])
        person.session.draft = "Add these two to Thursday and send them both the address."
        try open(person, "re.given.inuse--a-person-and-a-number")

        let list = model("inuse-list")
        list.session.attach([guests])
        held(list, ["#2F6F5E"])
        list.session.draft = "Yes, one for everyone on this list, in this green."
        try open(list, "re.given.inuse--a-list-and-a-colour")

        let mail = model("inuse-mail")
        held(mail, ["bookings@lanternkitchen.example", "rgb(47, 111, 94)"])
        mail.session.draft = "Ask them for place cards in this green."
        try open(mail, "re.given.inuse--an-email-address-and-a-colour")

        // In his message, on his blue (re.given.kinds "Any mix, one row", IN YOUR MESSAGE)
        let sent = model("kinds-sent")
        var sentArchive = ConversationArchive()
        let sid = UUID()
        let things = ["14 Wharf Street, London SE1 2BX", "Thu 10 Dec, 8pm"]
        sentArchive.begin(id: sid, request: things.joined(separator: "\n") + "\nEveryone on the list, at this place, Thursday.",
                          sources: [guests], date: Date())
        sentArchive.give(id: sid, things.map(GivenItem.paste))
        sent.savedConversation = sentArchive
        try open(sent, "re.given.kinds--any-mix,-one-row")
    }

    // MARK: re.given (things waiting in the composer: every name card one width, a picture its square)

    func testThingsWaitingAreOneWidth() throws {
        let f = try files()
        let dir = f.photo.deletingLastPathComponent()
        // four invented folders whose names and lines are of different lengths
        let folders = try [("Site photos", 24), ("Receipts", 8), ("Venue plans for Thursday night", 120), ("Menus", 3)].map { name, count in
            let folder = dir.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for n in 0..<count { try Data(repeating: 4, count: 30_000 * (n % 5 + 1)).write(to: folder.appendingPathComponent("f\(n).jpg")) }
            return folder
        }
        for url in folders + [f.pdf, f.photo] { GivenFileFacts.shared.load(url) }
        let until = Date().addingTimeInterval(10)
        while Date() < until, (folders + [f.pdf]).contains(where: { GivenFileFacts.shared.facts($0) == nil }) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        let four = model("one-width-folders")
        answered(four)
        four.session.attach(folders)
        four.session.draft = "Tidy these for Thursday."
        try open(four, "re.given--four-folders")

        let mix = model("one-width-mix")
        answered(mix)
        mix.session.attach([folders[2], f.pdf, f.photo])
        holdLink(mix, .unread)
        mix.session.draft = "Book this place for Thursday at 8 and check the lease allows a sign outside."
        try open(mix, "re.given--a-folder,-a-pdf,-a-picture-and-a-link")

        // each row whole, wide enough that nothing scrolls out of sight
        for (model, name) in [(four, "re.given--four-folders,-the-whole-row"), (mix, "re.given--a-mix,-the-whole-row")] {
            let row = ComposerThingRow(model: model).frame(width: 860).padding(12)
                .background(Tone.fill1, in: Radius.shape(Radius.surface)).frame(width: 900, height: 110)
            try draw(row, size: CGSize(width: 900, height: 110), name: name) {}
        }
    }

    // MARK: re.notch.trouble (a message sent while FERB can't be reached)

    func testAMessageWaitsForFERB() throws {
        let waits = model("trouble-offline")
        var archive = ConversationArchive()
        let first = UUID(), second = UUID()
        archive.begin(id: first, request: "Find a table for four on Thursday at 8, near the office, and book it.",
                      sources: [], date: Date().addingTimeInterval(-120))
        archive.finish(id: first, answer: Self.booking, status: "done", artifacts: [])
        archive.begin(id: second, request: "And remind me to call Maya at 5.", sources: [], date: Date())
        waits.savedConversation = archive
        waits.sendingTurns.insert(second)
        waits.waitingTurns = [second]
        waits.watchesConnection = true
        waits.daemonLink.succeeded()
        waits.daemonLink.failed(unreachable: true)
        waits.daemonLink.failed(unreachable: true)
        try open(waits, "re.notch.trouble--offline,-a-message-waits")
    }

    // MARK: re.given.kinds (the kinds read from the file: a sound, a table)

    func testKindsFromTheFile() throws {
        let f = try files()
        let dir = f.photo.deletingLastPathComponent()
        let memo = dir.appendingPathComponent("Voice memo.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000 * 48))
        buffer.frameLength = 8000 * 48
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<Int(buffer.frameLength) {
            let t = Double(index) / 8000
            samples[index] = Float(sin(t * 2 * .pi * 220) * (0.2 + 0.8 * abs(sin(t * 1.7))))
        }
        do {    // the file is finished (its header written) when the writer goes away
            let file = try AVAudioFile(forWriting: memo, settings: format.settings)
            try file.write(from: buffer)
        }
        let guests = dir.appendingPathComponent("Guests.csv")
        try ("Name,Email,Diet,Table\n" + (1...12).map { "Guest \($0),guest\($0)@studio.example,none,\($0 % 3 + 1)" }
            .joined(separator: "\n")).write(to: guests, atomically: true, encoding: .utf8)
        for url in [memo, guests] { GivenFileFacts.shared.load(url) }
        let until = Date().addingTimeInterval(10)
        while Date() < until, GivenFileFacts.shared.facts(memo) == nil || GivenFileFacts.shared.facts(guests) == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let kinds = model("kinds")
        kinds.session.attach([memo, guests, f.folder])
        kinds.session.draft = "Here’s everything for Thursday."
        try open(kinds, "re.given.kinds--from-the-file")
    }

    // MARK: Drawing (as NotchRedesignShotsTests draws)

    private func open(_ model: NotchModel, _ name: String) throws {
        model.expand()
        let presentation = NotchPresentation()
        let size = CGSize(width: model.bodyWidth, height: model.cutoutHeight + model.bodyHeight)
        let canvas = CGSize(width: size.width + 16, height: size.height + 12)
        presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
        try draw(NotchView(model: model, presentation: presentation), size: canvas, name: name) {
            presentation.present(size: size, expanded: true, animate: false) {}
        }
    }

    private func closed(_ model: NotchModel, _ name: String) throws {
        let presentation = NotchPresentation()
        let size = model.surfaceSize
        let canvas = CGSize(width: max(size.width, 440) + 16, height: size.height + 12)
        presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
        try draw(NotchView(model: model, presentation: presentation), size: canvas, name: name) {
            presentation.present(size: size, expanded: true, animate: false) {}
        }
    }

    private func draw<V: View>(_ view: V, size: CGSize, name: String, prepare: () -> Void) throws {
        let root = view.environment(\.colorScheme, .dark).background(Color.black)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .darkAqua)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = host                                     // never ordered front
        prepare()
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), name)
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(window) {}
    }
}
