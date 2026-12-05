import AppKit
import AVFoundation
import AVKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// The owner, 2026-12-05, on his sent message with a video and two links: "this box not adjusting acc to space - FIX
/// THEM ALL" (the link tile ran past his bubble's edge), and on FERB's viewer: "its sooo hard to play it, as soon as i
/// take cursor to play the bottom media bar vanishes". Invented files and addresses only.
@MainActor
final class MessageBoxesFitTests: XCTestCase {
    static let youtube = "https://www.youtube.com/watch?v=Qx7bR2mT9aE&list=PLr8NwXVNO5EN"
    static let x = "https://x.com/ChongLiExample/status/1864213571547945985"

    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-fit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// His message from the picture: a screen recording with a long name and two links FERB didn't open.
    private func things(_ dir: URL) throws -> (clip: URL, given: [GivenItem]) {
        let clip = dir.appendingPathComponent("Screen Recording 2026-12-05 at 11.42.07 AM.mov")
        try Data(repeating: 1, count: 4_000).write(to: clip)
        GivenLinkPages.shared.set(Self.youtube, GivenLinkPages.Page(phase: .unread, site: "www.youtube.com"))
        GivenLinkPages.shared.set(Self.x, GivenLinkPages.Page(phase: .unread, site: "x.com"))
        return (clip, [.link(Self.youtube), .link(Self.x)])
    }

    /// `view` drawn at `size` over black, as its pixels.
    private func render<V: View>(_ view: V, _ size: CGSize) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: .darkAqua)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.backgroundColor = .black
        window.contentView = host                                     // never ordered front
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        withExtendedLifetime(window) {}
        return rep
    }

    // decision: APP-1232
    func testEveryTileInHisBubbleStaysInsideItAtEveryWidth() throws {
        let made = try things(try folder())
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-fit"))
        // the bubble is given `room` (the chat's width at its narrowest and at its standard width, then the widest a
        // bubble takes) with black to its right: anything drawn there ran past the bubble
        for room in [232, 300, 352] as [CGFloat] {
            let canvas = CGSize(width: room + 160, height: 220)
            let bubble = SentThingsBubble(words: "", files: [made.clip], model: model, quote: { EmptyView() },
                                          width: 336, given: made.given)
            let view = HStack(spacing: 0) {
                bubble.frame(width: room, alignment: .leading)
                Spacer(minLength: 0)
            }
            .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
            .background(Color.black)
            let rep = try render(view, canvas)
            let scale = CGFloat(rep.pixelsWide) / canvas.width
            var drawnPast = 0
            var drawnInside = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          colour.redComponent + colour.greenComponent + colour.blueComponent > 0.06 else { continue }
                    if CGFloat(x) >= (room + 1) * scale { drawnPast += 1 } else { drawnInside += 1 }
                }
            }
            XCTAssertGreaterThan(drawnInside, 1_000, "the bubble draws at \(room)")
            XCTAssertEqual(drawnPast, 0, "a tile ran past the bubble given \(room) points")
        }
    }

    // decision: APP-1232
    func testALinksFaceNarrowsToItsRoomAndKeepsItsWidthWithRoomToSpare() throws {
        _ = try things(try folder())
        let narrow = NSHostingView(rootView: LinkFace(url: Self.youtube, onBlue: true).frame(width: 150))
        XCTAssertLessThanOrEqual(narrow.fittingSize.width, 150.5)
        // with nothing asked it is the lab's 200, and in the composer its card's one width (APP-1220)
        XCTAssertEqual(NSHostingView(rootView: LinkFace(url: Self.youtube)).fittingSize.width, 200, accuracy: 0.5)
        XCTAssertEqual(NSHostingView(rootView: LinkFace(url: Self.youtube, width: ComposerThingRow.nameCard))
            .fittingSize.width, ComposerThingRow.nameCard, accuracy: 0.5)
    }

    // decision: APP-1233
    func testAVideosBarStaysUnderThePictureAndNeedsNoPointer() throws {
        let url = try folder().appendingPathComponent("Harbour at dusk.mov")
        try writeTestMovie(to: url, seconds: 3)
        let content = FileViewerContent(url: url)
        defer { content.tearDown() }
        let video = try XCTUnwrap(content.view as? AVPlayerView)
        // AVKit's own bar, which hides by its own pointer rules, is off; FERB's is in the box under the picture
        XCTAssertEqual(video.controlsStyle, .none)
        let playback = try XCTUnwrap(content.playback)

        let size = CGSize(width: 420, height: 360)
        let host = NSHostingView(rootView: FileViewerBox(content: content, close: {}).frame(width: size.width, height: size.height))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        // the picture ends a whole bar above the box's foot: nothing of AVKit's lies over the bar
        let picture = video.convert(video.bounds, to: nil)
        XCTAssertGreaterThan(picture.height, 100)
        XCTAssertEqual(picture.minY, FileViewerBox.barHeight, accuracy: 1)

        // its buttons act with no pointer anywhere
        for _ in 0..<60 where playback.duration == 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(playback.duration, 3, accuracy: 0.2)
        playback.toggle()
        XCTAssertTrue(playback.playing)
        XCTAssertEqual(playback.player.rate, 1)
        playback.toggle()
        XCTAssertFalse(playback.playing)
        XCTAssertEqual(playback.player.rate, 0)
        playback.seek(to: 0.5)
        XCTAssertEqual(playback.time, 1.5, accuracy: 0.01)
        playback.toggleMute()
        XCTAssertTrue(playback.player.isMuted)
        // closing the box stops it
        content.tearDown()
        XCTAssertFalse(playback.playing)
        withExtendedLifetime(window) {}
    }
}

