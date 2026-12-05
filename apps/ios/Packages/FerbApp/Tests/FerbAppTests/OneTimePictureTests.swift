#if canImport(UIKit)
@testable import FerbAppModel
import FerbCore
import FerbMobile
import XCTest

/// ORCH-832: a picture FERB shows is one-time unless he keeps it. The Mac's `pictures.get` says which (`kept`); a
/// one-time one carries Keep until `pictures.keep` keeps it; one the Mac no longer has is gone and says so (Android:
/// LabCompareShotsTest's one-time picture tests).
@MainActor
final class OneTimePictureTests: XCTestCase {
    // decision: ORCH-832
    func testAOneTimePictureCarriesKeepUntilTheMacKeepsIt() async {
        let rig = Rig()
        rig.phone.shownPictures = ["pic-once": Data([1, 2, 3]), "pic-kept": Data([4, 5, 6])]
        rig.phone.keptPictures = ["pic-kept"]
        let m = rig.model()
        await m.askPictures(["pic-once", "pic-kept", "pic-gone"])?.value
        XCTAssertEqual(m.oneTimePictures, ["pic-once"], "a kept picture shows as any picture")
        XCTAssertEqual(m.picturesGone, ["pic-gone"])
        XCTAssertNil(m.keepPicture("pic-kept"), "only a one-time picture is kept by a tap")
        await m.keepPicture("pic-once")?.value
        XCTAssertTrue(rig.phone.calls.contains("keep:pic-once"))
        XCTAssertTrue(m.oneTimePictures.isEmpty)
        XCTAssertTrue(m.keepingPictures.isEmpty)
        XCTAssertNotNil(m.answerPictures["pic-once"], "kept, it stays drawn")
    }

    // decision: ORCH-832
    func testAKeepTheMacRefusesLeavesThePictureGone() async {
        let rig = Rig()
        rig.phone.shownPictures = ["pic-late": Data([1, 2, 3])]
        rig.phone.keepGone = true
        let m = rig.model()
        await m.askPictures(["pic-late"])?.value
        await m.keepPicture("pic-late")?.value
        XCTAssertEqual(m.picturesGone, ["pic-late"])
        XCTAssertNil(m.answerPictures["pic-late"])
        XCTAssertTrue(m.oneTimePictures.isEmpty)
    }
}
#endif
