import AppKit
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// Owner 2026-12-05: "btw the noth open close doesnt keep where it was scrolled till. fix thsi". Scrolled up in today's
/// chat, the notch closed and opened again comes back where he left it: the same rows at the same place. While the
/// notch is closed it may show something else in the chat's place (FERB's words, a reminder, the drop place): NotchView
/// then mounts no chat body, and the chat built again opened at its end. Driven through the real PanelCoordinator (its
/// panel, its hosting view, its close and open), as the app does.
@MainActor
final class NotchReopenPlaceTests: XCTestCase {
    private let probe = TranscriptScrollProbeTests()

    private struct Harness {
        let model: NotchModel
        let coordinator: PanelCoordinator
    }

    private func harness(_ name: String) throws -> Harness {
        _ = NSApplication.shared
        guard NSScreen.screens.first != nil else { throw XCTSkip("Needs a display") }
        let defaults = scratchDefaults(name)
        NotchDocking.save(true, in: defaults)
        let model = NotchModel(rpc: ScriptedRPC(), preferences: defaults)
        model.conversation = try TranscriptScrollProbeTests.archive(day: Date(), entries: 40)
        // the day's earlier requests open (a long chat, not "N earlier today" folded, RQ-G21)
        model.expandedText.toggle(NotchModel.earlierTodayFold)
        let coordinator = PanelCoordinator(model: model, defaults: defaults, windows: { [] })
        coordinator.updateScreen()
        return Harness(model: model, coordinator: coordinator)
    }

    private func host(_ h: Harness) throws -> NSView {
        let panel = try XCTUnwrap(NSApp.windows.first { $0.delegate === h.coordinator } as? NotchPanel, "the notch's panel")
        return try XCTUnwrap(panel.contentView)
    }

    /// The transcript the open notch shows now (a closed notch showing something else builds it again on opening).
    private func transcript(_ h: Harness) throws -> NSScrollView {
        try XCTUnwrap(probe.scrollView(in: try host(h)), "the transcript's scroll view")
    }

    /// Laid out, and the notch's own spring over (it runs on real time).
    private func settle(_ h: Harness) async throws {
        let view = try host(h)
        for _ in 0..<3 { await probe.settle(view) }
        try await Task.sleep(nanoseconds: 800_000_000)
        for _ in 0..<3 { await probe.settle(view) }
    }

    /// The message rows in view and where each stands in the view (0 is the view's top), by entry.
    private func shown(_ scroll: NSScrollView) -> [String: CGFloat] {
        guard let table = scroll.documentView as? ListTable, let list = table.list else { return [:] }
        let clip = scroll.contentView
        var places: [String: CGFloat] = [:]
        let range = table.rows(in: clip.bounds)
        for i in range.location..<min(list.rows.count, range.location + range.length) {
            let key = list.rows[i].key
            guard TranscriptTarget.isEntry(key) else { continue }
            places[key] = table.rect(ofRow: i).minY - clip.bounds.minY
        }
        return places
    }

