import FerbCore
import FerbMobile
import Foundation

/// A thing tapped in the chat, open in the chat's own viewer (the owner, 2026-12-05: "a smooth curved box on the chat
/// view only, whatever size the chat is - inside it ... i wanna see every sent/attached all"; Android's model/Viewer.kt).
/// What it is decides where its bytes come from: a picture FERB showed by its id, a file of his message by its path on
/// the Mac, a file a task made by its task and place (PHN-535), a file this phone still holds, a paste's own words, a
/// link's page.
public enum Viewing: Hashable, Sendable {
    /// A picture in FERB's answer (e3 §10c): its bytes are the chat's, by id; `window`: a window of the Mac, kept out of
    /// screenshots as in the chat.
    case picture(id: String, name: String, window: Bool = false)
    /// A file he gave with a message, on the Mac at `path`; `closed`: a key place's (its own Face ID, PHN-121).
    case macFile(path: String, name: String, size: Int64 = 0, closed: Bool = false, gone: Bool = false)
    /// A file a finished task made, on its result card: fetched by the task and its place, never a path (PHN-535).
    case taskFile(taskId: String, index: Int, name: String, detail: String? = nil)
    /// A file this phone still holds (his message while its files go): read where it is.
    case held(path: String, name: String, size: Int64 = 0)
    /// A paste he gave: its whole words.
    case pasted(text: String, name: String)
    /// A pasted address: its page as the Mac read it.
    case link(url: String, name: String)

    public var name: String {
        switch self {
        case .picture(_, let n, _), .macFile(_, let n, _, _, _), .taskFile(_, _, let n, _), .held(_, let n, _), .pasted(_, let n), .link(_, let n): n
        }
    }
}

/// How the viewer shows a file, by its name: what the phone draws itself (QuickLook inside the box for the documents
/// iOS can preview), else its name with Open with.
public enum ViewKind: Equatable, Sendable {
    case picture, video, pdf, text, document, other

    /// Whether the viewer draws it (and so fetches it when it opens).
    public var draws: Bool { self != .other }

    private static let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff"]
    private static let videos: Set<String> = ["mp4", "m4v", "mov"]
    private static let texts: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "json", "log", "xml", "yaml", "yml", "toml", "ini", "conf", "cfg",
        "html", "htm", "css", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "swift", "kt", "kts", "java", "c",
        "h", "cpp", "hpp", "m", "sh", "zsh", "bash", "sql", "srt", "vtt", "tex",
    ]
    /// What QuickLook draws on an iPhone besides the kinds above: Office and iWork documents, rich text, sound, 3D.
    private static let documents: Set<String> = [
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers", "rtf", "usdz", "reality",
        "mp3", "m4a", "wav", "aac", "aif", "aiff", "caf",
    ]

    public static func of(_ name: String) -> ViewKind {
        let ext = (name as NSString).pathExtension.lowercased()
        if pictures.contains(ext) { return .picture }
        if videos.contains(ext) { return .video }
        if ext == "pdf" { return .pdf }
        if texts.contains(ext) { return .text }
        if documents.contains(ext) { return .document }
        return .other
    }
}

/// What the viewer has open: the thing, and the transfer bringing its bytes when it is a file of the Mac (`key`);
/// `sharing`: Open with was pressed, so the share sheet comes up when the bytes are here.
public struct ViewerState: Equatable, Sendable {
    public let what: Viewing
    public internal(set) var key: String?
    public internal(set) var sharing = false

    public var kind: ViewKind {
        switch what {
        case .picture: .picture
        case .pasted: .text
        case .link: .other
        default: ViewKind.of(what.name)
        }
    }
}

public extension AppModel {
    /// Opens a thing of the chat in the chat's viewer: a file the viewer draws starts coming from the Mac at once (a key
    /// place asks for Face ID first, PHN-121); one it can't draw waits for Open with.
    func view(_ what: Viewing) {
        if viewer != nil { closeViewer() }
        var v = ViewerState(what: what)
        if v.kind.draws { v.key = fetchFor(what) }
        viewer = v
    }

    /// The transfer of the open thing, when it is a file of the Mac.
    var viewerFile: FileTransfer? { viewer?.key.flatMap { k in transfers.list.first { $0.key == k } } }

    /// Closed: a key place's copy goes at once (PHN-11); a fetch the viewer started that is still under way stops and
    /// its part goes; a finished one stays in the cache like every fetched file (PHN-515).
    func closeViewer() {
        guard let v = viewer else { return }
        viewer = nil
        guard let key = v.key, let t = transfers.list.first(where: { $0.key == key }) else { return }
        if t.keyPlace || (t.viewer && t.phase != .done) { transfers.remove(key) }
    }

    /// Open with: the bytes come first when they aren't here; the share sheet shows when they are.
    func viewerOpenWith() {
        guard var v = viewer else { return }
        if v.key == nil { v.key = fetchFor(v.what) }
        v.sharing = true
        viewer = v
        if let t = viewerFile, t.phase != .done && t.phase != .running { transfers.resume(t.key) }
    }

    /// The share sheet was shown or closed: a key place's copy goes when he is back (PHN-516).
    func viewerShared() {
        guard var v = viewer else { return }
        v.sharing = false
        viewer = v
        if let key = v.key { handedOut(key) }
    }

    /// Try again after a fetch failed or stopped.
    func viewerRetry() {
        guard let v = viewer else { return }
        if let t = viewerFile {
            if t.phase == .failed { transfers.remove(t.key); viewer?.key = fetchFor(v.what) } else { transfers.resume(t.key) }
        } else {
            viewer?.key = fetchFor(v.what)
        }
    }

    private func fetchFor(_ what: Viewing) -> String? {
        switch what {
        case .macFile(let path, let name, let size, let closed, let gone):
            if gone { return nil }
            return transfers.fetch(path, name: name, size: size > 0 ? size : Int64(given[path]?.size ?? 0), keyPlace: closed, viewer: true)
        case .taskFile(let taskId, let index, let name, _):
            return transfers.fetchTaskFile(taskId, index: UInt64(index), name: name, viewer: true)
        default:
            return nil
        }
    }
}
