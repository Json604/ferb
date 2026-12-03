import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// L34 Phase G: after a new build's setup settles, the notch says "Updated to <version>" once; the menu offers an
/// update only while one waits for a click; Settings → General shows the switch and what the updater is doing.
@MainActor
final class UpdateWiringTests: XCTestCase {
    private func model() -> NotchModel {
        NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-update"))
    }

    // decision: APP-750, APP-1107
    func testTheNotchSaysUpdatedToOncePerNewVersion() {
        let model = model()
        model.preferences.set("202610250900", forKey: NotchModel.lastBuildKey)
        model.preferences.set("0.27.1", forKey: NotchModel.lastVersionKey)
        let info: [String: Any] = ["CFBundleVersion": "202611010900", "CFBundleShortVersionString": "0.28.0"]
        model.noteUpdate(info: info)
        // an alert above the composer, never kept in the chat (APP-1107)
        XCTAssertEqual(model.alerts.map(\.text), ["Updated to 0.28.0"])
        XCTAssertTrue(model.conversation.notices.isEmpty)
        model.noteUpdate(info: info)                                       // the same build again
        model.noteUpdate(info: ["CFBundleVersion": "202611011500", "CFBundleShortVersionString": "0.28.0"])  // rebuilt
        XCTAssertEqual(model.alerts.count, 1)
        XCTAssertEqual(model.preferences.string(forKey: NotchModel.lastBuildKey), "202611011500")
        XCTAssertEqual(model.preferences.string(forKey: NotchModel.lastVersionKey), "0.28.0")
    }

    // decision: APP-750, STORE-403
    func testAnOlderBuildsLineForTheSameVersionIsntRepeated() {
        let model = model()                       // 0.27.1 as it was: only the build recorded, its line keyed by build
        model.preferences.set("202611051241", forKey: NotchModel.lastBuildKey)
        // its line saved in the chat then (kept, not drawn: APP-1107)
        let saved = #"{"turns": [], "replies": [], "notices": [{"id": "update-202611051241", "#
            + #""entryID": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "createdAt": 0, "text": "Updated to 0.27.1"}]}"#
        model.conversation = try! JSONDecoder().decode(ConversationArchive.self, from: Data(saved.utf8))
        model.noteUpdate(info: ["CFBundleVersion": "202611060900", "CFBundleShortVersionString": "0.27.1"])
        XCTAssertEqual(model.conversation.notices.count, 1)
        XCTAssertTrue(model.alerts.isEmpty)
    }

    func testAFirstLaunchSaysNothing() {
        let model = model()
        model.noteUpdate(info: ["CFBundleVersion": "202611010900", "CFBundleShortVersionString": "0.28.0"])
        XCTAssertTrue(model.conversation.notices.isEmpty)
        XCTAssertTrue(model.alerts.isEmpty)
        XCTAssertEqual(model.preferences.string(forKey: NotchModel.lastBuildKey), "202611010900")
    }

    func testTheMenuOffersAnUpdateOnlyWhileOneWaits() {
        func titles(_ offer: String?) -> [String] {
            StatusMenu.entries(state: .ready, paused: false, stopped: false, appName: "FERB", canSetUp: false,
                               hasWindow: true, updateOffer: offer).compactMap {
                if case .item(let title, _, _) = $0 { return title }
                return nil
            }
        }
        XCTAssertFalse(titles(nil).contains { $0.hasPrefix("Install FERB") })
        XCTAssertTrue(titles("0.28.0").contains("Install FERB 0.28.0"))
        XCTAssertTrue(StatusMenu.entries(state: .ready, paused: false, stopped: false, appName: "FERB", canSetUp: false,
                                         hasWindow: true, updateOffer: "0.28.0")
            .contains(.item("Install FERB 0.28.0", .installUpdate, key: "")))
    }

    func testTheUpdatesSectionLaysOut() {
        let updates = UpdateCoordinator(rpc: ScriptedRPC())
        updates.found(version: "0.28.0")
        let page = ListCard { UpdateRows(updates: updates, version: "0.28.0", said: .constant(nil)) }
        let hosting = NSHostingView(rootView: page.frame(width: 700, height: 500))
        hosting.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        hosting.layout()
        XCTAssertGreaterThan(hosting.fittingSize.width, 0)
    }
}
