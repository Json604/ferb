import AppKit
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// ORCH-832: a picture FERB shows is one-time unless he keeps it: the daemon's `pictures.get` says which (`kept`), a
/// one-time one carries its "One-time" mark with Keep until `pictures.keep` keeps it, and one that's gone says it was
/// a one-time picture. A question's picture (a check's too) is keepable by the id the question names.
@MainActor
final class OneTimePictureTests: XCTestCase {
    /// A 1×1 PNG.
    private let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

    private func card(_ id: String) -> ResultCard {
        ResultCard(["type": "picture", "id": id, "from": "page", "line": "The booking page"])!
    }

    // decision: ORCH-832
    func testAOneTimePictureCarriesItsMarkUntilHeKeepsIt() async {
        let pictures = ShownPictures()
        let png = png
        pictures.fetch = { id in ["id": id, "mime": "image/png", "image": png, "kept": id == "pic-kept"] }
        var asked: [String] = []
        pictures.keepCall = { id in asked.append(id); return true }
        let once = card("pic-once"), kept = card("pic-kept")
        pictures.load(once)
        pictures.load(kept)
        await eventually { pictures.path(once) != nil && pictures.path(kept) != nil }
        XCTAssertTrue(pictures.isOneTime(once))
        XCTAssertFalse(pictures.isOneTime(kept), "a kept picture shows as any picture")
        pictures.keep(["pic-once", "pic-kept"])
        XCTAssertTrue(pictures.keeping.contains("pic-once"), "the tap shows at once")
        await eventually { pictures.keeping.isEmpty }
        XCTAssertFalse(pictures.isOneTime(once))
        XCTAssertNotNil(pictures.path(once))
        XCTAssertEqual(asked, ["pic-once"], "only a one-time picture is asked to be kept")
    }

    // decision: ORCH-832
    func testAKeepFERBCanNoLongerDoLeavesTheOneTimePictureGoneAndAnUnansweredOneKeepable() async {
        let pictures = ShownPictures()
        pictures.set("pic-late", path: "/tmp/late.png", oneTime: true)
        pictures.set("pic-offline", path: "/tmp/offline.png", oneTime: true)
        pictures.keepCall = { id in id == "pic-late" ? false : nil }
        pictures.keep(["pic-late", "pic-offline"])
        await eventually { pictures.keeping.isEmpty }
        XCTAssertTrue(pictures.isGone(card("pic-late")))
        XCTAssertEqual(ShownPictures.goneLine, "This one-time picture is gone.")
        XCTAssertTrue(pictures.isOneTime(card("pic-offline")), "Keep is there again")
    }

    // decision: ORCH-832
    func testAQuestionsPictureIsKeptByTheIdTheQuestionNames() {
        let shown = DaemonApproval(["approval_id": "ap-1", "kind": "owner_question",
                                    "pictures": [["id": "pic-9", "from": "window", "kept": false]]])!
        XCTAssertEqual(shown.pictureID, "pic-9")
        XCTAssertFalse(shown.pictureKept)
        let page = DaemonApproval(["approval_id": "ap-2", "kind": "owner_question", "picture": true])!
        XCTAssertEqual(page.pictureID, "pic-ap-2", "the payment page's picture, by its question")
        let kept = DaemonApproval(["approval_id": "ap-3", "kind": "owner_question",
                                   "pictures": [["id": "pic-3", "kept": true]]])!
        XCTAssertTrue(kept.pictureKept)
        XCTAssertNil(DaemonApproval(["approval_id": "ap-4", "kind": "owner_question"])!.pictureID)
    }
}
