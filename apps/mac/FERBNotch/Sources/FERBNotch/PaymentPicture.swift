import AppKit
import SwiftUI
import NotchCore

/// GATE-579, APP-828: a payment question's one-time picture of the payment page, fetched once by the question's id
/// (`questions.picture`, FERB.app only; the daemon hands it out once) and shared by the notch and the chat window. It
/// lives in memory only while its question is open: never saved with the chat, so a restored chat shows the card
/// without it. A picture that doesn't arrive (the call failed, the daemon had none left to give, it couldn't be read)
/// says so in one line (`missing`), never nothing (APP-887); answering never waits for it.
@MainActor
final class PaymentPictures: ObservableObject {
    /// The card's line when the daemon captured the page but FERB.app couldn't get or read the picture.
    static let notShown = "FERB couldn't show the payment page."
    @Published private(set) var images: [String: NSImage] = [:]
    @Published private(set) var missing: [String: String] = [:]
    private var asked: Set<String> = []
    private let rpc: any DaemonRPCTransport

    init(rpc: any DaemonRPCTransport) { self.rpc = rpc }

    func load(_ approval: DaemonApproval) {
        let id = approval.id
        guard approval.hasPicture, !asked.contains(id) else { return }
        asked.insert(id)
        Task { [weak self] in
            guard let self else { return }
            let reply = try? await self.rpc.call("questions.picture", params: ["approval_id": id])
            let decoded: CGImage?
            if let encoded = reply?["image"] as? String {
                decoded = await Task.detached(priority: .userInitiated, operation: {
                    PreviewFrame.decode(base64: encoded)
                }).value
            } else {
                decoded = nil
            }
            guard self.asked.contains(id) else { return }
            if let decoded {
                self.images[id] = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
            } else {
                self.missing[id] = Self.notShown
            }
        }
    }

    /// Only the open questions keep their pictures; an answered one's goes.
    func keep(_ open: Set<String>) {
        asked.formIntersection(open)
        if images.keys.contains(where: { !open.contains($0) }) { images = images.filter { open.contains($0.key) } }
        if missing.keys.contains(where: { !open.contains($0) }) { missing = missing.filter { open.contains($0.key) } }
    }
}
