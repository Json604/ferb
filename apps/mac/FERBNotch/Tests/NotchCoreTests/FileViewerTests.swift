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
