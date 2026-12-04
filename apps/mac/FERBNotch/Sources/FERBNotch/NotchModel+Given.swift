import AppKit
import FerbKit
import NotchCore

// What the owner gives FERB beyond files (the owner's redesign lab, APP-1192): a pasted link that becomes the link,
// a thing opened above the row before sending, and his message's sending and unsent states.

extension NotchModel {
    /// How long a pasted address sits in the field, exactly as pasted, before it lifts into the row (re.given.paste:
    /// "about a third of a second").
    static let linkLiftDelay: Duration = .milliseconds(350)

    /// The open thing's place above the row (re.given.open): a long paste's editor, a link's page, a picture, a
    /// document's first pages.
    var shownLookHeight: CGFloat {
        if let paste = shownHeldPaste { return heldLinks.contains(paste.id) ? Self.linkLookHeight : Self.shownPasteHeight }
        guard let file = shownFile else { return 0 }
        return GivenFileKind(file) == .picture ? Self.pictureLookHeight : Self.documentLookHeight
    }
    static let pictureLookHeight: CGFloat = 270
    static let documentLookHeight: CGFloat = 264
    static let linkLookHeight: CGFloat = 262

    /// A paste that is wholly one web address, place, date and time, phone number, email address, contact card or
    /// colour (GivenLink, GivenKind), just put in the field at `range`: after a moment it lifts out of the field into
    /// the row as that thing, held like a long paste (it goes out at its place, marked as a paste, APP-935); for a link
    /// FERB reads its page (`link.read`, through the daemon). Nothing happens when the words were changed meanwhile.
    func liftLink(_ text: String, at range: NSRange) {
        Task { @MainActor [weak self] in
            guard let wait = self?.liftWait else { return }
            try? await wait(Self.linkLiftDelay)
            guard let self, self.canCompose else { return }
            let draft = self.session.draft as NSString
            guard NSMaxRange(range) <= draft.length, draft.substring(with: range) == text else { return }
            let address = GivenLink.address(text)
            guard address != nil || GivenKind.of(text) != nil else { return }
            let before = self.session.draft
            let after = draft.replacingCharacters(in: range, with: "")
            self.objectWillChange.send()
            self.pasteProvenance.edit(range, with: "", in: before)
            self.session.draft = after
            let id = self.pasteProvenance.hold(address?.absoluteString ?? text, at: range.location, in: after)
            if let address {
                self.heldLinks.insert(id)
                GivenLinkPages.shared.read(address.absoluteString)
            }
            self.liftedLink = (id, text, range.location)
            self.session.edit()
            self.focusRequest = UUID()
            self.onBackgroundChange?(true)
        }
    }

    /// Command-Z straight after a link or another thing lifted: it goes back to the words that were pasted, at their
    /// place.
    /// False when there is nothing to undo this way (the field's own undo runs).
    func unliftLink() -> Bool {
        guard let lifted = liftedLink, heldPastes.contains(where: { $0.id == lifted.id }) else {
            liftedLink = nil
            return false
        }
        liftedLink = nil
        let draft = session.draft as NSString
        let at = NSRange(location: min(lifted.location, draft.length), length: 0)
        objectWillChange.send()
        pasteProvenance.removeHeld(lifted.id)
        heldLinks.remove(lifted.id)
        if shownPaste == lifted.id { _ = closeShownPaste() }
        pasteProvenance.paste(lifted.text, over: at, in: session.draft)
        session.draft = draft.replacingCharacters(in: at, with: lifted.text)
        session.edit()
        onBackgroundChange?(true)
        return true
    }

    /// A click on a picture or a document in the composer opens it above the row; a second click, Done or Escape puts
    /// it back (re.given.open). Other kinds still show in Finder.
    func toggleShownFile(_ url: URL) {
        if shownPaste != nil { _ = closeShownPaste() }
        shownFile = shownFile == url ? nil : url
        onInteraction?()
        onBackgroundChange?(true)
    }

    /// The files that go with the message: not those FERB said it can't read.
    var goingFiles: [URL] { session.attachments.filter { fileProblems[$0] == nil } }

