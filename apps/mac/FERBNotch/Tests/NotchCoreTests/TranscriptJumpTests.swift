import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// Owner 2026-11-28: "i just noticed hte mac app doesnot have the scroll to bottom icon when ive sarted scrolling up. i
/// thougt it had it, well phone has, also add that here". The chat's transcript (notch and window) shows a way back to
/// the latest message whenever the owner is not at its end: the arrow alone, "New message" when something arrived below,
/// a pill when an item was named (APP-720); nothing at the end.
@MainActor
final class TranscriptJumpTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // decision: APP-1148
    func testTheArrowShowsWheneverTheOwnerIsNotAtTheEnd() {
        var end = TranscriptEnd()
        XCTAssertEqual(end.jump(unseen: false, pill: nil, at: t0), .none, "before anything is measured: at the end")
        end.observe(offset: 700, contentHeight: 1000, viewport: 300, at: t0)
        XCTAssertEqual(end.jump(unseen: false, pill: nil, at: t0), .none, "at the end: nothing")
        end.observe(offset: 690, contentHeight: 1000, viewport: 300, at: t0)
        XCTAssertEqual(end.jump(unseen: false, pill: nil, at: t0), .none, "within the follow rules' slack: the end")
        XCTAssertTrue(end.observe(offset: 400, contentHeight: 1000, viewport: 300, at: t0), "leaving the end is a change")
        let up = end.jump(unseen: false, pill: nil, at: t0)
        XCTAssertEqual(up, .latest, "scrolled up: the arrow")
        XCTAssertNil(up.text, "the arrow alone")
        XCTAssertFalse(up.up, "it points down")
        XCTAssertFalse(end.observe(offset: 300, contentHeight: 1000, viewport: 300, at: t0), "further up changes nothing")
        end.observe(offset: 720, contentHeight: 1000, viewport: 300, at: t0)
        XCTAssertEqual(end.jump(unseen: false, pill: nil, at: t0), .none, "past the end (macOS's stretch): the end")
        end.observe(offset: 0, contentHeight: 200, viewport: 300, at: t0)
        XCTAssertEqual(end.jump(unseen: false, pill: nil, at: t0), .none, "a chat shorter than the view is at its end")
    }

    // decision: APP-1148, APP-720
    func testSomethingNewBelowHasWordsAndAPillStandsInWherePutThere() {
        var end = TranscriptEnd()
        end.observe(offset: 100, contentHeight: 1000, viewport: 300, at: t0)
        let new = end.jump(unseen: true, pill: nil, at: t0)
        XCTAssertEqual(new, .newMessage)
        XCTAssertNotNil(new.text, "words beside the arrow")
        let above = TranscriptPill(reason: .needsYou, target: "q1", label: "", count: 1, up: true)
        XCTAssertEqual(end.jump(unseen: true, pill: above, at: t0), .pill(above), "a pill names its item instead")
        XCTAssertTrue(end.jump(unseen: false, pill: above, at: t0).up, "an item above: up")
        end.observe(offset: 700, contentHeight: 1000, viewport: 300, at: t0)
        XCTAssertEqual(end.jump(unseen: false, pill: above, at: t0), .pill(above), "a pill shows at the end too")
        XCTAssertEqual(end.jump(unseen: true, pill: nil, at: t0), .none, "at the end nothing is unseen")
    }

    // decision: APP-1148
    func testAClickHidesTheControlWhileTheViewGoesDown() {
        var end = TranscriptEnd()
        end.observe(offset: 100, contentHeight: 3000, viewport: 300, at: t0)
        end.goingDown(at: t0)
        end.observe(offset: 900, contentHeight: 3000, viewport: 300, at: t0.addingTimeInterval(0.1))
        XCTAssertEqual(end.jump(unseen: true, pill: nil, at: t0.addingTimeInterval(0.1)), .none,
                       "on the way down it never shows the arrow alone")
        end.observe(offset: 2700, contentHeight: 3000, viewport: 300, at: t0.addingTimeInterval(0.3))
        end.observe(offset: 2000, contentHeight: 3000, viewport: 300, at: t0.addingTimeInterval(0.5))
        XCTAssertEqual(end.jump(unseen: false, pill: nil, at: t0.addingTimeInterval(0.5)), .latest,
                       "once at the end, scrolling up again shows it at once")
        // a way down that never reaches the end lets it show again after a second
        var stuck = TranscriptEnd()
        stuck.observe(offset: 100, contentHeight: 3000, viewport: 300, at: t0)
        stuck.goingDown(at: t0)
        XCTAssertEqual(stuck.jump(unseen: false, pill: nil, at: t0.addingTimeInterval(0.5)), .none)
        XCTAssertTrue(stuck.observe(offset: 120, contentHeight: 3000, viewport: 300, at: t0.addingTimeInterval(1.2)))
        XCTAssertEqual(stuck.jump(unseen: false, pill: nil, at: t0.addingTimeInterval(1.2)), .latest)
    }

    // MARK: - The real chat body, offscreen

    /// The chat body as the notch and the window host it, a long day's chat: at the end no control; scrolled up the
    /// arrow; a click on it brings the view to the end and the control goes. With FERB_JUMP_SHOTS naming a folder, each
    /// state is drawn there as a PNG for the owner's review (never his screen).
    // decision: APP-1148, APP-815
    func testTheChatShowsTheArrowScrolledUpAndAClickGoesToTheEnd() async throws {
        for inWindow in [false, true] {
            let probe = TranscriptScrollProbeTests()
            let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("TranscriptJump"))
            model.conversation = try TranscriptScrollProbeTests.archive(day: Date(), entries: 40)
            let (host, window) = Self.host(model: model, inWindow: inWindow)
            await probe.settle(host)
            let scroll = try XCTUnwrap(probe.scrollView(in: host), "the transcript's scroll view")
            let clip = scroll.contentView
            let place = inWindow ? "window" : "notch"
            try await settleLong(host, probe)
            XCTAssertNil(control(in: host), "\(place): at the end, no control")
            try shot(host, "\(place)-at-end.png")

            // scrolled up: the arrow alone
            clip.scroll(to: CGPoint(x: 0, y: max(0, clip.bounds.minY - 900)))
            scroll.reflectScrolledClipView(clip)
            try await settleLong(host, probe)
            let arrow = try XCTUnwrap(control(in: host), "\(place): scrolled up, the way back to the latest")
            XCTAssertNil(arrow.title, "\(place): the arrow alone")
            let scrollFrame = scroll.convert(scroll.bounds, to: host)
            let arrowFrame = arrow.convert(arrow.bounds, to: host)
            XCTAssertEqual(arrowFrame.midX, scrollFrame.midX, accuracy: 1, "\(place): centred")
            let foot = rise(of: arrowFrame, over: scrollFrame, in: host)
            XCTAssertTrue((0..<30).contains(foot), "\(place): just above the composer (\(foot) pt over the chat's foot)")
            try shot(host, "\(place)-scrolled-up.png")

            // something arrives below while he is up: words beside the arrow
            model.conversation.begin(id: UUID(), request: "And which of them open on Sunday?", sources: [])
            try await settleLong(host, probe)
            let words = try XCTUnwrap(control(in: host), "\(place): something new below")
            XCTAssertNotNil(words.title, "\(place): it has words now")
            let wordsFrame = words.convert(words.bounds, to: host)
            XCTAssertEqual(wordsFrame.midX, scrollFrame.midX, accuracy: 1, "\(place): still centred")
            try shot(host, "\(place)-new-message.png")

            // an alert's toast at the chat's foot (APP-1109): the pill rises above it, never under it
            model.showOwnAlert(id: "update-0.28.1", text: "Updated to 0.28.1")
            try await settleLong(host, probe)
            let lifted = try XCTUnwrap(control(in: host), "\(place): the control stays while a toast shows")
            let liftedRise = rise(of: lifted.convert(lifted.bounds, to: host), over: scrollFrame, in: host)
            XCTAssertGreaterThan(liftedRise, foot + 30, "\(place): above the toast (\(liftedRise) pt over the foot)")
            if !inWindow { try shot(host, "notch-new-message-with-alert.png") }
            model.alerts = []
            try await settleLong(host, probe)
            let back = try XCTUnwrap(control(in: host))
            XCTAssertEqual(rise(of: back.convert(back.bounds, to: host), over: scrollFrame, in: host), foot, accuracy: 1,
                           "\(place): back down once the toast goes")

            // a click: the view goes to the latest message and the control goes
            words.press()
            for _ in 0..<6 {
                try await Task.sleep(nanoseconds: 150_000_000)
                await probe.settle(host)
            }
            let most = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            XCTAssertGreaterThanOrEqual(clip.bounds.minY, most - TranscriptFollow.bottomSlack, "\(place): at the end")
            XCTAssertNil(control(in: host), "\(place): at the end again, no control")
            withExtendedLifetime(window) {}
        }
    }

    /// The open notch (NotchView over black, where the panel's own glass backdrop stands) or the sticky window
    /// (ChatWindowView with its backdrop), in a window that is never ordered front or captured.
    private static func host(model: NotchModel, inWindow: Bool) -> (NSView, NSWindow) {
        let content: NSView
        let size: CGSize
        if inWindow {
            model.chatInWindow = true
            size = CGSize(width: 560, height: 640)
            content = NSHostingView(rootView: ChatWindowView(model: model, controls: ChatWindowControls()))
        } else {
            model.expand(focus: false)
            let presentation = NotchPresentation()
            let notch = NSHostingView(rootView: NotchView(model: model, presentation: presentation))
            notch.sizingOptions = []
            size = model.panelSize
            notch.frame = CGRect(origin: .zero, size: size)
            presentation.backdrop.frame = notch.frame          // the canvas the surface is centred in
            presentation.present(size: model.surfaceSize, expanded: true, animate: false) {}
            let black = NSView(frame: CGRect(origin: .zero, size: size))
            black.wantsLayer = true
            black.layer?.backgroundColor = NSColor.black.cgColor
            black.addSubview(notch)
            content = black
        }
        content.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: content.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = content
        return (content, window)
    }

    /// Laid out, and the control's own 0.16 s fade and rise over (an animation runs on real time).
    private func settleLong(_ host: NSView, _ probe: TranscriptScrollProbeTests) async throws {
        for _ in 0..<4 { await probe.settle(host) }
        try await Task.sleep(nanoseconds: 350_000_000)
        for _ in 0..<2 { await probe.settle(host) }
    }

    /// How far `frame`'s bottom stands above the bottom of `base` (the transcript, whose foot meets the composer's rows).
    private func rise(of frame: CGRect, over base: CGRect, in host: NSView) -> CGFloat {
        host.isFlipped ? base.maxY - frame.maxY : frame.minY - base.minY
    }

    /// The foot's control, by the mark it carries (an offscreen window builds no accessibility tree).
    private func control(in view: NSView) -> TranscriptJumpButton.Mark? {
        if let mark = view as? TranscriptJumpButton.Mark, !mark.isHiddenOrHasHiddenAncestor, mark.window != nil {
            return mark
        }
        return view.subviews.lazy.compactMap { self.control(in: $0) }.first
    }


    private func shot(_ host: NSView, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_JUMP_SHOTS"], !dir.isEmpty else { return }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
}
