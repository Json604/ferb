import CoreGraphics
import Foundation
import SwiftUI
import XCTest
@testable import FerbDesign

/// The redesign's phone tokens (kb APP-1161, T-1369) against the owner's lab: ~/Desktop/ferb-ui-redesign tokens.json
/// (sha256 70332b51343b98aa4d3cb8d978731799338335fdf75af9b0534f1bf96fa9800c, 3 December) and Sources/FerbKit/Phone.swift,
/// whose numbers are written out here, and Android's copy of tokens.json when it is there
/// (apps/android/design/src/test/resources/lab/redesign-tokens.json, its RedesignTokensTest): the two phones read the
/// same numbers (PHN-416, PHN-801).
final class RedesignTokensTests: XCTestCase {
    static let phoneColours: [String: String] = [
        "ferb": "#000000", "ferbLifted": "#1A1917", "ferbFill": "#2C2C2E", "onFerbDim": "#A3A19D",
        "paper": "#FFFFFF", "onPaperDim": "#666666", "onPaperFaint": "#8E8E8E", "paperFill": "#F2F2F2", "paperLine": "#E8E8E8",
        "amber": "#F5AE4B", "amberOnPaper": "#B06A00", "red": "#C4291D", "redOnFerb": "#FFA69E", "blueOnFerb": "#9CC7FF",
    ]

    static var swiftColours: [String: Color] {
        ["ferb": PhoneTone.ferb, "ferbLifted": PhoneTone.ferbLifted, "ferbFill": PhoneTone.ferbFill, "onFerbDim": PhoneTone.onFerbDim,
         "paper": PhoneTone.paper, "onPaperDim": PhoneTone.onPaperDim, "onPaperFaint": PhoneTone.onPaperFaint,
         "paperFill": PhoneTone.paperFill, "paperLine": PhoneTone.paperLine, "amber": PhoneTone.amber,
         "amberOnPaper": PhoneTone.amberOnPaper, "red": PhoneTone.red, "redOnFerb": PhoneTone.redOnFerb, "blueOnFerb": PhoneTone.blueOnFerb]
    }

    // decision: APP-1161, PHN-416
    func testThePhonesColoursAreTheRedesigns() throws {
        for (name, hex) in Self.phoneColours {
            XCTAssertEqual(LabNumbersTests.hex(try XCTUnwrap(Self.swiftColours[name])).0, hex, name)
        }
        XCTAssertEqual(LabNumbersTests.hex(Lamps.redSoft).0, "#FFA69E")
        XCTAssertEqual(LabNumbersTests.hex(Lamps.orange).0, "#FA8A3C")
        // a card's deep tint: amber and red at 22 %, the cool blue at 13 % (paused and updated)
        XCTAssertEqual(LabNumbersTests.hex(CardTint.asking.phoneWash).1, 0.22, accuracy: 0.002)
        XCTAssertEqual(LabNumbersTests.hex(CardTint.failed.phoneWash).1, 0.22, accuracy: 0.002)
        XCTAssertEqual(LabNumbersTests.hex(CardTint.updated.phoneWash).0, "#3B82F6")
        XCTAssertEqual(LabNumbersTests.hex(CardTint.updated.phoneWash).1, 0.13, accuracy: 0.002)
    }

    // decision: APP-1161
    func testTheTypeRadiiAndSpaceAreTheRedesigns() {
        let sizes: [(PhoneInk, CGFloat, Font.Weight)] = [(.greeting, 40, .medium), (.title, 28, .semibold), (.heading, 20, .semibold),
                                                         (.body, 16, .regular), (.strong, 16, .semibold), (.note, 14, .regular),
                                                         (.label, 14, .semibold), (.caption, 12, .medium), (.status, 13, .medium)]
        for (role, size, weight) in sizes {
            XCTAssertEqual(role.size, size, "\(role) size")
            XCTAssertEqual(role.weight, weight, "\(role) weight")
        }
        XCTAssertEqual(PhoneInk.greeting.tracking, -0.8)
        XCTAssertEqual(PhoneInk.title.tracking, -0.8)
        XCTAssertEqual(PhoneInk.heading.tracking, -0.3)
        XCTAssertEqual(PhoneInk.body.tracking, 0)
        XCTAssertEqual([PhoneRadius.sheet, PhoneRadius.card, PhoneRadius.inner, PhoneRadius.chip], [38, 28, 20, 12])
        XCTAssertEqual(Spacing.all, [2, 4, 8, 12, 16, 24, 32])
        XCTAssertEqual([PhoneMetric.hitTarget, PhoneMetric.pill], [44, 52])
    }

    /// FERB's black lifts over a dark sky (the lab's dawn, dusk and night) and stays black over a lit one.
    // decision: APP-1161
    func testFerbsBlackLiftsOverADarkSky() {
        XCTAssertEqual(LabNumbersTests.hex(FerbSurface.of(lightTop: 0.31)).0, "#1A1917")
        XCTAssertEqual(LabNumbersTests.hex(FerbSurface.of(lightTop: 0.60)).0, "#000000")
        XCTAssertEqual(LabNumbersTests.hex(FerbSurface.of(lightTop: SkyMoment.lab(22.5).look.lightTop)).0, "#1A1917")
        XCTAssertEqual(LabNumbersTests.hex(FerbSurface.of(lightTop: SkyMoment.lab(12.5).look.lightTop)).0, "#000000")
    }

    /// Android's copy of the lab's tokens.json, when it is there, says the same.
    // decision: PHN-416
    func testAndroidsCopyOfTheTokensAgrees() throws {
        let url = LabNumbersTests.repo.appendingPathComponent("apps/android/design/src/test/resources/lab/redesign-tokens.json")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("Android has no copy of the redesign's tokens.json yet") }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let phone = try XCTUnwrap(((json["color"] as? [String: Any])?["phone"]) as? [String: Any])
        for (name, hex) in Self.phoneColours {
            guard let v = phone[name] as? String else { continue }
            XCTAssertEqual(v.uppercased(), hex, name)
        }
        let type = try XCTUnwrap(((json["type"] as? [String: Any])?["phone"]) as? [String: [String: Any]])
        XCTAssertEqual((type["body"]?["size"] as? NSNumber)?.doubleValue, 16)
        XCTAssertEqual((type["greeting"]?["size"] as? NSNumber)?.doubleValue, 40)
    }
}