/// An answer's links stay in its words where FERB wrote them, each named as its own page (the owner, 2026-12-06: "ofc
/// keep it in text"; 2026-12-05: "what happened here???" when every page of a site read as one page's name).
final class AnswerPagesTests: XCTestCase {
    static let answer = """
    Here is what I found.

    Sources:
    - https://patents.google.com/patent/JP5788612B2/en
    - https://patents.google.com/patent/US20140074691A1/en
    - The cancer work: https://global.rakuten.com/corp/innovation/ai-cancer/
    - [FocusMAE](https://arxiv.org/abs/2411.11234)
    - https://www.nature.com/articles/ncomms9661
    """
    static let titles = [
        "patents.google.com": "JP5788612B2 - Electronic money system, electronic value transfer method, portable terminal, and program",
        "global.rakuten.com": "Leveraging the Power of AI in the Treatment of Cancer | Rakuten Group, Inc.",
        "arxiv.org": "FocusMAE: Gallbladder Cancer Detection from Ultrasound Videos"]

    // decision: APP-1234
    func testEveryLinkStaysInTheTextWhereItWas() {
        let lines = AnswerLinks.linked(Self.answer, titles: Self.titles).components(separatedBy: "\n")
        XCTAssertEqual(lines.count, Self.answer.components(separatedBy: "\n").count)
        // several pages of one site: each its own short address, linked in place
        XCTAssertEqual(lines[3], "- [patents.google.com/patent/JP5788612B2/en](https://patents.google.com/patent/JP5788612B2/en)")
        XCTAssertEqual(lines[4], "- [patents.google.com/patent/US20140074691A1/en](https://patents.google.com/patent/US20140074691A1/en)")
        // one page of a site FERB visited: that page's name, inside its sentence
        XCTAssertEqual(lines[5], "- The cancer work: [\(Self.titles["global.rakuten.com"]!)](https://global.rakuten.com/corp/innovation/ai-cancer/)")
        // a link named in Markdown keeps its words; a site only mentioned shows its host
        XCTAssertEqual(lines[6], "- [FocusMAE](https://arxiv.org/abs/2411.11234)")
        XCTAssertEqual(lines[7], "- [nature.com](https://www.nature.com/articles/ncomms9661)")
    }

    // decision: APP-1234
    func testAnAddressInCodeIsLeftAlone() {
        let text = "Run `curl https://example.com/a` then\n```\nhttps://example.com/b\n```"
        XCTAssertEqual(AnswerLinks.linked(text, titles: [:]), text)
    }
}

/// A movie of `seconds` invented frames (10 a second), for the viewer's and the bubble's tests.
@MainActor
func writeTestMovie(to url: URL, seconds: Int, size: CGSize = CGSize(width: 640, height: 360)) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    let frames = seconds * 10
    for index in 0..<frames {
        while !input.isReadyForMoreMediaData { usleep(5_000) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
        let pixels = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: Int(size.width),
                                   height: Int(size.height), bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
            let t = CGFloat(index) / CGFloat(max(1, frames - 1))
            context.setFillColor(NSColor(red: 0.15 + 0.5 * t, green: 0.3, blue: 0.6 - 0.3 * t, alpha: 1).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(NSColor(white: 1, alpha: 0.85).cgColor)
            context.fillEllipse(in: CGRect(x: size.width * (0.2 + 0.5 * t), y: size.height * 0.55, width: 90, height: 90))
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
