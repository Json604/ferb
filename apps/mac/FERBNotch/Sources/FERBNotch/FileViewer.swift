import AppKit
import AVFoundation
import AVKit
import FerbKit
import NotchCore
import PDFKit
import QuickLookThumbnailing
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

// FERB's own file viewer (owner, 2026-12-05: "i want an in app asset opening, zoom interact etcet eveyrhgin from video,
// image, text and to doc"; he agreed it replaces APP-1222's "a click shows it in Finder" everywhere in FERB.app, Show
// in Finder staying in the right-click menu). A click on any file in FERB.app opens it here, and since his next word
// ("i dont like the preview that opens of ferb's own asset viewer. its like a separte window. i want a smooth curved box
// on teh chat view only, whatever size the chat is - inside it") in no window: a rounded box over the chat (or the FERB
// window's page) it was clicked in, at that place's size (FileViewerSpot). A picture fits and zooms (pinch,
// double-click, Command +/−/0) and pans; a video or a sound plays with FERB's bar under it (FileViewerPlayerBar); a
// PDF scrolls, zooms and its text selects and copies; text and code select and scroll, code in a monospaced face; anything else is Quick Look's
// own preview. Every box has the file's name, Open in <its app>, Show in Finder, Share and × (Esc, or a click beside
// it). It opens only on his click and takes no focus (rule 10). Its head is the redesign lab's look at a thing before
// sending (re.given.open, `LookHead`: the name, what it is, the way back). A file still waiting in the composer opens
// here too, as a sent one does (owner, 2026-12-05: "gotta fix this in app preview"), and the box grows out of the card
// that was clicked and shrinks back into it (FileViewerSpot).

/// What a file is, for the view it opens in.
enum FileViewKind: Equatable {
    case picture
    case video
    case audio
    case pdf
    /// Text, monospaced when it is code (source, scripts, JSON, XML, YAML, CSV, logs).
    case text(code: Bool)
    /// RTF: its own fonts and colours, on a page.
    case richText
    /// Anything else: Quick Look's preview.
    case other

    /// Bigger text files open in Quick Look's preview, which pages them, instead of being laid out whole (agent's
    /// ruling: a view limit, not a limit on what can be opened).
    static let textLimit = 10 * 1024 * 1024

    init(_ url: URL) {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        self = Self.kind(values?.contentType ?? UTType(filenameExtension: url.pathExtension),
                         size: values?.fileSize ?? 0, looksLikeText: { Self.looksLikeText(url) })
    }

    static func kind(_ type: UTType?, size: Int, looksLikeText: () -> Bool) -> FileViewKind {
        let small = size <= textLimit
        guard let type else { return small && looksLikeText() ? .text(code: false) : .other }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .picture }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .movie) || type.conforms(to: .audiovisualContent) { return .video }
        if type.conforms(to: .rtf) || type.conforms(to: .flatRTFD) { return .richText }
        // a web page is drawn by Quick Look, not shown as its source
        if type.conforms(to: .html) || type.conforms(to: .webArchive) { return .other }
        guard small else { return .other }
        let code: [UTType] = [.sourceCode, .script, .json, .xml, .yaml, .delimitedText, .log]
        if code.contains(where: type.conforms(to:)) { return .text(code: true) }
        if type.conforms(to: .text) { return .text(code: false) }
        // a file with no known kind (a config, a file with no extension) is text when it reads as text
        if type.isDynamic || type == .data { return looksLikeText() ? .text(code: false) : .other }
        return .other
    }

    /// The file's start is UTF-8 with no NUL byte.
    static func looksLikeText(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 8192)) ?? Data()
        return looksLikeText(head)
    }

    static func looksLikeText(_ head: Data) -> Bool {
        guard !head.contains(0) else { return false }
        // a character cut at the end of the sample still counts
        for cut in 0...min(3, head.count) where String(data: head.dropLast(cut), encoding: .utf8) != nil { return true }
        return false
    }

    /// A folder (not an app or another bundle) has no viewer: it shows in Finder.
    static func isFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }
}

/// A view in the viewer that zooms.
@MainActor
protocol FileZooming: AnyObject {
    /// How large it shows, in percent (the fitted picture or page counts as what it is, not as 100).
    var zoomPercent: Int { get }
    var onZoomChange: (() -> Void)? { get set }
    func zoom(in: Bool)
    /// Back to how it opened: fitted to the box, or the text's own size.
    func zoomReset()
}

/// One open file: its view, built once, and what the header shows.
@MainActor
final class FileViewerContent: ObservableObject {
    let url: URL
    private(set) var kind: FileViewKind
    private(set) var view: NSView!
    private(set) var zoomer: FileZooming?
    @Published private(set) var zoomPercent: Int?
    @Published private(set) var detail = ""
    let appName: String?
    weak var shareAnchor: NSView?
    /// A video's or a sound's player and FERB's own bar for it (FileViewerPlayerBar), shown under it the whole time.
    private(set) var playback: FilePlayback?
    private var length: String?
    private var observers: [NSObjectProtocol] = []

