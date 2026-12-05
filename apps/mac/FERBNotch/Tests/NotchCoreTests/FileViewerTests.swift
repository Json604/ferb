import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import FERBNotch

/// FERB's own file viewer (owner, 2026-12-05: a click on a file opens it in FERB, superseding APP-1215's Finder click):
/// each kind gets its view, one window per file, Esc closes, a picture zooms and comes back to fit.
@MainActor
final class FileViewerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-viewer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = folder!
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
    }

    // decision: APP-1215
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

    func testOneWindowPerFileAndEscClosesIt() throws {
        let url = folder.appendingPathComponent("notes.txt")
        try Data("one line".utf8).write(to: url)
        let viewer = FileViewer()
        var presented: [NSWindow] = []
        viewer.present = { presented.append($0) }          // never ordered front
        viewer.show(url)
        viewer.show(url)
        XCTAssertEqual(presented.count, 2)
        XCTAssertTrue(presented[0] === presented[1])
        XCTAssertEqual(viewer.windows.count, 1)
        let panel = try XCTUnwrap(presented.first as? FileViewerPanel)
        XCTAssertTrue(panel.styleMask.contains(.titled))      // one of FERB's own windows: the sticky window steps back
        let text = try XCTUnwrap(viewer.windows.values.first?.content.view as? TextScrollView)
        XCTAssertEqual(text.text, "one line")
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
                                                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        panel.sendEvent(escape)
        XCTAssertTrue(viewer.windows.isEmpty)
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
        XCTAssertEqual(FileViewerCommand(try key("=", .command)), .zoomIn)
        XCTAssertEqual(FileViewerCommand(try key("-", .command)), .zoomOut)
        XCTAssertEqual(FileViewerCommand(try key("0", .command)), .zoomReset)
        XCTAssertEqual(FileViewerCommand(try key("w", .command)), .close)
        XCTAssertNil(FileViewerCommand(try key("c", .command)))
    }

    private func key(_ characters: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                       context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                       isARepeat: false, keyCode: 0))
    }
}
