#if canImport(UIKit)
import FerbGallery
import SwiftUI
import XCTest
@testable import FerbDesign

/// The redesign's comparison pictures (kb T-1369): every design screen in the states the owner's lab draws, at the
/// lab's phone size and twice its scale, written to `FERB_SHOTS_DIR` to be laid beside the lab's own pictures. Not a
/// check: it runs only when the folder is given (TEST_RUNNER_FERB_SHOTS_DIR through xcodebuild) and compares nothing.
@MainActor
final class RedesignShots: XCTestCase {
    static var folder: URL? {
        ProcessInfo.processInfo.environment["FERB_SHOTS_DIR"].map { URL(fileURLWithPath: $0) }
    }

    static func write<V: View>(_ view: V, _ name: String, size: CGSize = PhoneInsets.labSize) {
        guard let folder else { return }
        let content = view.frame(width: size.width, height: size.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(size)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    static func screen<P: View>(_ hour: Double, insets: PhoneInsets = .lab, season: Bool = false, @ViewBuilder page: () -> P) -> some View {
        PhoneScreen(moment: .lab(hour), insets: insets, season: season, glide: false, page: page)
    }

    /// The Bundle 1 parity set (one phone a picture, named as Android's), into `FERB_PARITY_DIR` when it is given.
    func testParityShots() throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_PARITY_DIR"] else { throw XCTSkip("parity pictures only when FERB_PARITY_DIR is set") }
        let folder = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, view) in ParityGallery.all {
            let content = view.frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: AnyView(content))
            renderer.proposedSize = ProposedViewSize(PhoneInsets.labSize)
            renderer.scale = 2
            if let data = renderer.uiImage?.pngData() { try data.write(to: folder.appendingPathComponent(name + ".png")) }
        }
    }

    func testShots() throws {
        try XCTSkipIf(Self.folder == nil, "comparison pictures only when FERB_SHOTS_DIR is set")
        for screen in LabScreen.allCases {
            for (time, hour) in [("noon", 12.5), ("night", 22.5)] {
                Self.write(LabScreenView(screen: screen, moment: .lab(hour), glide: false), "lab-\(screen.rawValue)-\(time)")
            }
        }
        for show in Showcases.all {
            Self.write(show.view(), "show-\(show.name)", size: CGSize(width: 402, height: 900))
        }
        for (name, view) in RedesignGallery.all {
            Self.write(view, name)
        }
    }
}
#endif
