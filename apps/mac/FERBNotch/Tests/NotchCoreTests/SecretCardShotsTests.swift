import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// The saved-secret card's states for the owner to see before it lands (owner 2026-11-29, named secrets shown back
/// after Touch ID or the Mac's password, with "a circling line depicting the timer"): kept back, shown with its ring,
/// copied, couldn't show. Drawn at the chat's width over the notch's black into FERB_SECRET_SHOTS when that names a
/// folder.
@MainActor
final class SecretCardShotsTests: XCTestCase {
    private func draw(_ card: SecretCardView, _ name: String) throws -> NSSize {
        let view = NSHostingView(rootView: card.frame(width: ChatSide.width).padding(16)
            .background(Color.black).environment(\.colorScheme, .dark))
        view.frame = CGRect(origin: .zero, size: view.fittingSize)
        view.layoutSubtreeIfNeeded()
        if let dir = ProcessInfo.processInfo.environment["FERB_SECRET_SHOTS"], !dir.isEmpty {
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        return view.fittingSize
    }

    func testTheCardsStates() throws {
        let until = Date().addingTimeInterval(22)
        let kept = try draw(SecretCardView(name: "WiFi password", place: nil, phase: .locked), "secret-1-kept.png")
        let shown = try draw(SecretCardView(name: "WiFi password", place: nil,
                                            phase: .shown(value: "orange-kettle-42", until: until)), "secret-2-shown.png")
        _ = try draw(SecretCardView(name: "WiFi password", place: nil,
                                    phase: .shown(value: "orange-kettle-42", until: until), copied: true),
                     "secret-3-copied.png")
        _ = try draw(SecretCardView(name: "Login", place: "github.com", phase: .locked), "secret-4-login.png")
        _ = try draw(SecretCardView(name: "WiFi password", place: nil,
                                    phase: .failed("Touch ID was cancelled.")), "secret-5-failed.png")
        XCTAssertGreaterThan(kept.height, 40)
        XCTAssertLessThan(abs(shown.height - kept.height), 40, "showing it doesn't make the card jump")
    }
}

/// GATE-634: the daemon's secret card (place and name, never a value) is drawn as one and kept in the stored chat as
/// it came; FERB.app's own call brings back that one entry's value for the card and nothing else.
@MainActor
final class SecretCardTests: XCTestCase {
    // decision: GATE-634
    func testTheCardComesAsTheDaemonSendsItAndShowAsksForThatOneEntry() async throws {
        let card = try XCTUnwrap(ResultCard(["type": "secret", "place": "named", "name": "WiFi password",
                                             "shown_place": NSNull()]))
        XCTAssertEqual(card.place, "named")
        XCTAssertEqual(card.name, "WiFi password")
        XCTAssertNil(card.shownPlace)
        XCTAssertNil(ResultCard(["type": "secret", "name": "WiFi password"]), "no place: not a card")
        let login = try XCTUnwrap(ResultCard(["type": "secret", "place": "https://github.example", "name": "test",
                                              "shown_place": "github.example"]))
        XCTAssertEqual(login.shownPlace, "github.example")
        // kept in the stored chat as it came
        let again = try JSONDecoder().decode(ResultCard.self, from: JSONEncoder().encode(login))
        XCTAssertEqual(again, login)

        let rpc = ScriptedRPC()
        rpc.replies["secrets.show"] = ["place": "named", "name": "WiFi password", "value": "orange-kettle-42"]
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("SecretCard"))
        let shown = await model.showSecret(place: "named", name: "WiFi password")
        XCTAssertEqual(try shown.get(), "orange-kettle-42")
        let call = try XCTUnwrap(rpc.calls.first { $0.0 == "secrets.show" })
        XCTAssertEqual(call.1["place"] as? String, "named")
        XCTAssertEqual(call.1["name"] as? String, "WiFi password")
    }
}