    /// The same rows at the same places, to the half point (AppKit lines the chat up with the display's pixels while the
    /// notch's spring scales it: parts of a point each time, which the chat puts back once the spring is over).
    private func assertSamePlaces(_ after: [String: CGFloat], _ before: [String: CGFloat], _ what: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(after.keys), Set(before.keys), "\(what): the same messages in view", file: file, line: line)
        for (key, y) in before {
            guard let now = after[key] else { continue }
            XCTAssertEqual(now, y, accuracy: 0.5, "\(what): \(key) where it stood", file: file, line: line)
        }
    }

    private func atEnd(_ scroll: NSScrollView) -> Bool {
        let clip = scroll.contentView
        let most = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
        return clip.bounds.minY >= most - TranscriptFollow.bottomSlack
    }

    /// He scrolls up, as the trackpad moves the view.
    private func scrollUp(_ h: Harness, steps: Int) async throws {
        let scroll = try transcript(h)
        let clip = scroll.contentView
        for _ in 0..<steps {
            clip.scroll(to: CGPoint(x: 0, y: max(0, clip.bounds.minY - 60)))
            scroll.reflectScrolledClipView(clip)
            await probe.settle(try host(h))
        }
        try await settle(h)
        XCTAssertFalse(atEnd(scroll), "scrolled up from the end")
    }

    // decision: APP-1217, APP-815, APP-745
    func testTheNotchOpensAgainWhereTheOwnerHadScrolled() async throws {
        for showsSomethingClosed in [true, false] {
            let what = showsSomethingClosed ? "FERB's words on the closed notch" : "closed with nothing on it"
            let h = try harness("NotchReopenPlace")
            defer { h.coordinator.tearDown() }
            h.model.expand()
            try await settle(h)
            try await scrollUp(h, steps: 8)
            let before = shown(try transcript(h))
            XCTAssertFalse(before.isEmpty, "\(what): messages in view")
            if showsSomethingClosed { try shot(h, "1-scrolled-up-before-closing.png") }

            for round in 1...3 {
                h.model.collapse()
                try await settle(h)
                if showsSomethingClosed {
                    // the closed notch shows FERB's words in the chat's place (re.notch.closed): no chat body mounted
                    h.model.acknowledgement.show("On it: checking the opening hours.")
                    try await settle(h)
                    XCTAssertNotNil(h.model.compactContent, "\(what): the closed notch shows his words")
                }
                h.model.expand()
                try await settle(h)
                let scroll = try transcript(h)
                if showsSomethingClosed && round == 1 { try shot(h, "2-opened-again.png") }
                assertSamePlaces(shown(scroll), before, "\(what), open \(round)")
                XCTAssertFalse(atEnd(scroll), "\(what), open \(round): not taken to the end")
            }
        }
    }

    /// Scrolled up, something new arrives while the closed notch shows something else: he comes back where he was,
    /// with "New message" at the chat's foot, as the follow rules show it when he is up (APP-1148).
    // decision: APP-1217, APP-1148, APP-815
    func testWhatArrivedWhileClosedIsNewsWhereHeLeftIt() async throws {
        let h = try harness("NotchReopenNews")
        defer { h.coordinator.tearDown() }
        h.model.expand()
        try await settle(h)
        try await scrollUp(h, steps: 8)
        let before = shown(try transcript(h))
        h.model.collapse()
        try await settle(h)
        h.model.acknowledgement.show("Your timer is done.")
        h.model.conversation.begin(id: UUID(), request: "And which of them open on Sunday?", sources: [])
        try await settle(h)
        h.model.expand()
        try await settle(h)
        assertSamePlaces(shown(try transcript(h)), before, "news while closed")
        let control = try XCTUnwrap(footControl(in: try host(h)), "the way down to what arrived")
        XCTAssertNotNil(control.title, "it says something new is below")
    }

    /// At the end, the notch opens again at the end; something new that came while it was closed is followed there,
    /// as the follow rules always did.
    // decision: APP-1217, APP-1148, APP-720
    func testAtTheEndTheNotchOpensAgainAtTheEndWithWhatCameMeanwhile() async throws {
        for showsSomethingClosed in [true, false] {
            let h = try harness("NotchReopenEnd")
            defer { h.coordinator.tearDown() }
            h.model.expand()
            try await settle(h)
            h.model.collapse()
            try await settle(h)
            if showsSomethingClosed { h.model.acknowledgement.show("On it: checking the opening hours.") }
            h.model.conversation.begin(id: UUID(), request: "And which of them open on Sunday?", sources: [])
            try await settle(h)
            h.model.expand()
            try await settle(h)
            XCTAssertTrue(atEnd(try transcript(h)), "at the end, with the newest (closed showing something: \(showsSomethingClosed))")
        }
    }

    /// With FERB_REOPEN_SHOTS naming a folder, the open notch drawn there as a PNG for the owner's review (never his
    /// screen).
    private func shot(_ h: Harness, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REOPEN_SHOTS"], !dir.isEmpty else { return }
        let view = try host(h)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    /// The foot's control, by the mark it carries (an offscreen window builds no accessibility tree).
    private func footControl(in view: NSView) -> TranscriptJumpButton.Mark? {
        if let mark = view as? TranscriptJumpButton.Mark, !mark.isHiddenOrHasHiddenAncestor, mark.window != nil {
            return mark
        }
        return view.subviews.lazy.compactMap { self.footControl(in: $0) }.first
    }
}
