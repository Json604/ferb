import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import FERBNotch

/// FERB's own file viewer (owner, 2026-12-05: a click on a file opens it in FERB, superseding APP-1222's Finder click):
/// each kind gets its view, it opens inside the chat or page it was clicked in and never in a window, Esc closes it,
/// a picture zooms and comes back to fit.
@MainActor
final class FileViewerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-viewer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = folder!
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
    }

    // decision: APP-1222
    func testEachKindOfFileGetsItsView() {
        let text = { true }, binary = { false }
        let table: [(UTType?, FileViewKind)] = [
            (.png, .picture), (.heic, .picture), (.pdf, .pdf), (.quickTimeMovie, .video), (.mpeg4Movie, .video),
            (.mp3, .audio), (.plainText, .text(code: false)), (.pythonScript, .text(code: true)),
            (.json, .text(code: true)), (.swiftSource, .text(code: true)), (.commaSeparatedText, .text(code: true)),
            (.rtf, .richText), (.html, .other), (UTType(filenameExtension: "docx"), .other), (.zip, .other),
        ]
        for (type, kind) in table {
            XCTAssertEqual(FileViewKind.kind(type, size: 100, looksLikeText: binary), kind, type?.identifier ?? "none")
        }
        // a file of no known kind is text when it reads as text
        XCTAssertEqual(FileViewKind.kind(UTType(filenameExtension: "ferbconf"), size: 100, looksLikeText: text),
                       .text(code: false))
        XCTAssertEqual(FileViewKind.kind(nil, size: 100, looksLikeText: binary), .other)
        // a very large text file opens in Quick Look's preview instead of being laid out whole
        XCTAssertEqual(FileViewKind.kind(.plainText, size: FileViewKind.textLimit + 1, looksLikeText: text), .other)
        XCTAssertTrue(FileViewKind.looksLikeText(Data("plain words, ü".utf8).dropLast()))
        XCTAssertFalse(FileViewKind.looksLikeText(Data([0x50, 0x4B, 0x03, 0x00, 0x14])))
    }

    // decision: APP-1222
    /// Owner, 2026-12-05 ("i want a smooth curved box on teh chat view only, whatever size the chat is - inside it"):
    /// a file opened from the chat goes into the chat's own state and is drawn inside the chat's frame, never in a
    /// window of its own; the same file again keeps it; Esc's first step closes it and the next Esc goes on as before.
    func testOpeningAFilePutsItInTheChatNotAWindow() throws {
        let url = folder.appendingPathComponent("notes.txt")
        try Data("one line".utf8).write(to: url)
        let model = NotchModel(preferences: scratchDefaults())
        let windows = NSApp.windows.count
        XCTAssertTrue(model.openFile(url))
        XCTAssertEqual(model.fileViewer.content?.url, url.standardizedFileURL)
        XCTAssertEqual(NSApp.windows.count, windows)
        let content = try XCTUnwrap(model.fileViewer.content)
        XCTAssertEqual((content.view as? TextScrollView)?.text, "one line")
        model.openFile(url)
        XCTAssertTrue(model.fileViewer.content === content)
        XCTAssertTrue(model.closeFileViewer())
        XCTAssertNil(model.fileViewer.content)
        XCTAssertFalse(model.closeFileViewer())

        // the chat draws it inside its own frame: the chat is the same size with it open, and the file's view is in it
        let chat = NSHostingView(rootView: ChatBodyView(model: model, animates: false).frame(width: 390, height: 420))
        chat.frame = CGRect(x: 0, y: 0, width: 390, height: 420)
        let window = NSWindow(contentRect: chat.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = chat
        chat.layoutSubtreeIfNeeded()
        let before = chat.fittingSize
        model.openFile(url)
        let opened = try XCTUnwrap(model.fileViewer.content)
        for _ in 0..<3 { chat.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(chat.fittingSize, before)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        XCTAssertTrue(all(chat).contains { $0 === opened.view })
        XCTAssertEqual(NSApp.windows.count, windows + 1)          // only the test's own window
        model.closeFileViewer()
        withExtendedLifetime(window) {}
    }

    // decision: APP-1222
    /// A card on a FERB window page opens its file over that page (its `\.fileViewerSpot`), not over the chat; the
    /// window's own opens (a task's record, View File) go there too.
    func testACardOnAWindowPageOpensOverThePage() throws {
        let url = folder.appendingPathComponent("brief.md")
        try Data("# Brief".utf8).write(to: url)
        let model = NotchModel(preferences: scratchDefaults())
        let page = FileViewerSpot()
        FileCardState().open(url, with: model, in: page)
        XCTAssertEqual(page.content?.url, url.standardizedFileURL)
        XCTAssertNil(model.fileViewer.content)
        let store = FERBWindowStore(rpc: ScriptedRPC())
        store.open(url)
        XCTAssertEqual(store.viewer.content?.url, url.standardizedFileURL)
        XCTAssertTrue(page.close())
        XCTAssertTrue(store.viewer.close())
    }

    // decision: APP-1222
    /// Owner, 2026-12-05 ("gotta fix this in app preview"): a picture or a document waiting in the composer opens in
    /// the same box over the chat as a sent one, never in the old look above the row (whose 520-point picture ran wider
    /// than the chat and pushed the whole chat sideways); a link waiting there opens in the browser, as a sent link
    /// does. A long paste keeps its editor above the row.
    func testAThingWaitingInTheComposerOpensAsASentOneDoes() throws {
        let photo = folder.appendingPathComponent("Screenshot 2026-11-10 at 10.26.41 PM.png")
        let image = NSImage(size: CGSize(width: 1996, height: 1482), flipped: false) { rect in
            NSColor.darkGray.setFill(); rect.fill(); return true
        }
        try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
            .write(to: photo)
        let notes = folder.appendingPathComponent("Lease notes.txt")
        try Data("Check the sign clause.".utf8).write(to: notes)
        let model = NotchModel(preferences: scratchDefaults())
        var browsed: [URL] = []
        model.openURL = { browsed.append($0) }
        model.session.attach([photo, notes])
        let strip = model.attachmentStripHeight
        for file in [photo, notes] {
            GivenFileTile(url: file, model: model, onRemove: {}).open()
            XCTAssertEqual(model.fileViewer.content?.url, file.standardizedFileURL)
            XCTAssertEqual(model.attachmentStripHeight, strip, "nothing opens above the row")
            XCTAssertTrue(model.closeFileViewer())
        }
        XCTAssertEqual(model.session.attachments, [photo, notes], "looking at a file keeps it in the message")

        model.holdPaste("https://lanternkitchen.example/menus/autumn", at: 0)
        let link = try XCTUnwrap(model.heldPastes.last)
        model.heldLinks.insert(link.id)
        HeldLinkTile(paste: link, model: model).open()
        XCTAssertEqual(browsed, [URL(string: "https://lanternkitchen.example/menus/autumn")!])
        XCTAssertNil(model.shownPaste)
        XCTAssertNil(model.fileViewer.content)

        model.holdPaste((0..<40).map { "Line \($0) of the brief." }.joined(separator: "\n"), at: 0)
        model.toggleShownPaste(try XCTUnwrap(model.heldPastes.last).id)
        XCTAssertEqual(model.attachmentStripHeight, strip + NotchModel.shownPasteHeight)
    }

    // decision: APP-1222
    /// Owner, 2026-12-05 ("it shoudl be smooth expanded transition with curved borders"): the box grows out of the card
    /// and the file's own view shows only once it has landed; closing shrinks it back, and closing while it still grows
    /// turns the same stand-in around (a late end of the growing is ignored). With Reduce Motion it opens and closes at
    /// once, cross-faded, with no stand-in. With no frames drawn, the box still ends where it was going.
    func testTheBoxGrowsOutOfItsCardAndTheFileShowsOnlyOnceItHasLanded() async throws {
        let first = folder.appendingPathComponent("one.txt"), second = folder.appendingPathComponent("two.txt")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
        let spot = FileViewerSpot()
        spot.reduceMotion = { false }
        spot.show(first)
        XCTAssertNotNil(spot.content)
        XCTAssertFalse(spot.revealed)
        let growing = try XCTUnwrap(spot.morph)
        XCTAssertEqual(growing.start, 0)
        XCTAssertEqual(growing.target, 1)
        spot.landed(growing.id, at: 1)
        XCTAssertTrue(spot.revealed)
        XCTAssertNil(spot.morph)

        XCTAssertTrue(spot.close())
        XCTAssertNil(spot.content)
        XCTAssertFalse(spot.revealed)
        let shrinking = try XCTUnwrap(spot.morph)
        XCTAssertEqual(shrinking.start, 1)
        XCTAssertEqual(shrinking.target, 0)
        XCTAssertNotNil(shrinking.picture, "it shrinks showing what the box showed")
        spot.landed(shrinking.id, at: 0)
        XCTAssertNil(spot.morph)

        spot.show(second)
        let turning = try XCTUnwrap(spot.morph)
        spot.close()
        XCTAssertEqual(spot.morph?.id, turning.id)
        XCTAssertEqual(spot.morph?.target, 0)
        spot.landed(turning.id, at: 1)
        XCTAssertFalse(spot.revealed)
        XCTAssertNotNil(spot.morph)
        spot.landed(turning.id, at: 0)
        XCTAssertNil(spot.morph)

        let calm = FileViewerSpot()
        calm.reduceMotion = { true }
        calm.show(first)
        XCTAssertTrue(calm.revealed)
        XCTAssertNil(calm.morph)
        XCTAssertTrue(calm.close())
        XCTAssertNil(calm.morph)
        XCTAssertNil(calm.content)

        let undrawn = FileViewerSpot()
        undrawn.reduceMotion = { false }
        undrawn.show(first)
        try await settled(undrawn)
        XCTAssertTrue(undrawn.revealed)
        undrawn.close()
        try await settled(undrawn)
        XCTAssertNil(undrawn.content)
    }

    /// Waits (at most ten seconds, on a busy Mac) for the spot's guard to end a stand-in no frame ever moved.
    private func settled(_ spot: FileViewerSpot) async throws {
        let until = Date().addingTimeInterval(10)
        while spot.morph != nil, Date() < until { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(spot.morph)
    }

    func testAPictureZoomsAndComesBackToFit() throws {
        let image = NSImage(size: CGSize(width: 2000, height: 1000), flipped: false) { rect in
            NSColor.orange.setFill(); rect.fill(); return true
        }
        let view = PictureScrollView(image: image)
        view.frame = CGRect(x: 0, y: 0, width: 500, height: 400)
        view.layoutSubtreeIfNeeded()
        view.layout()
        XCTAssertEqual(view.zoomPercent, 25)                   // the whole picture: 500 of its 2000 points
        view.zoom(in: true)
        XCTAssertFalse(view.fitting)
        XCTAssertGreaterThan(view.zoomPercent, 25)
        view.frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        view.layout()
        XCTAssertGreaterThan(view.zoomPercent, 25)             // zoomed in by him: a resize keeps it
        view.zoomReset()
        XCTAssertEqual(view.zoomPercent, 50)                   // back to fit, at the new size
    }
}