    /// `quickLook` lends the place's one Quick Look preview, for a file the views below can't show.
    init(url: URL, quickLook: () -> QLPreviewView? = { nil }) {
        self.url = url
        kind = FileViewKind(url)
        appName = NSWorkspace.shared.urlForApplication(toOpen: url).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        }
        view = build(quickLook: quickLook)
        if let zoomer {
            zoomer.onZoomChange = { [weak self] in self?.zoomPercent = self?.zoomer?.zoomPercent }
            zoomPercent = zoomer.zoomPercent
        }
        detail = describe()
        makePoster()
        if let pdf = view as? ZoomingPDFView {
            observers.append(NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: pdf, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.detail = self?.describe() ?? "" }
            })
        }
        if kind == .video || kind == .audio {
            let asset = AVURLAsset(url: url)
            Task { [weak self] in
                guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite else { return }
                self?.length = Self.length(seconds)
                self?.detail = self?.describe() ?? ""
            }
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// A video's length as the given things write it ("0:42", "1:02:05").
    nonisolated static func length(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    var name: String { url.lastPathComponent }

    func zoom(in bigger: Bool) { zoomer?.zoom(in: bigger) }
    func zoomReset() { zoomer?.zoomReset() }

    /// The chat it is in folded away: a playing video or sound stops where it is.
    func pause() { playback?.pause() }

    // MARK: Its picture while the box grows and shrinks (FileViewerGhost)

    enum PosterPlace { case fitsOwnSize, fits, page }
    /// A picture of the file, as its view will open it: the picture itself, a document's first page, a video's first
    /// frame, Quick Look's thumbnail. All but the picture come a moment later; until then a video's and Quick Look's
    /// show its icon.
    @Published private(set) var poster: NSImage?
    private(set) var posterPlace = PosterPlace.fits
    /// Text has no picture to wait for: its box grows dark and its words show when it lands.
    var showsIconUntilPoster: Bool {
        switch kind {
        case .text, .richText, .picture, .pdf: return false
        case .video, .audio, .other: return true
        }
    }

    /// What the file's view shows behind the file, so the growing box is already that colour.
    var bodyColor: Color {
        switch view {
        case is PictureScrollView, is AVPlayerView: return .black
        case is ZoomingPDFView: return Color(white: 0.06)
        case let text as TextScrollView: return text.isRich ? .white : Color(white: 0.04)
        default: return .clear
        }
    }

    private func makePoster() {
        switch view {
        case let picture as PictureScrollView:
            poster = picture.image
            posterPlace = .fitsOwnSize
        case is ZoomingPDFView:
            // its first page, made off the main thread so the box starts growing at once
            posterPlace = .page
            thumbnail(CGSize(width: 900, height: 1200))
        case is AVPlayerView where kind == .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1400, height: 1400)
            Task { [weak self] in
                guard let frame = try? await generator.image(at: .zero).image else { return }
                self?.poster = NSImage(cgImage: frame, size: .zero)
            }
        case is QuickLookView:
            thumbnail(CGSize(width: 600, height: 600))
        default:
            break
        }
    }

    private func thumbnail(_ size: CGSize) {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                   representationTypes: .thumbnail)
        Task { [weak self] in
            guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return }
            self?.poster = made.nsImage
        }
    }

    /// What the box shows now, for it to shrink with as it closes; nil where the window server draws the file (a
    /// PDF's pages, a video, Quick Look), which a view's own drawing never holds: its poster stands in.
    func snapshot() -> NSImage? {
        guard view is PictureScrollView || view is TextScrollView, view.bounds.width >= 1, view.bounds.height >= 1,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    /// The box closed: a playing video stops and lets its file go.
    func tearDown() {
        playback?.stop()
        (view as? AVPlayerView)?.player = nil
        playback = nil
        (view as? QuickLookView)?.release()
    }

    // MARK: Building the view

    private func build(quickLook: () -> QLPreviewView?) -> NSView {
        switch kind {
        case .picture:
            if let image = NSImage(contentsOf: url), image.isValid, image.size.width > 0 {
                let view = PictureScrollView(image: image)
                zoomer = view
                return view
            }
        case .pdf:
            if let document = PDFDocument(url: url), !document.isLocked {
                let view = ZoomingPDFView()
                view.document = document
                view.displayMode = .singlePageContinuous
                view.displaysPageBreaks = true
                view.autoScales = true
                view.backgroundColor = NSColor(white: 0.06, alpha: 1)
                zoomer = view
                return view
            }
        case .video, .audio:
            // AVKit's own bar is off: it showed over the picture and hid by its own pointer rules, going as he reached
            // for it (owner, 2026-12-05: "as soon as i take cursor to play the bottom media bar vanishes"). FERB's bar
            // (FileViewerPlayerBar) sits under the picture, outside AVKit's view, and stays while the box is open.
            let player = AVPlayer(url: url)
            playback = FilePlayback(player: player)
            let view = AVPlayerView()
            view.player = player
            view.controlsStyle = .none
            view.videoGravity = .resizeAspect
            return view
        case .text(let code):
            if let text = Self.readText(url) {
                let view = TextScrollView(text: text, code: code)
                zoomer = view
                return view
            }
        case .richText:
            if let text = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
                let view = TextScrollView(rich: text)
                zoomer = view
                return view
            }
        case .other:
            break
        }
        // what the views above couldn't read, and every other kind: Quick Look's preview
        kind = .other
        return QuickLookView(url: url, preview: quickLook())
    }

    static func readText(_ url: URL) -> String? {
        var encoding = String.Encoding.utf8
        if let text = try? String(contentsOf: url, usedEncoding: &encoding) { return text }
        guard let data = try? Data(contentsOf: url), !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// What the head says beside the name, as the lab's look does (re.given.open, `LookHead`): a picture's size in
    /// pixels, the page showing of a document's pages, a video's length, a text's lines, else the file's kind; then
    /// the file's size.
    private func describe() -> String {
        let values = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey])
        var parts: [String] = []
        switch view {
        case let picture as PictureScrollView:
            if let rep = picture.image.representations.first, rep.pixelsWide > 0 {
                parts.append("\(rep.pixelsWide) × \(rep.pixelsHigh)")
            }
        case let pdf as ZoomingPDFView:
            if let document = pdf.document {
                let shown = pdf.currentPage.map { document.index(for: $0) + 1 } ?? 1
                parts.append("Page \(shown) of \(document.pageCount)")
            }
        case let text as TextScrollView where !text.isRich:
            let lines = text.text.split(separator: "\n", omittingEmptySubsequences: false).count
            parts.append(lines == 1 ? "1 line" : "\(lines) lines")
        case is AVPlayerView:
            if let length { parts.append(length) }
        default:
            if let type = values?.localizedTypeDescription { parts.append(type) }
        }
        if let size = values?.fileSize { parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Where it opens

/// The place a file opens in (owner, 2026-12-05: "i want a smooth curved box on teh chat view only, whatever size the
/// chat is - inside it", replacing the viewer's own window): the chat holds one (`NotchModel.fileViewer`, shown by the
/// notch or the sticky window, whichever holds the chat) and the FERB window's pages hold one
/// (`FERBWindowStore.viewer`). What is open shows as a rounded box over that place's own frame, so nothing resizes,
/// moves or takes the keyboard when it opens. A card finds its place through `\.fileViewerSpot`; with none it is the
/// chat's.
///
/// The box grows out of the card that was clicked and shrinks back into it (owner, 2026-12-05: "i didnt wanted an
/// abrupt open in both, it shoudl be smooth expanded transition with curved borders"): a drawn stand-in
/// (`FileViewerGhost`: the box's black glass, the file's name, a picture of the file) moves between the card and the
/// box with its corners rounded all the way, its insides fading in as it grows. The file's own view waits hidden at the
/// box's full size and shows only once the stand-in has landed, which then fades off it, so a PDF, a video or Quick
/// Look never shows at full size before the box has grown. Closing shrinks the stand-in into the card where it is now
/// (or, with the card out of sight, fades it as it shrinks a little). With Reduce Motion the box only cross-fades.
@MainActor
final class FileViewerSpot: ObservableObject {
    @Published private(set) var content: FileViewerContent?
    /// The open file's own view shows: false while its box is still growing out of the card.
    @Published private(set) var revealed = false
    /// The stand-in moving between the card and the box, while one moves.
    @Published private(set) var morph: FileViewerMorph?
    /// Quick Look's one preview in this place, made when a file first needs it and lent to every other file it shows.
    /// FERB never closes it: closing a Quick Look before it had activated aborted the app (APP-715's crash).
    private var quickLook: QLPreviewView?
    /// The card the open file was clicked on (none for one opened from a button or a list), held weakly.
    private var card = WeakView()
    private var morphs = 0
    /// Reduce Motion: a plain cross-fade instead of the box growing and shrinking. Tests set it.
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The box growing out of its card: the notch's spring without the bounce (Motion.move), a breath longer for the
    /// distance it covers.
    static var grow: Animation { .spring(duration: 0.34, bounce: 0).speed(Motion.rate) }
    /// Shrinking back: quicker than it came, never bouncing.
    static var shrink: Animation { .spring(duration: 0.26, bounce: 0).speed(Motion.rate) }
    /// Reduce Motion's cross-fade, both ways.
    static var fade: Animation { .easeOut(duration: 0.2).speed(Motion.rate) }
    /// The stand-in fading off the file's own view once that shows under it.
    static var handOver: Animation { .easeOut(duration: 0.16).speed(Motion.rate) }

    nonisolated init() {}

    /// Opens `url` here, growing out of `card` (the clicked card's view; nil grows it out of the box's middle); the
    /// same file again leaves it as it is.
    func show(_ url: URL, from card: NSView? = nil) {
        let url = url.standardizedFileURL
        guard content?.url != url else { return }
        content?.tearDown()
        let opened = FileViewerContent(url: url, quickLook: { [unowned self] in self.sharedQuickLook() })
        self.card = WeakView(card)
        if reduceMotion() {
            still { morph = nil }
            withAnimation(Self.fade) {
                content = opened
                revealed = true
            }
            return
        }
        let moving = next(opened, start: 0, target: 1, picture: nil)
        still {
            content = opened
            revealed = false
            morph = moving
        }
        settle(moving)
    }

    /// ×, Esc or a click beside the box. False when nothing was open (Esc goes on to what it did before).
    @discardableResult
    func close() -> Bool {
        guard let open = content else { return false }
        let picture = revealed ? open.snapshot() : nil
        open.tearDown()
        if reduceMotion() {
            still { morph = nil }
            withAnimation(Self.fade) {
                content = nil
                revealed = false
            }
            return true
        }
        var moving: FileViewerMorph
        if let growing = morph, growing.target == 1 {
            // still growing: it turns back into its card from wherever it is
            moving = growing
            moving.target = 0
        } else {
            moving = next(open, start: 1, target: 0, picture: picture)
        }
        still {
            content = nil
            revealed = false
            morph = moving
        }
        settle(moving)
        return true
    }

    /// The stand-in reached `target` (its animation ended): grown, the file's own view shows and the stand-in fades
    /// off it; shrunk back, it is gone.
    func landed(_ id: Int, at target: CGFloat) {
        guard let morph, morph.id == id, morph.target == target else { return }
        if target == 1 {
            revealed = true
            withAnimation(Self.handOver) { self.morph = nil }
        } else {
            still { self.morph = nil }
        }
    }

    /// The place folded away (the notch closed): what plays stops, and the file stays open for his return.
    func pause() { content?.pause() }

    private func next(_ content: FileViewerContent, start: CGFloat, target: CGFloat, picture: NSImage?) -> FileViewerMorph {
        morphs += 1
        return FileViewerMorph(id: morphs, content: content, card: card, start: start, target: target, picture: picture)
    }

    /// Where the end of an animation is never told (a window on no screen draws no frames), the box still ends where
    /// it was going, a moment after it would have.
    private func settle(_ moving: FileViewerMorph) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Motion.seconds(0.9)))
            guard let self, let now = self.morph, now.id == moving.id, now.target == moving.target else { return }
            if moving.target == 1 { self.revealed = true }
            self.still { self.morph = nil }
        }
    }

    private func still(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    private func sharedQuickLook() -> QLPreviewView? {
        if quickLook == nil {
            quickLook = QLPreviewView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), style: .normal)
            quickLook?.shouldCloseWithWindow = false
        }
        return quickLook
    }
}

