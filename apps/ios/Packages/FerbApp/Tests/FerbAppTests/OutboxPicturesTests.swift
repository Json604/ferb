#if canImport(UIKit)
@testable import FerbAppModel
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppUI

/// His messages from the phone in each state the owner judged on 2026-12-05 (a message on its way, waiting for the Mac,
/// not sent, a photo going at 40 %, a message with a file not sent), written as PNGs into the folder
/// `FERB_OUTBOX_SHOTS` names. Not a check: it runs only when the folder is given, and compares nothing.
@MainActor
final class OutboxPicturesTests: XCTestCase {
    private var folder: URL?
    private var rig: Rig!

    override func setUp() async throws {
        folder = ProcessInfo.processInfo.environment["FERB_OUTBOX_SHOTS"].map { URL(fileURLWithPath: $0) }
        rig = Rig()
    }

    override func tearDown() async throws { rig.tearDown() }

    private func write<V: View>(_ name: String, @ViewBuilder _ view: () -> V) {
        guard let folder else { return }
        let size = CGSize(width: 402, height: 420)
        let content = PhoneScreen(moment: .lab(12.5), glide: false) {
            VStack(spacing: 12) {
                FerbBubble("Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                view()
            }
            .padding(.horizontal, 16).padding(.top, 60).frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: size.width, height: size.height).stillMotion()
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(size)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    private func item(_ state: String, _ waitingFor: String? = nil) -> OutboxItem {
        OutboxItem(id: "o1", text: "Move my 3 pm to Thursday", createdAt: "2026-01-02T10:00:00+00:00", state: state, waitingFor: waitingFor,
                   reason: nil, tried: state == "failed", attachments: [], replyTo: nil)
    }

    func testOutboxPictures() async throws {
        try XCTSkipIf(folder == nil, "pictures only when FERB_OUTBOX_SHOTS is set")
        let m = rig.model()
        write("text-sending") { OutboxRow(model: m, item: item("sending")) }
        write("text-failed") { OutboxRow(model: m, item: item("failed")) }
        m.ui.linkLost = true
        write("text-waiting-for-mac") { OutboxRow(model: m, item: item("waiting", "link")) }
        m.ui.linkLost = false

        let dir = rig.root.appendingPathComponent("picked", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("IMG_2041.jpeg")
        let data = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { c in
            UIColor(Color(hex: 0xE9B97F)).setFill(); c.fill(CGRect(x: 0, y: 0, width: 300, height: 190))
            UIColor(Color(hex: 0x6F4E6E)).setFill(); c.fill(CGRect(x: 0, y: 190, width: 300, height: 110))
            UIColor.white.withAlphaComponent(0.85).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 70, y: 60, width: 60, height: 60))
        }.jpegData(compressionQuality: 0.9)!
        try data.write(to: url)
        let photo = FerbAppModel.Chip(key: "photo", name: "IMG_2041.jpeg", size: 3_200_000, path: url.path)
        _ = Thumbnail.of(photo.path, photo.name)
        await eventually("its small picture") { Thumbnail.of(photo.path, photo.name) != nil }
        let doc = FerbAppModel.Chip(key: "doc", name: "Lease agreement.pdf", size: 1_100_000, path: dir.appendingPathComponent("none.pdf").path)
        let going = Sending(id: "s1", text: "The sign by the door", chips: [photo], onMac: [], phase: .uploading, done: 1_280_000, total: 3_200_000)
        write("photo-going-40") { WithFilesRow(model: m, m: going) }
        let failed = Sending(id: "s2", text: "And the lease", chips: [doc], onMac: [], phase: .closed, total: 1_100_000)
        write("file-not-sent") { WithFilesRow(model: m, m: failed) }
    }
}
#endif
