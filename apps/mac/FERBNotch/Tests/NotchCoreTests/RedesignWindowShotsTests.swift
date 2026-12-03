import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// The redesign's window (T-1369) drawn off screen for the owner to compare with his lab, picture by picture: the
/// five places and the ten Settings tabs with the pages one step in that the shell knows, at the lab's window size
/// (1020 × 760), over the window glass's ink (no blur off screen). Written only when FERB_REDESIGN_SHOTS names a
/// folder; the test itself checks that every place draws at the window's size.
@MainActor
final class RedesignWindowShotsTests: XCTestCase {
    private func draw(_ selection: FERBWindowSelection, _ name: String) throws {
        let store = FERBWindowStore(rpc: ScriptedRPC())
        let actions = FERBAppActions(feedback: SoundFeedback(), cursor: CursorController(makePanels: false))
        let root = FERBWindowView(store: store, selection: selection, actions: actions)
            .frame(width: 1020, height: 760)
            .background(Tone.ink1)
            .environment(\.colorScheme, .dark)
        let view = NSHostingView(rootView: root)
        view.frame = CGRect(x: 0, y: 0, width: 1020, height: 760)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.fittingSize.width, 1020, accuracy: 1, name)
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else { return }
        let folder = URL(fileURLWithPath: dir).appendingPathComponent("shell", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name))
    }

    // decision: APP-1161
    func testEveryPlaceAndTabDraws() throws {
        let selection = FERBWindowSelection()
        for place in FERBSection.allCases where place != .settings {
            selection.place = WindowPlace(section: place)
            try draw(selection, "window--\(place.title.lowercased().replacingOccurrences(of: " ", with: "-")).png")
        }
        for tab in SettingsTab.allCases {
            selection.place = .settings(tab)
            try draw(selection, "settings--\(tab.title.lowercased().replacingOccurrences(of: " ", with: "-")).png")
        }
        for (tab, inside) in [(SettingsTab.general, SettingsInside.account), (.data, .everythingStored), (.about, .advanced)] {
            selection.place = .settings(tab, inside: inside)
            try draw(selection, "settings--\(tab.title.lowercased())--\(inside.id).png")
        }
    }
}
