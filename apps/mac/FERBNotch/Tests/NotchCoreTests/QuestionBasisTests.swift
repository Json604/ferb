import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// T-1346 (owner 2026-11-27, on a link question: "the ferb treats line should go in an onhover icon ro something - the
/// AI's reason is the best adn easy to undersatnd"): the task's reason comes right under the question, and code's line
/// on whose value it is (the daemon's `basis`, apart from its `detail`) sits behind a small info icon.
@MainActor
final class QuestionBasisTests: XCTestCase {
    /// A link question as the daemon sends it now (ferb-policy wording.rs, invented data from engine/fixtures).
    static let link: [String: Any] = [
        "approval_id": "q-link", "capability": "ferb.confirm", "kind": "owner_question",
        "reason": "FERB: this opens www.overleaf.com with “ceae41” in its address. Go ahead?", "options": ["Yes", "No"],
        "summary": "Open www.overleaf.com? The link includes “ceae41”",
        "why": "Open the report template from Ana's email so I can start the draft.",
        "detail": "Opening this link shows it to www.overleaf.com. Yes also lets FERB open www.overleaf.com in later tasks.",
        "basis": "FERB treats “ceae41” as yours because it read it in your signed-in mail.google.com page.",
        "exact": "https://www.overleaf.com/latex/templates/ceae41",
        "title": "Check before FERB goes on", "labels": ["Open it", "Don't open"], "corrects": true,
    ]

    func testTheLineBehindTheIconIsItsOwnFieldAndADaemonFromBeforeSendsNone() throws {
        let card = try XCTUnwrap(DaemonApproval(Self.link))
        XCTAssertEqual(card.basis, Self.link["basis"] as? String)
        XCTAssertEqual(card.detail, Self.link["detail"] as? String)
        var older = Self.link
        older["basis"] = nil
        XCTAssertNil(try XCTUnwrap(DaemonApproval(older)).basis)
        older["basis"] = ""
        XCTAssertNil(try XCTUnwrap(DaemonApproval(older)).basis, "an empty line is no line")
    }

    /// FERB_QUESTION_SHOTS=<folder>: the card drawn to PNGs there, to look at (not compared: the Mac has no pixel
    /// goldens). `mac-question-link.png` is the card as it rests; `mac-question-link-hover.png` adds the popover's own
    /// view where hovering the icon puts it (a popover is its own window, which an offscreen drawing can't hold, so
    /// that picture is put together here).
    func testDrawTheCardForLooking() throws {
        guard let folder = ProcessInfo.processInfo.environment["FERB_QUESTION_SHOTS"], !folder.isEmpty else {
            throw XCTSkip("FERB_QUESTION_SHOTS")
        }
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-question-basis"))
        let approval = try XCTUnwrap(DaemonApproval(Self.link))
        let card = ApprovalView(model: model, approval: approval).frame(width: ChatSide.width)
        try draw(card, size: CGSize(width: ChatSide.width + 40, height: 390), to: folder, "mac-question-link.png")
        let basis = try XCTUnwrap(approval.basis)
        let hover = ZStack(alignment: .topTrailing) {
            card
            QuestionBasisBubble(text: basis)
                .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.12)))
                .offset(x: -6, y: 70)
        }
        try draw(hover, size: CGSize(width: ChatSide.width + 40, height: 390), to: folder, "mac-question-link-hover.png")
    }

    private func draw<V: View>(_ view: V, size: CGSize, to folder: String, _ name: String) throws {
        let root = view.padding(20).frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color.black).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        for _ in 0..<4 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }
}