    /// Asks FERB, before anything is sent, whether it can read these files (`files.check`, e2's contract): a file too
    /// big for it, or of a kind it can't open, says so on itself and is left out of the send. Without an answer (an
    /// older FERB) every file goes, as before.
    func checkFiles(_ urls: [URL]) {
        let paths = urls.filter(\.isFileURL).map(\.path)
        guard !paths.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self, let reply = try? await self.rpc.call("files.check", params: ["paths": paths]),
                  let files = reply["files"] as? [[String: Any]] else { return }
            for file in files {
                guard let path = file["path"] as? String, file["ok"] as? Bool == false else { continue }
                let url = URL(fileURLWithPath: path)
                guard self.session.attachments.contains(where: { $0.path == url.path }) else { continue }
                let key = self.session.attachments.first { $0.path == url.path } ?? url
                self.fileProblems[key] = Self.problem(file)
            }
        }
    }

    /// FERB's reason in the lab's words: “Too big for FERB to read · 3.2 GB”, “FERB can’t open Sketch files”.
    static func problem(_ fact: [String: Any]) -> String? {
        switch fact["why"] as? String {
        case "too_big":
            let size = (fact["size"] as? NSNumber).map { ByteCountFormatter.string(fromByteCount: $0.int64Value, countStyle: .file) }
            return "Too big for FERB to read" + (size.map { " · \($0)" } ?? "")
        case "cant_open":
            let kind = (fact["kind"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "these"
            return "FERB can’t open \(kind) files"
        default:
            return nil
        }
    }

    /// The things that go with the message besides files, in the order he gave them: his links, long pastes and the
    /// words he gave as things (a place, a time, a number; drawn as their kind from their text, GivenKind).
    var givenWithMessage: [GivenItem] {
        heldPastes.filter { !$0.text.isEmpty }.map { heldLinks.contains($0.id) ? .link($0.text) : .paste($0.text) }
    }
}

/// A pasted link's page as FERB read it (`link.read`, e2's contract): its name, the site's icon, its picture and a
/// summary. FERB.app never fetches a page itself; the daemon reads it through FERB's network proxy.
@MainActor
final class GivenLinkPages: ObservableObject {
    static let shared = GivenLinkPages()

    enum Phase: Equatable { case reading, read, unread }
    struct Page: Equatable {
        var phase: Phase
        var site: String
        var title: String?
        var summary: String?
        var picture: NSImage?
    }

    /// The daemon's `link.read`; nil (a test, the lab) asks nothing.
    var reader: ((String) async -> [String: Any]?)?
    @Published private(set) var pages: [String: Page] = [:]

    /// The page as known now: reading until FERB answers.
    func page(_ url: String) -> Page {
        pages[url] ?? Page(phase: reader == nil ? .unread : .reading, site: GivenLink.site(url))
    }

    func read(_ url: String) {
        guard pages[url] == nil || pages[url]?.phase == .unread, let reader else { return }
        pages[url] = Page(phase: .reading, site: GivenLink.site(url))
        Task { @MainActor in
            let reply = await reader(url)
            pages[url] = Self.page(url, from: reply)
        }
    }

    /// For the shots: a page in the state the view shows.
    func set(_ url: String, _ page: Page) { pages[url] = page }

    static func page(_ url: String, from reply: [String: Any]?) -> Page {
        let site = (reply?["site"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? GivenLink.site(url)
        guard let reply, reply["read"] as? Bool != false,
              let title = (reply["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return Page(phase: .unread, site: site)
        }
        if let icon = (reply["icon"] as? String).flatMap({ Data(base64Encoded: $0) }) { SiteIcons.shared.put(site, png: icon) }
        let picture = (reply["picture"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap(NSImage.init(data:))
        let summary = (reply["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Page(phase: .read, site: site, title: title, summary: summary, picture: picture)
    }
}

// MARK: - The drop place (re.given.drop)

/// A drag of things FERB can take, under way somewhere on the Mac: how many, and the files among them (for their small
/// pictures). Read from the drag pasteboard when the drag begins (PanelCoordinator's file-drag watch, which already
/// follows every drag so its windows can take the drop, APP-742); kept only while the drag lasts.
struct DropWellState: Equatable {
    var count: Int
    var files: [URL]
}

extension NotchModel {
    /// The drop place shows while a drag FERB can take is under way (owner: "a crop only box that opens on teh same
    /// height no matter wiht ferb chat thign??? it comes forward whenver im dragging???"): the closed notch grows it,
    /// and over the open chat it comes forward at the same place. Not in the tour (a drop is refused there), and not
    /// while the sticky window holds the chat (its held drag opens the window, which takes the drop).
    var dropWellShown: Bool { dropWell != nil && onIntroAction == nil && !chatInWindow }
    /// The closed notch's surface is the place.
    var showsDropWell: Bool { dropWellShown && !expanded }
    /// The place over the open chat, under the camera.
    var showsDropWellOverChat: Bool { dropWellShown && bodyVisible }

    /// The lab's `Peek`: 360 wide; the camera's band, then the 96-point place.
    var dropWellSize: CGSize {
        CGSize(width: max(360, handleWidth + 80), height: (isNotchDocked ? cutoutHeight : 0) + Space.s + 96 + Space.m)
    }

    func dragBegan(on pasteboard: NSPasteboard) {
        let items = pasteboard.pasteboardItems ?? []
        guard !items.isEmpty, dropWell == nil else { return }
        let files = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        dropWell = DropWellState(count: items.count, files: Array(files.prefix(3)))
        onBackgroundChange?(true)
    }

    func dragFinished() {
        guard dropWell != nil else { return }
        dropWell = nil
        onBackgroundChange?(true)
    }
}
