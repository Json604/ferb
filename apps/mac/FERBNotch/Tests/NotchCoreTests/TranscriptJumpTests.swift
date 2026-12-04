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

    /// The follow rules behind the chat's end: the owner's message goes to the end whatever he did; the chat's own rows
    /// taking or giving room never count as his scrolling; FERB's glide to the end never stops the following on the way.
    // decision: APP-1170, APP-722, APP-1148
    func testTheOwnersMessageGoesToTheEndAndRoomChangesAreNeverHisScrolling() {
        var follow = TranscriptFollow()
        follow.observe(offset: 700, contentHeight: 1000, viewport: 300, at: t0)
        follow.observe(offset: 200, contentHeight: 1000, viewport: 300, at: t0.addingTimeInterval(1))
        XCTAssertFalse(follow.following, "he scrolled up")
        let sent = TranscriptScrollRequest(target: TranscriptTarget.entry(UUID()), reason: .sent, generation: 1,
                                           revealing: false)
        XCTAssertEqual(follow.decide(sent, target: nil, viewport: 300, reduceMotion: false, at: t0.addingTimeInterval(2)),
                       .end(animated: true), "his message: the end, even right after he scrolled")
        XCTAssertEqual(follow.decide(sent, target: nil, viewport: 300, reduceMotion: true, at: t0), .end(animated: false))

        // at the end, following: the view getting shorter (the work row, a question's band) pins it to the end again
        var room = TranscriptFollow()
        room.observe(offset: 700, contentHeight: 1000, viewport: 300, at: t0)
        XCTAssertTrue(room.observe(offset: 700, contentHeight: 1000, viewport: 260, at: t0.addingTimeInterval(1)),
                      "a shorter view at the end keeps the end")
        room.scrolledByFERB(at: t0.addingTimeInterval(1), settle: 0.1, toEnd: true)      // the transcript pins it there
        room.observe(offset: 740, contentHeight: 1000, viewport: 260, at: t0.addingTimeInterval(1.05))
        XCTAssertNil(room.ownerScrolledAt, "neither change was the owner's scrolling")
        XCTAssertTrue(room.following)

        // FERB's glide to the end: its frames on the way never stop the following, nor count as the owner's
        var glide = TranscriptFollow()
        glide.observe(offset: 100, contentHeight: 1000, viewport: 300, at: t0)
        glide.observe(offset: 50, contentHeight: 1000, viewport: 300, at: t0.addingTimeInterval(1))
        let scrolledAt = glide.ownerScrolledAt
        glide.follow()
        glide.scrolledByFERB(at: t0.addingTimeInterval(2), settle: 0.6, toEnd: true)
        glide.observe(offset: 400, contentHeight: 1000, viewport: 300, at: t0.addingTimeInterval(2.1))
        XCTAssertTrue(glide.following, "on the way down it still follows")
        XCTAssertTrue(glide.observe(offset: 400, contentHeight: 1100, viewport: 300, at: t0.addingTimeInterval(2.2)),
                      "what grows on the way is followed")
        glide.observe(offset: 800, contentHeight: 1100, viewport: 300, at: t0.addingTimeInterval(2.35))
        XCTAssertTrue(glide.following)
        XCTAssertEqual(glide.ownerScrolledAt, scrolledAt, "none of the glide's frames was the owner's")

        // the owner scrolling up while it glides: his
        var away = TranscriptFollow()
        away.observe(offset: 100, contentHeight: 1000, viewport: 300, at: t0)
        away.scrolledByFERB(at: t0, settle: 0.6, toEnd: true)
        away.observe(offset: 500, contentHeight: 1000, viewport: 300, at: t0.addingTimeInterval(0.1))
        away.observe(offset: 380, contentHeight: 1000, viewport: 300, at: t0.addingTimeInterval(0.2))
        XCTAssertFalse(away.following, "a move up on the way down is the owner's: no longer following")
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
            // the day's earlier requests open (a long chat, not "N earlier today" folded, RQ-G21)
            model.expandedText.toggle(NotchModel.earlierTodayFold)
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

            // something arrives below while he is up (a turn another device sent: never this Mac's composer, whose own
            // messages go to the end, APP-1170): words beside the arrow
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

    // MARK: - Sending, arrivals and the arrow (owner 2026-12-03)

    /// Owner 2026-12-03: "when i enter a message in mac ap then it deosnt auto scrill to down. it used ot but notafter
    /// the scroll on arrow click feature". A message he sends here takes the chat to its end and shows it: at the end
    /// (the window's work row and the composer give their room back as it goes, and the end stays in view), and
    /// scrolled up (where it showed "New message" instead). From there FERB's next words are followed.
    // decision: APP-1170, APP-722, APP-1148
    func testTheOwnersMessageTakesTheChatToItsEndWhereverHeWas() async throws {
        for inWindow in [false, true] {
            let place = inWindow ? "window" : "notch"
            let (model, host, scroll, window) = try await longChat(inWindow: inWindow)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): opens at the end")

            model.session.draft = "Which of them open on Sunday?"
            model.startWork()
            try await settleLong(host, probe)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): sent at the end, the end stays in view")

            // a long draft (the window's composer grows into the chat), sent
            model.session.draft = (1...6).map { "Line \($0) of a long message that wraps in the composer" }
                .joined(separator: "\n")
            try await settleLong(host, probe)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): the composer growing keeps the end in view")
            model.startWork()
            try await settleLong(host, probe)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): a long message sent at the end")

            scrollUp(scroll, by: 900)
            try await settleLong(host, probe)
            XCTAssertNotNil(control(in: host), "\(place): scrolled up, the arrow")
            model.session.draft = "And on Monday?"
            model.startWork()
            try await settleLong(host, probe)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): sent while scrolled up, the chat is at its end")
            XCTAssertNil(control(in: host), "\(place): no arrow and no \"New message\" for his own message")

            model.conversation.addNotice(id: "after-send", text: "The museum opens at ten on Sundays.")
            try await settleLong(host, probe)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): FERB's next words are followed")
            withExtendedLifetime(window) {}
        }
    }

    /// FERB's news while the owner reads further up never moves him: the arrow says something is new; a click takes him
    /// to the end, and from there the newest is followed again.
    // decision: APP-1170, APP-1148, APP-722
    func testNewsWhileScrolledUpStaysPutAndTheArrowResumesFollowing() async throws {
        for inWindow in [false, true] {
            let place = inWindow ? "window" : "notch"
            let (model, host, scroll, window) = try await longChat(inWindow: inWindow)
            scrollUp(scroll, by: 900)
            try await settleLong(host, probe)
            let reading = scroll.contentView.bounds.minY
            model.conversation.addNotice(id: "while-up", text: "Your parcel was delivered.")
            try await settleLong(host, probe)
            XCTAssertEqual(scroll.contentView.bounds.minY, reading, accuracy: 0.5, "\(place): the view stays where he reads")
            let arrow = try XCTUnwrap(control(in: host), "\(place): the way back to the latest")
            XCTAssertNotNil(arrow.title, "\(place): it says something is new")

            arrow.press()
            try await settleLong(host, probe)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): the arrow took him to the end")
            XCTAssertNil(control(in: host), "\(place): at the end, no arrow")
            model.conversation.addNotice(id: "after-arrow", text: "The parcel is at your door.")
            try await settleLong(host, probe)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): following again after the arrow")
            XCTAssertNil(control(in: host), "\(place): still no arrow")
            withExtendedLifetime(window) {}
        }
    }

    /// A question docked on the composer: its band takes the chat's room without hiding the newest lines, and the
    /// owner's answer takes the chat to its end, as a message he sends does.
    // decision: APP-1170, APP-1161, APP-722
    func testADockedQuestionKeepsTheEndAndItsAnswerTakesTheChatThere() async throws {
        for inWindow in [false, true] {
            let place = inWindow ? "window" : "notch"
            let (model, host, scroll, window) = try await longChat(inWindow: inWindow)
            model.receiveBusEvent(["topic": "approval.requested", "data": [
                "approval_id": "q-seat", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                "reason": "Window or aisle?", "options": ["Window", "Aisle"]] as [String: Any]])
            try await settleLong(host, probe)
            let question = try XCTUnwrap(model.dockedQuestion, "\(place): the question is on the composer")
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): the band came and the end is still in view")

            scrollUp(scroll, by: 900)
            try await settleLong(host, probe)
            model.dockChoose(question, index: 1)
            try await settleLong(host, probe)
            XCTAssertLessThanOrEqual(gap(scroll), 1, "\(place): answered, the chat is at its end")
            XCTAssertNil(control(in: host), "\(place): no arrow after his answer")
            withExtendedLifetime(window) {}
        }
    }

    private let probe = TranscriptScrollProbeTests()

    /// A long day's chat in the open notch or the window, settled at its end.
    private func longChat(inWindow: Bool) async throws -> (NotchModel, NSView, NSScrollView, NSWindow) {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("TranscriptSend"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.conversation = try TranscriptScrollProbeTests.archive(day: Date(), entries: 40)
        let (host, window) = Self.host(model: model, inWindow: inWindow)
        try await settleLong(host, probe)
        let scroll = try XCTUnwrap(probe.scrollView(in: host), "the transcript's scroll view")
        return (model, host, scroll, window)
    }

    /// How far the view is above the end of the chat.
    private func gap(_ scroll: NSScrollView) -> CGFloat {
        let clip = scroll.contentView
        return max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height) - clip.bounds.minY
    }

    /// The owner's scroll up (as the trackpad moves the view).
    private func scrollUp(_ scroll: NSScrollView, by distance: CGFloat) {
        let clip = scroll.contentView
        clip.scroll(to: CGPoint(x: 0, y: max(0, clip.bounds.minY - distance)))
        scroll.reflectScrolledClipView(clip)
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
