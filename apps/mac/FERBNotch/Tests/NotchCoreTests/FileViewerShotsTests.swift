import AppKit
import AVFoundation
import AVKit
import PDFKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// FERB's file viewer as FERB.app draws it, for the owner (FERB_VIEWER_SHOTS names a folder; nothing is compared): the
/// box over the notch's chat, one kind of file at a time, and over a page of the FERB window.
@MainActor
final class FileViewerShotsTests: XCTestCase {
    private var folder: URL!
    private var files: URL!

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_VIEWER_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_VIEWER_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        files = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-viewer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let made = files!
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
    }

    /// The notch's model with a short chat behind the box: he asked, FERB answered with the file.
    private func model(_ file: URL) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-viewer"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: "Find the file from this afternoon.", sources: [],
                      date: Date().addingTimeInterval(-300))
        archive.finish(id: id, answer: "Here it is.", status: "done", artifacts: [file])
        model.savedConversation = archive
        return model
    }

    // MARK: Drawing

    /// The open notch with `file` open in its chat's box. A PDF's pages, a video's frame and Quick Look's preview are
    /// drawn by the window server, which `cacheDisplay` never sees, so the notch is shown in a borderless window placed
    /// far off every display (it never takes focus, shows on no screen and is ordered out at once) and the window
    /// server's own picture of that window is written.
    private func notch(_ file: URL, _ name: String, wait: TimeInterval = 0.6,
                       prepare: (FileViewerContent) -> Void = { _ in }) throws {
        let model = model(file)
        model.expand()
        XCTAssertTrue(model.openFile(file))
        let content = try XCTUnwrap(model.fileViewer.content)
        let presentation = NotchPresentation()
        let size = CGSize(width: model.bodyWidth, height: model.cutoutHeight + model.bodyHeight)
        let canvas = CGSize(width: size.width + 16, height: size.height + 12)
        presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
        let root = NotchView(model: model, presentation: presentation).environment(\.colorScheme, .dark)
            .background(Tone.ink1)                // the notch's glass as Reduce Transparency draws it (off screen, no blur)
        try shoot(root, size: canvas, name: name, wait: wait, content: content) {
            presentation.present(size: size, expanded: true, animate: false) {}
        } prepare: { prepare(content) }
    }

    private func shoot<V: View>(_ root: V, size: CGSize, name: String, wait: TimeInterval, content: FileViewerContent,
                                setUp: () -> Void, prepare: () -> Void) throws {
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.appearance = NSAppearance(named: .darkAqua)
        let shown = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                             styleMask: .borderless, backing: .buffered, defer: false)
        shown.appearance = NSAppearance(named: .darkAqua)
        shown.backgroundColor = .black
        shown.contentView = host
        setUp()
        shown.orderFrontRegardless()
        defer { shown.orderOut(nil); content.tearDown() }
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        prepare()
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        // the box is in the chat, inside the notch's window, never a window of its own
        XCTAssertFalse(NSApp.windows.contains { $0 !== shown && $0.isVisible && $0.frame.origin.x > -10_000 }, name)
        try writeWindow(shown, name)
    }

    /// The pointer resting in the middle of `view`, told to every tracking area under it.
    private func hover(_ view: NSView) {
        guard let window = view.window else { return }
        let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        for (index, area) in all(view).flatMap(\.trackingAreas).enumerated() {
            guard let owner = area.owner as? NSResponder else { continue }
            if let entered = NSEvent.enterExitEvent(with: .mouseEntered, location: point, modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: index,
                                                    trackingNumber: 0, userData: nil) {
                owner.mouseEntered(with: entered)
            }
            if let moved = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: index,
                                              clickCount: 0, pressure: 0) {
                owner.mouseMoved(with: moved)
            }
        }
    }

    private typealias WindowImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    /// The window server's picture of one of this test's own windows (no screen recording is involved).
    private func writeWindow(_ window: NSWindow, _ name: String) throws {
        let symbol = try XCTUnwrap(dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage"))
        let capture = unsafeBitCast(symbol, to: WindowImage.self)
        // optionIncludingWindow; boundsIgnoreFraming | bestResolution
        let image = try XCTUnwrap(capture(.null, 1 << 3, UInt32(window.windowNumber), 1 | 1 << 3)?.takeRetainedValue(), name)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent(name + ".png"))
    }

    // MARK: Files

    private func picture(_ size: CGSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [NSColor(red: 0.98, green: 0.62, blue: 0.32, alpha: 1),
                                NSColor(red: 0.35, green: 0.22, blue: 0.55, alpha: 1)])?.draw(in: rect, angle: -70)
            NSColor(white: 1, alpha: 0.9).setFill()
            NSBezierPath(ovalIn: CGRect(x: rect.width * 0.62, y: rect.height * 0.55, width: 220, height: 220)).fill()
            NSColor(red: 0.12, green: 0.1, blue: 0.2, alpha: 1).setFill()
            let hills = NSBezierPath()
            hills.move(to: .zero)
            for x in stride(from: 0, through: rect.width, by: 40) {
                hills.line(to: CGPoint(x: x, y: rect.height * 0.28 + sin(x / 130) * 70))
            }
            hills.line(to: CGPoint(x: rect.width, y: 0))
            hills.close()
            hills.fill()
            ("Lake trail, 6:40 pm" as NSString).draw(at: CGPoint(x: 48, y: 48), withAttributes: [
                .font: NSFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: NSColor.white])
            return true
        }
    }

    private func png(_ image: NSImage, _ name: String) throws -> URL {
        let url = files.appendingPathComponent(name)
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    private func pdf() throws -> URL {
        let url = files.appendingPathComponent("Afternoon brief.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for page in 1...3 {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            ("Afternoon brief" as NSString).draw(at: CGPoint(x: 64, y: 700), withAttributes: [
                .font: NSFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: NSColor.black])
            ("Thursday · page \(page) of 3" as NSString).draw(at: CGPoint(x: 64, y: 672), withAttributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.darkGray])
            let body = """
            The supplier call moved to Tuesday at 10. Sam has the venue's floor plan and will confirm the \
            number of tables by Friday. The electricity bill was paid this morning; the receipt is in the \
            Bills folder.

            Next week: the brief goes out on Monday, the team lunch is at Lantern Kitchen at 1, and the new \
            printer arrives on Wednesday.
            """
            (body as NSString).draw(in: CGRect(x: 64, y: 420, width: 484, height: 230), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    // MARK: The notch's chat, one kind at a time

    func testAPictureInTheNotch() throws {
        let url = try png(picture(CGSize(width: 1600, height: 1000)), "Lake trail.png")
        try notch(url, "notch--picture")
    }

    func testAPDFInTheNotch() throws {
        try notch(try pdf(), "notch--pdf")
    }

    func testATextFileInTheNotch() throws {
        let url = files.appendingPathComponent("Packing list.txt")
        try """
        Packing list for the weekend

        - Rain jacket and the warm hat
        - Two books (the one about bridges, and the novel Sam lent me)
        - Charger, headphones, the small speaker
        - Trail snacks: almonds, dried apricots, dark chocolate
        - Swimming things, in case the lake is warm enough

        Before leaving: water the plants, take the bins out, leave a key with the neighbours.
        """.write(to: url, atomically: true, encoding: .utf8)
        try notch(url, "notch--text")
    }

    // synchronous: AVFoundation answers on the main queue, which a nested run loop inside an async test never drains
    func testAVideoInTheNotch() throws {
        let url = files.appendingPathComponent("Harbour at dusk.mov")
        try makeVideo(url)
        try notch(url, "notch--video", wait: 2) { content in
            let player = (content.view as? AVPlayerView)?.player
            for _ in 0..<60 where player?.currentItem?.status != .readyToPlay {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            XCTAssertEqual(player?.currentItem?.status, .readyToPlay)
            // AVKit builds its controls for a window on screen; this one is off every display, so they are asked for
            // again here, then the pointer rests over the video as when he moves it there
            if let video = content.view as? AVPlayerView {
                video.controlsStyle = .none
                video.controlsStyle = .inline
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            }
            self.hover(content.view)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
    }

    func testAKindNothingElseShowsInTheNotch() throws {
        let url = files.appendingPathComponent("Studio session.ferbmix")
        try Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }).write(to: url)
        try notch(url, "notch--unknown-kind")
    }

    // MARK: Growing out of its card

    /// A chat like his: a few short messages, an answer quoting an earlier one.
    private func chat(_ name: String, files: [URL] = []) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-viewer-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        var archive = ConversationArchive()
        let start = Date().addingTimeInterval(-600)
        for (index, words) in ["Thanks, that's the one.", "Can you keep the receipts together?"].enumerated() {
            let id = UUID()
            archive.begin(id: id, request: words, sources: [], date: start.addingTimeInterval(Double(index) * 60))
            archive.finish(id: id, answer: index == 0 ? "Anytime!" : "Done. They're all in Bills.", status: "done",
                           artifacts: index == 1 ? files : [])
        }
        model.savedConversation = archive
        return model
    }

    /// A screenshot-sized picture: a wide table of words, as the one he gave.
    private func screenshot() -> NSImage {
        NSImage(size: CGSize(width: 1996, height: 1482), flipped: true) { rect in
            NSColor(white: 0.16, alpha: 1).setFill()
            rect.fill()
            let rows = ["Gateway and action records", "Storage", "Memory and learning", "Scheduling", "Perception"]
            for (index, row) in rows.enumerated() {
                let y = 120 + CGFloat(index) * 260
                (row as NSString).draw(at: CGPoint(x: 60, y: y), withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 34, weight: .bold),
                    .foregroundColor: NSColor(red: 0.95, green: 0.45, blue: 0.55, alpha: 1)])
                for line in 0..<4 {
                    NSColor(white: 0.85, alpha: 1).setFill()
                    NSBezierPath(rect: CGRect(x: 700, y: y + CGFloat(line) * 46, width: line == 3 ? 620 : 1180,
                                              height: 18)).fill()
                }
                NSColor(white: 0.35, alpha: 1).setFill()
                NSBezierPath(rect: CGRect(x: 40, y: y + 220, width: rect.width - 80, height: 2)).fill()
            }
            return true
        }
    }

    /// The notch's chat with `model` in a window off every display, drawn while `act` runs: each of `frames` (a
    /// name and the seconds after the act it is drawn at) is the window server's picture at that moment. The box's
    /// springs run in slow motion here (Motion.rate) so a frame lands mid-way.
    private func frames(_ model: NotchModel, rate: Double, _ steps: [(act: () -> Void, frames: [(String, Double)])]) throws {
        model.expand()
        let presentation = NotchPresentation()
        let size = CGSize(width: model.bodyWidth, height: model.cutoutHeight + model.bodyHeight)
        let canvas = CGSize(width: size.width + 16, height: size.height + 12)
        presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
        let root = NotchView(model: model, presentation: presentation).environment(\.colorScheme, .dark)
            .background(Tone.ink1)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.appearance = NSAppearance(named: .darkAqua)
        let shown = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: canvas.width, height: canvas.height),
                             styleMask: .borderless, backing: .buffered, defer: false)
        shown.appearance = NSAppearance(named: .darkAqua)
        shown.backgroundColor = .black
        shown.contentView = host
        presentation.present(size: size, expanded: true, animate: false) {}
        shown.orderFrontRegardless()
        Motion.rate = rate
        defer {
            Motion.rate = 1
            shown.orderOut(nil)
            model.fileViewer.content?.tearDown()
        }
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        for step in steps {
            let began = Date()
            step.act()
            for (name, at) in step.frames {
                RunLoop.main.run(until: began.addingTimeInterval(at))
                try writeWindow(shown, name)
            }
        }
    }

    /// The probe of the card showing `name` (the card the box grows out of), found as a click finds it.
    private func card(in model: NotchModel) throws -> NSView {
        let window = try XCTUnwrap(NSApp.windows.first { $0.frame.origin.x <= -10_000 && $0.isVisible })
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let cards = all(try XCTUnwrap(window.contentView)).compactMap { $0 as? FileViewerProbe }.filter { !$0.place }
        return try XCTUnwrap(cards.last)
    }

    // decision: APP-1222
    /// Owner, 2026-12-05 ("gotta fix this in app preview"; "it shoudl be smooth expanded transition with curved
    /// borders"): a screenshot waiting in the composer of the narrowest chat opens in the same box over the chat as a
    /// sent file, growing out of its card, and shrinks back into it; nothing pushes the chat sideways. Frames at 8% speed.
    func testAScreenshotWaitingInTheComposerGrowsIntoTheBoxAndBack() throws {
        let url = try png(screenshot(), "Screenshot 2026-11-10 at 10.26.41 PM.png")
        let model = chat("composer")
        model.availableSurfaceSize = CGSize(width: 360, height: 900)
        model.fileViewer.reduceMotion = { false }
        model.session.attach([url])
        let rate = 0.08                                        // 0.34 s growing takes 4.25 s, 0.26 s shrinking 3.25 s
        try frames(model, rate: rate, [
            ({}, [("composer--1-waiting", 0.6)]),
            ({ XCTAssertTrue(model.openFile(url, from: try? self.card(in: model))) },
             [("composer--2-growing-early", 0.5), ("composer--3-growing-middle", 1.2), ("composer--4-growing-late", 2.2),
              ("composer--5-open", 6.0)]),
            ({ XCTAssertTrue(model.closeFileViewer()) },
             [("composer--6-shrinking-early", 0.5), ("composer--7-shrinking-late", 1.4), ("composer--8-closed", 4.5)]),
        ])
    }

    // decision: APP-1222
    /// A picture in an answer of the notch's chat grows out of its card the same way.
    func testAPictureInAnAnswerGrowsIntoTheBox() throws {
        let url = try png(picture(CGSize(width: 1600, height: 1000)), "Lake trail.png")
        let model = chat("answer", files: [url])
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        model.fileViewer.reduceMotion = { false }
        try frames(model, rate: 0.08, [
            ({ XCTAssertTrue(model.openFile(url, from: try? self.card(in: model))) },
             [("answer--1-growing-early", 0.5), ("answer--2-growing-middle", 1.3), ("answer--3-open", 6.0)]),
        ])
    }

    // decision: APP-1222
    /// A PDF, whose pages the window server draws: while the box grows only the stand-in shows (its first page), never
    /// the PDF's own view at the box's full size.
    func testAPDFInAnAnswerGrowsWithoutItsViewShowingEarly() throws {
        let url = try pdf()
        let model = chat("answer-pdf", files: [url])
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        model.fileViewer.reduceMotion = { false }
        try frames(model, rate: 0.08, [
            ({ XCTAssertTrue(model.openFile(url, from: try? self.card(in: model))) },
             [("answer-pdf--1-growing-middle", 1.2), ("answer-pdf--2-growing-late", 2.4), ("answer-pdf--3-open", 6.0)]),
        ])
    }

    // MARK: The FERB window

    func testAPDFOverAWindowPage() throws {
        let url = try pdf()
        let store = FERBWindowStore(rpc: ScriptedRPC())
        let selection = FERBWindowSelection()
        selection.place = WindowPlace(section: .history)
        let actions = FERBAppActions(feedback: SoundFeedback(), cursor: CursorController(makePanels: false))
        let size = CGSize(width: 1020, height: 760)
        let root = FERBWindowView(store: store, selection: selection, actions: actions)
            .frame(width: size.width, height: size.height)
            .background(Tone.ink1)
            .environment(\.colorScheme, .dark)
        store.open(url)
        let content = try XCTUnwrap(store.viewer.content)
        try shoot(root, size: size, name: "window--pdf", wait: 0.6, content: content, setUp: {}, prepare: {})
    }

    /// A two-second movie of invented frames.
    private func makeVideo(_ url: URL) throws {
        let size = CGSize(width: 1280, height: 720)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let frame = picture(size)
        for index in 0..<20 {
            while !input.isReadyForMoreMediaData { usleep(5_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: Int(size.width),
                                    height: Int(size.height), bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
            if let context, let image = frame.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                context.draw(image, in: CGRect(origin: .zero, size: size))
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 10))
        }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }
}