/// A view held weakly (a card's, a place's), so a closed card or page is never kept for the box.
final class WeakView {
    weak var view: NSView?
    init(_ view: NSView? = nil) { self.view = view }
}

/// The stand-in between a card and its box: which file, which card, where it starts and where it is going (0 the card,
/// 1 the box), and what the box showed when it closed (drawn as it shrinks; nil, the file's own poster).
struct FileViewerMorph: Equatable {
    let id: Int
    let content: FileViewerContent
    let card: WeakView
    let start: CGFloat
    var target: CGFloat
    let picture: NSImage?

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.target == b.target }
}

private struct FileViewerSpotKey: EnvironmentKey { static let defaultValue: FileViewerSpot? = nil }
extension EnvironmentValues {
    /// Where a file clicked in this view opens: the FERB window's pages set theirs; nil is the chat's.
    var fileViewerSpot: FileViewerSpot? {
        get { self[FileViewerSpotKey.self] }
        set { self[FileViewerSpotKey.self] = newValue }
    }
}

extension View {
    /// The place's open file, drawn over this view's own frame (the chat's, a page's). `inset` keeps the box off the
    /// place's edges and `dim` darkens what shows around it (a page's words, which would otherwise read as part of the
    /// box); the room around the box closes it on a click.
    func fileViewer(_ spot: FileViewerSpot, inset: EdgeInsets = EdgeInsets(), dim: Double = 0) -> some View {
        overlay { FileViewerLayer(spot: spot, inset: inset, dim: dim) }
    }

    /// The card's own view, kept in `anchor`, for the box to grow out of and shrink back into (FileViewerSpot).
    func fileViewerAnchor(_ anchor: WeakView) -> some View {
        background(ViewProbe(held: anchor).allowsHitTesting(false))
    }
}

struct FileViewerLayer: View {
    @ObservedObject var spot: FileViewerSpot
    var inset = EdgeInsets()
    var dim: Double = 0
    /// This place's own view, to find the clicked card in.
    @State private var place = WeakView()

    var body: some View {
        GeometryReader { geo in
            let box = CGRect(x: inset.leading, y: inset.top,
                             width: max(0, geo.size.width - inset.leading - inset.trailing),
                             height: max(0, geo.size.height - inset.top - inset.bottom))
            let open = spot.content != nil
            ZStack(alignment: .topLeading) {
                ViewProbe(held: place, flipped: true).allowsHitTesting(false)
                // the place around the box: a click there closes it (the notch's margins beside the chat count); its
                // dimming comes and goes with the box
                Color.black.opacity(open ? dim : 0)
                    .contentShape(Rectangle())
                    .padding(dim > 0 ? 0 : -Space.xl)
                    .allowsHitTesting(open)
                    .onTapGesture { spot.close() }
                    .accessibilityHidden(true)
                    .transaction(value: open) {
                        $0.disablesAnimations = false
                        $0.animation = open ? FileViewerSpot.grow : FileViewerSpot.shrink
                    }
                if let content = spot.content {
                    FileViewerBox(content: content, shown: spot.revealed, close: { spot.close() })
                        .frame(width: box.width, height: box.height)
                        .opacity(spot.revealed ? 1 : 0)
                        .allowsHitTesting(spot.revealed)
                        .offset(x: box.minX, y: box.minY)
                        .id(content.url)
                        .transition(.opacity)
                }
                if let morph = spot.morph {
                    FileViewerMorphView(morph: morph, from: cardRect(morph), to: box, spot: spot)
                        .id(morph.id)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    /// The clicked card's frame in this place, while it is in this place's window and in sight.
    private func cardRect(_ morph: FileViewerMorph) -> CGRect? {
        guard let card = morph.card.view, let place = place.view, let window = place.window, card.window === window,
              !card.visibleRect.isEmpty else { return nil }
        let rect = place.convert(card.convert(card.bounds, to: nil), from: nil)
        return rect.intersects(place.bounds) ? rect : nil
    }
}

/// Moves the stand-in to where its morph is going and tells the spot when it got there. Turned around while moving, it
/// goes back from where it is, keeping its speed.
private struct FileViewerMorphView: View {
    let morph: FileViewerMorph
    let from: CGRect?
    let to: CGRect
    let spot: FileViewerSpot
    @State private var progress: CGFloat

    init(morph: FileViewerMorph, from: CGRect?, to: CGRect, spot: FileViewerSpot) {
        self.morph = morph
        self.from = from
        self.to = to
        self.spot = spot
        _progress = State(initialValue: morph.start)
    }

    var body: some View {
        // with no card in sight it grows from, or shrinks into, the box a little smaller
        FileViewerGhost(progress: progress, from: from ?? FileViewerGhost.noCard(to), to: to,
                        content: morph.content, picture: morph.picture)
            .onAppear { move(to: morph.target) }
            .onChange(of: morph.target) { _, target in move(to: target) }
    }

    private func move(to target: CGFloat) {
        let id = morph.id
        guard progress != target else { return spot.landed(id, at: target) }
        withAnimation(target == 1 ? FileViewerSpot.grow : FileViewerSpot.shrink, completionCriteria: .logicallyComplete) {
            progress = target
        } completion: {
            spot.landed(id, at: target)
        }
    }
}

/// The box as it grows out of a card (`progress` 0) to its place (1): its frame and corners between the two, its black
/// glass, its head fading in, and a picture of the file (the picture itself, a document's first page, a video's first
/// frame, Quick Look's thumbnail, else the file's icon). Shrinking, it shows what the box showed.
struct FileViewerGhost: View, Animatable {
    var progress: CGFloat
    let from: CGRect
    let to: CGRect
    @ObservedObject var content: FileViewerContent
    var picture: NSImage? = nil

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// Where it starts with no card to grow out of: the box, a little smaller.
    static func noCard(_ box: CGRect) -> CGRect { box.insetBy(dx: box.width * 0.04, dy: box.height * 0.04) }

    private static func clamp(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }

    private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }

    var body: some View {
        let t = progress
        let width = max(1, mix(from.width, to.width)), height = max(1, mix(from.height, to.height))
        let radius = mix(Radius.inner, FileViewerBox.radius)
        let head = FileViewerBox.headerHeight * t
        // a player's bar grows in under the picture as the head does above it, so the picture lands where it shows
        let bar = content.playback == nil ? 0 : FileViewerBox.barHeight * t
        let inside = Self.clamp((t - 0.45) / 0.55)
        VStack(spacing: 0) {
            FileViewerHead(content: content)
                .frame(width: width, height: FileViewerBox.headerHeight)
                .frame(width: width, height: head, alignment: .top)
                .clipped()
                .opacity(inside)
            Hairline().opacity(inside)
            ZStack {
                content.bodyColor
                look(CGSize(width: width, height: max(1, height - head - bar)))
            }
            .frame(width: width, height: max(1, height - head - bar))
            .clipped()
            if let playback = content.playback {
                FileViewerPlayerBar(playback: playback)
                    .frame(width: width, height: FileViewerBox.barHeight)
                    .frame(width: width, height: bar, alignment: .top)
                    .clipped()
                    .opacity(inside)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .background {
            Radius.shape(radius).fill(LinearGradient(colors: [.black, Tone.ink0], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(Radius.shape(radius))
        // it leaves the card faint and is whole by a quarter of the way
        .opacity(Self.clamp(t / 0.25))
        .offset(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func look(_ room: CGSize) -> some View {
        if let picture {
            // what the box showed as it closed, at the box's size: it shrinks with it
            Image(nsImage: picture).resizable().scaledToFill().frame(width: room.width, height: room.height).clipped()
        } else if let poster = content.poster {
            switch content.posterPlace {
            case .fitsOwnSize:
                // as the picture opens: whole, never above its own size
                Image(nsImage: poster).resizable().scaledToFit()
                    .frame(maxWidth: min(room.width, poster.size.width), maxHeight: min(room.height, poster.size.height))
            case .fits:
                Image(nsImage: poster).resizable().scaledToFit().frame(maxWidth: room.width, maxHeight: room.height)
            case .page:
                // a document's first page as its view opens it: the page's width, from the top
                Image(nsImage: poster).resizable().aspectRatio(contentMode: .fit).frame(width: room.width)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: room.width, height: room.height, alignment: .top)
            }
        } else if content.showsIconUntilPoster {
            Image(nsImage: NSWorkspace.shared.icon(forFile: content.url.path)).resizable().scaledToFit()
                .frame(width: min(64, room.width * 0.6), height: min(64, room.height * 0.6))
        }
    }
}

/// A view that keeps itself in `held`, for the box to measure cards and places by; it draws nothing and takes no
/// click.
private struct ViewProbe: NSViewRepresentable {
    let held: WeakView
    var flipped = false

    func makeNSView(context: Context) -> FileViewerProbe {
        let view = FileViewerProbe()
        view.place = flipped
        held.view = view
        return view
    }

    func updateNSView(_ view: FileViewerProbe, context: Context) { held.view = view }
}

/// A card's or a place's probe (ViewProbe): a place's counts from its top left, as SwiftUI does.
final class FileViewerProbe: NSView {
    var place = false
    override var isFlipped: Bool { place }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The box: the lab's look head (re.given.open, `LookHead`: the name, what it is, the way back) over the file's own
/// view, on the notch's black glass, its corners the chat cards' scaled up to the box's size.
struct FileViewerBox: View {
    @ObservedObject var content: FileViewerContent
    /// The file's own view shows (FileViewerSpot.revealed): false while the box grows out of its card.
    var shown = true
    let close: () -> Void

    /// The chat's card corner (Radius.surface, 14) scaled up for a box the chat's whole size.
    static let radius: CGFloat = 20
    static let headerHeight: CGFloat = 44
    /// A video's or a sound's bar (FileViewerPlayerBar), under its picture.
    static let barHeight: CGFloat = 48

    var body: some View {
        VStack(spacing: 0) {
            FileViewerHead(content: content, close: close)
            Hairline()
            ZStack {
                // under a player's bar the file's view has square lower corners: the bar's are the box's
                FileViewerBody(view: content.view, radius: content.playback == nil ? Self.radius : 0, shown: shown)
                if content.kind == .audio {
                    // a sound has no picture: its file's icon
                    Image(nsImage: NSWorkspace.shared.icon(forFile: content.url.path)).resizable().scaledToFit()
                        .frame(width: 96, height: 96).allowsHitTesting(false)
                }
            }
            if let playback = content.playback {
                FileViewerPlayerBar(playback: playback)
                    .frame(height: Self.barHeight)
                    .allowsHitTesting(shown)
            }
        }
        .background {
            // the notch's black glass: black at the top, FERB's ink a breath lighter below
            Radius.shape(Self.radius)
                .fill(LinearGradient(colors: [.black, Tone.ink0], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(Radius.shape(Self.radius))
        .contentShape(Radius.shape(Self.radius))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(content.name)
    }
}

/// The box's head: the lab's look head (the name, what it is), the zoom, the ways on and ×. The growing stand-in draws
/// the same head with no `close`: only its look, with no buttons that answer or keys that act.
struct FileViewerHead: View {
    @ObservedObject var content: FileViewerContent
    var close: (() -> Void)? = nil

    private var live: Bool { close != nil }

    var body: some View {
        HStack(spacing: Space.s) {
            // the lab's look head: the name, then what it is, on one line; the name gives way first, the controls
            // always show whole
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(content.name).ink(.strong).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                if !content.detail.isEmpty {
                    // what it is gives way before its name does, whole or not at all
                    ViewThatFits(in: .horizontal) {
                        Text(content.detail).ink(.caption, .faint).lineLimit(1).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .layoutPriority(-1)
                }
            }
            .layoutPriority(-1)
            Spacer(minLength: Space.xs)
            if let percent = content.zoomPercent {
                HStack(spacing: 0) {
                    IconButton("minus", label: "Zoom out · ⌘−", size: 24) { content.zoom(in: false) }
                        .keyboardShortcut(live ? KeyboardShortcut("-", modifiers: .command) : nil)
                    Button { content.zoomReset() } label: {
                        Text("\(percent)%").ink(.caption, .dim).monospacedDigit().frame(minWidth: 38)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(live ? KeyboardShortcut("0", modifiers: .command) : nil)
                    .help("Back to the start · ⌘0")
                    .accessibilityLabel("Zoom \(percent) percent. Back to the start")
                    IconButton("plus", label: "Zoom in · ⌘+", size: 24) { content.zoom(in: true) }
                        .keyboardShortcut(live ? KeyboardShortcut("=", modifiers: .command) : nil)
                }
                .fixedSize()
            }
            // APP-1222's ways on, as quiet round buttons: its app, Finder, Share; then the way back
            HStack(spacing: 2) {
                if let app = content.appName {
                    IconButton("arrow.up.forward.app", label: "Open in \(app)", size: 26) { HandOff.open(content.url) }
                }
                IconButton("folder", label: "Show in Finder", size: 26) { HandOff.reveal([content.url]) }
                IconButton("square.and.arrow.up", label: "Share", size: 26) { share() }
                    .background { if live { ShareAnchor(content: content) } }
                IconButton("xmark", label: "Close · Esc", size: 26) { close?() }
                    .keyboardShortcut(live ? KeyboardShortcut.cancelAction : nil)
                    .accessibilityLabel("Close \(content.name)")
            }
            .fixedSize()
        }
        .padding(.leading, Space.l)
        .padding(.trailing, Space.s)
        .frame(height: FileViewerBox.headerHeight)
        .allowsHitTesting(live)
    }

    private func share() {
        guard let anchor = content.shareAnchor else { return }
        AppWindowPresentation.pressed()
        NSSharingServicePicker(items: [content.url]).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
}

/// The view the Share menu opens from.
private struct ShareAnchor: NSViewRepresentable {
    let content: FileViewerContent
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        content.shareAnchor = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { content.shareAnchor = view }
}

/// The file's own view, made once by its content, in a carrier whose layer rounds the box's lower corners: SwiftUI's
/// clip doesn't reach into AppKit's own drawing (a PDF's pages, a video, Quick Look).
/// Until `shown` the carrier draws nothing, set on its own layer (the file keeps laying out under it): SwiftUI's
/// opacity isn't promised to reach what AppKit or the window server draws, and the file's view must never show at the
/// box's size while the box is still growing.
private struct FileViewerBody: NSViewRepresentable {
    let view: NSView
    let radius: CGFloat
    var shown = true

    func makeNSView(context: Context) -> NSView {
        let carrier = NSView()
        carrier.wantsLayer = true
        carrier.layer?.cornerRadius = radius
        carrier.layer?.cornerCurve = .continuous
        carrier.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]   // the lower two
        carrier.layer?.masksToBounds = true
        carrier.alphaValue = shown ? 1 : 0
        view.frame = carrier.bounds
        view.autoresizingMask = [.width, .height]
        carrier.addSubview(view)
        return carrier
    }

    func updateNSView(_ carrier: NSView, context: Context) {
        if view.superview !== carrier {
            view.frame = carrier.bounds
            carrier.addSubview(view)
        }
        carrier.alphaValue = shown ? 1 : 0
    }
}

// MARK: - A video or a sound: FERB's bar

/// A video's or a sound's player, as FERB's bar shows and drives it: playing or not, where it is, how long it is,
/// whether its sound is off.
@MainActor
final class FilePlayback: ObservableObject {
    let player: AVPlayer
    /// Playing, or waiting to (a play he asked for counts at once).
    @Published private(set) var playing = false
    /// Where it is, in seconds.
    @Published private(set) var time: Double = 0
    /// How long it is, in seconds (0 until it is known).
    @Published private(set) var duration: Double = 0
    @Published private(set) var muted = false
    /// While he drags the bar's place the player's own clock doesn't move it.
    private var scrubbing = false
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?

    init(player: AVPlayer) {
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) {
            [weak self] now in
            MainActor.assumeIsolated {
                guard let self, !self.scrubbing, now.seconds.isFinite else { return }
                self.time = now.seconds
            }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let paused = player.timeControlStatus == .paused
            Task { @MainActor in self?.playing = !paused }
        }
        if let asset = player.currentItem?.asset {
            Task { [weak self] in
                guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite else { return }
                self?.duration = seconds
            }
        }
    }

    /// Plays, or pauses; at the end it plays again from the start.
    func toggle() {
        if playing {
            pause()
            return
        }
        if duration > 0, time >= duration - 0.05 {
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            time = 0
        }
        playing = true
        player.play()
    }

    func pause() {
        playing = false
        player.pause()
    }

    func toggleMute() {
        muted.toggle()
        player.isMuted = muted
    }

    /// Moves to `fraction` of the way through; while `dragging` the move is quick and loose, and on the drag's end
    /// exact.
    func seek(to fraction: Double, dragging: Bool = false) {
        guard duration > 0 else { return }
        scrubbing = dragging
        time = min(max(fraction, 0), 1) * duration
        let target = CMTime(seconds: time, preferredTimescale: 600)
        let tolerance = dragging ? CMTime(seconds: 0.25, preferredTimescale: 600) : .zero
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    /// Five seconds on or back (the bar's place for VoiceOver).
    func step(_ seconds: Double) {
        guard duration > 0 else { return }
        seek(to: (time + seconds) / duration)
    }

    /// The box closed: it stops and lets the file go.
    func stop() {
        player.pause()
        playing = false
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
    }
}

/// FERB's bar under a video or a sound (owner, 2026-12-05: "please fix the in app video player. its sooo hard to play
/// it, as soon as i take cursor to play the bottom media bar vanishes"): play or pause, how far it is, its place to drag
/// or click, how long it is, and its sound on or off. It sits under the picture, not over it, and shows the whole time
/// the box is open: nothing about the pointer hides it.
struct FileViewerPlayerBar: View {
    @ObservedObject var playback: FilePlayback

    var body: some View {
        HStack(spacing: Space.s) {
            IconButton(playback.playing ? "pause.fill" : "play.fill", label: playback.playing ? "Pause" : "Play",
                       size: 32, filled: true) { playback.toggle() }
            Text(FileViewerContent.length(playback.time)).ink(.caption, .dim).monospacedDigit().lineLimit(1).fixedSize()
            FileViewerScrubber(playback: playback)
            Text(FileViewerContent.length(playback.duration)).ink(.caption, .dim).monospacedDigit().lineLimit(1).fixedSize()
            IconButton(playback.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                       label: playback.muted ? "Unmute" : "Mute", size: 28) { playback.toggleMute() }
        }
        .padding(.horizontal, Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The bar's place: the part played filled in, a knob where it is; a click moves there and a drag moves with it.
private struct FileViewerScrubber: View {
    @ObservedObject var playback: FilePlayback
    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let played = playback.duration > 0 ? min(1, max(0, playback.time / playback.duration)) : 0
            let knob: CGFloat = hovered || dragging ? 12 : 8
            ZStack(alignment: .leading) {
                Capsule().fill(Tone.fill3).frame(height: 4)
                Capsule().fill(Tone.text).frame(width: width * played, height: 4)
                Circle().fill(Tone.text).frame(width: knob, height: knob)
                    .offset(x: min(max(0, width * played - knob / 2), width - knob))
            }
            .frame(width: width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    dragging = true
                    playback.seek(to: drag.location.x / width, dragging: true)
                }
                .onEnded { drag in
                    dragging = false
                    playback.seek(to: drag.location.x / width)
                })
        }
        .frame(height: 24)
        .onHover { hovered = $0 }
        .animation(Motion.hover, value: hovered || dragging)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(FileViewerContent.length(playback.time)) of \(FileViewerContent.length(playback.duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: playback.step(5)
            case .decrement: playback.step(-5)
            @unknown default: break
            }
        }
    }
}

// MARK: - A picture: fits, zooms and pans

/// Keeps the picture in the middle while it is smaller than the box.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView else { return rect }
        if rect.width > document.frame.width { rect.origin.x = (document.frame.width - rect.width) / 2 }
        if rect.height > document.frame.height { rect.origin.y = (document.frame.height - rect.height) / 2 }
        return rect
    }
}

/// The picture at its own size inside a scroll view that magnifies: a pinch or Command +/− zooms, a double-click
/// zooms in where he clicked (or back to fit), a drag or a scroll pans. It opens fitted to the box and keeps
/// fitting as the box resizes until he zooms.
final class PictureScrollView: NSScrollView, FileZooming {
    let image: NSImage
    private let picture: PictureView
    private(set) var fitting = true
    var onZoomChange: (() -> Void)?

    init(image: NSImage) {
        self.image = image
        picture = PictureView(frame: CGRect(origin: .zero, size: image.size))
        super.init(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        contentView = CenteringClipView()
        picture.image = image
        picture.imageScaling = .scaleAxesIndependently
        picture.animates = true
        documentView = picture
        drawsBackground = true
        backgroundColor = .black
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        allowsMagnification = true
        maxMagnification = 16
        minMagnification = 0.02
        picture.onDoubleClick = { [weak self] point in self?.doubleClicked(at: point) }
        NotificationCenter.default.addObserver(self, selector: #selector(liveMagnifyEnded),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: self)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The magnification that shows the whole picture; never above its own size.
    var fitMagnification: CGFloat {
        let room = contentView.bounds.size.applying(CGAffineTransform(scaleX: magnification, y: magnification))
        guard image.size.width > 0, image.size.height > 0, room.width > 0, room.height > 0 else { return 1 }
        return min(1, room.width / image.size.width, room.height / image.size.height)
    }

    var zoomPercent: Int { Int((magnification * 100).rounded()) }

    override func layout() {
        super.layout()
        if fitting { fit() }
    }

    func fit() {
        let target = fitMagnification
        if abs(magnification - target) > 0.0001 { magnification = target }
        onZoomChange?()
    }

    func zoom(in bigger: Bool) {
        fitting = false
        let target = min(maxMagnification, max(minMagnification, magnification * (bigger ? 1.25 : 0.8)))
        setMagnification(target, centeredAt: CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY))
        onZoomChange?()
    }

    func zoomReset() {
        fitting = true
        fit()
    }

    private func doubleClicked(at point: CGPoint) {
        if fitting {
            fitting = false
            setMagnification(max(1, fitMagnification * 2.5), centeredAt: point)
            onZoomChange?()
        } else {
            zoomReset()
        }
    }

    @objc private func liveMagnifyEnded() {
        fitting = false
        onZoomChange?()
    }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        fitting = false
        onZoomChange?()
    }
}

/// The picture itself: a drag pans it, a double-click zooms.
final class PictureView: NSImageView {
    var onDoubleClick: ((CGPoint) -> Void)?
    private var dragStart: (pointer: CGPoint, origin: CGPoint)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?(convert(event.locationInWindow, from: nil))
            return
        }
        guard let clip = superview as? NSClipView else { return }
        dragStart = (event.locationInWindow, clip.bounds.origin)
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, let clip = superview as? NSClipView, let scroll = clip.enclosingScrollView else { return }
        let scale = scroll.magnification
        let moved = CGPoint(x: (event.locationInWindow.x - dragStart.pointer.x) / scale,
                            y: (event.locationInWindow.y - dragStart.pointer.y) / scale)
        let origin = CGPoint(x: dragStart.origin.x - moved.x, y: dragStart.origin.y - moved.y)
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: origin, size: clip.bounds.size)).origin)
        scroll.reflectScrolledClipView(clip)
    }

    override func mouseUp(with event: NSEvent) {
        if dragStart != nil { NSCursor.pop() }
        dragStart = nil
    }
}

// MARK: - A PDF

/// PDFKit's view: it scrolls, a pinch zooms, its text selects and copies.
final class ZoomingPDFView: PDFView, FileZooming {
    var onZoomChange: (() -> Void)?
    private var observer: NSObjectProtocol?

    var zoomPercent: Int { Int((scaleFactor * 100).rounded()) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        observer = NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: self, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.onZoomChange?() }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func zoom(in bigger: Bool) {
        if bigger { zoomIn(nil) } else { zoomOut(nil) }
        onZoomChange?()
    }

    func zoomReset() {
        autoScales = true
        onZoomChange?()
    }
}

// MARK: - Text and code

/// Text that selects, copies and scrolls; code in a monospaced face and not wrapped, RTF on a white page in its own
/// fonts. Command +/− make it larger or smaller.
final class TextScrollView: NSScrollView, FileZooming {
    private let textView: NSTextView
    private let base: CGFloat
    private let code: Bool
    private let rich: NSAttributedString?
    private var size: CGFloat
    var onZoomChange: (() -> Void)?

    convenience init(text: String, code: Bool) {
        self.init(string: text, rich: nil, code: code)
    }

    convenience init(rich: NSAttributedString) {
        self.init(string: nil, rich: rich, code: false)
    }

    private init(string: String?, rich: NSAttributedString?, code: Bool) {
        self.code = code
        self.rich = rich
        base = code ? 12 : 14
        size = base
        let scroll = NSTextView.scrollableTextView()
        textView = scroll.documentView as! NSTextView
        super.init(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        let view = textView
        scroll.documentView = nil
        documentView = view
        hasVerticalScroller = true
        hasHorizontalScroller = code
        autohidesScrollers = true
        scrollerStyle = .overlay
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = rich != nil
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.textContainerInset = CGSize(width: 20, height: 16)
        view.layoutManager?.allowsNonContiguousLayout = true
        if rich != nil {
            view.drawsBackground = true
            view.backgroundColor = .white
            backgroundColor = .white
        } else {
            view.drawsBackground = true
            view.backgroundColor = NSColor(white: 0.04, alpha: 1)
            backgroundColor = NSColor(white: 0.04, alpha: 1)
        }
        if code {
            // long lines run on and scroll sideways, as an editor shows code
            view.isHorizontallyResizable = true
            view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            view.textContainer?.widthTracksTextView = false
            view.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                       height: CGFloat.greatestFiniteMagnitude)
        }
        if let rich { view.textStorage?.setAttributedString(rich) } else { view.string = string ?? "" }
        restyle()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var zoomPercent: Int { Int((size / base * 100).rounded()) }

    private func restyle() {
        if let rich {
            // RTF keeps its own fonts: each run scales with the zoom
            let scaled = NSMutableAttributedString(attributedString: rich)
            let factor = size / base
            scaled.enumerateAttribute(.font, in: NSRange(location: 0, length: scaled.length)) { value, range, _ in
                let font = (value as? NSFont) ?? .systemFont(ofSize: 12)
                scaled.addAttribute(.font, value: NSFont(descriptor: font.fontDescriptor, size: font.pointSize * factor) ?? font,
                                    range: range)
            }
            textView.textStorage?.setAttributedString(scaled)
            return
        }
        textView.font = code ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
        textView.textColor = NSColor(white: 0.93, alpha: 1)
    }

    func zoom(in bigger: Bool) {
        size = min(64, max(8, (size * (bigger ? 1.15 : 1 / 1.15)).rounded()))
        restyle()
        onZoomChange?()
    }

    func zoomReset() {
        size = base
        restyle()
        onZoomChange?()
    }

    var text: String { textView.string }
    var isRich: Bool { rich != nil }
}

// MARK: - Anything else

/// Quick Look's own preview of the file, in the box. The preview is the place's one (FileViewerSpot), lent to this file
/// while it is open and never closed by FERB (APP-715's crash: a Quick Look closed before it activated).
final class QuickLookView: NSView {
    let url: URL
    private(set) var preview: QLPreviewView?

    init(url: URL, preview: QLPreviewView?) {
        self.url = url
        super.init(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        if let preview {
            preview.removeFromSuperview()
            preview.frame = bounds
            preview.autoresizingMask = [.width, .height]
            preview.previewItem = url as NSURL
            addSubview(preview)
            self.preview = preview
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The box closed: the preview lets the file go, while no other file has borrowed it since.
    func release() {
        guard let preview, preview.superview === self else { return }
        preview.previewItem = nil
    }
}
