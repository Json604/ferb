import AppKit
import AVFoundation
import AVKit
import FerbKit
import NotchCore
import PDFKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

// FERB's own file viewer (owner, 2026-12-05: "i want an in app asset opening, zoom interact etcet eveyrhgin from video,
// image, text and to doc"; he agreed it replaces APP-1222's "a click shows it in Finder" everywhere in FERB.app, Show
// in Finder staying in the right-click menu). A click on any file in FERB.app opens it here, and since his next word
// ("i dont like the preview that opens of ferb's own asset viewer. its like a separte window. i want a smooth curved box
// on teh chat view only, whatever size the chat is - inside it") in no window: a rounded box over the chat (or the FERB
// window's page) it was clicked in, at that place's size (FileViewerSpot). A picture fits and zooms (pinch,
// double-click, Command +/−/0) and pans; a video or a sound plays with AVKit's controls; a PDF scrolls, zooms and its
// text selects and copies; text and code select and scroll, code in a monospaced face; anything else is Quick Look's
// own preview. Every box has the file's name, Open in <its app>, Show in Finder, Share and × (Esc, or a click beside
// it). It opens only on his click and takes no focus (rule 10). Its head is the redesign lab's look at a thing before
// sending (re.given.open, `LookHead`: the name, what it is, the way back), which the lab also draws in place.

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
    private var player: AVPlayer?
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
    func pause() { player?.pause() }

    /// The box closed: a playing video stops and lets its file go.
    func tearDown() {
        player?.pause()
        (view as? AVPlayerView)?.player = nil
        player = nil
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
            let player = AVPlayer(url: url)
            self.player = player
            let view = AVPlayerView()
            view.player = player
            view.controlsStyle = .inline
            view.showsFullScreenToggleButton = kind == .video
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
@MainActor
final class FileViewerSpot: ObservableObject {
    @Published private(set) var content: FileViewerContent?
    /// Quick Look's one preview in this place, made when a file first needs it and lent to every other file it shows.
    /// FERB never closes it: closing a Quick Look before it had activated aborted the app (APP-715's crash).
    private var quickLook: QLPreviewView?

    nonisolated init() {}

    /// Opens `url` here; the same file again leaves it as it is.
    func show(_ url: URL) {
        let url = url.standardizedFileURL
        guard content?.url != url else { return }
        content?.tearDown()
        let opened = FileViewerContent(url: url, quickLook: { [unowned self] in self.sharedQuickLook() })
        withAnimation(Motion.panel) { content = opened }
    }

    /// ×, Esc or a click beside the box. False when nothing was open (Esc goes on to what it did before).
    @discardableResult
    func close() -> Bool {
        guard let open = content else { return false }
        open.tearDown()
        withAnimation(Motion.exit) { content = nil }
        return true
    }

    /// The place folded away (the notch closed): what plays stops, and the file stays open for his return.
    func pause() { content?.pause() }

    private func sharedQuickLook() -> QLPreviewView? {
        if quickLook == nil {
            quickLook = QLPreviewView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), style: .normal)
            quickLook?.shouldCloseWithWindow = false
        }
        return quickLook
    }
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
}

struct FileViewerLayer: View {
    @ObservedObject var spot: FileViewerSpot
    var inset = EdgeInsets()
    var dim: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let content = spot.content {
                // the place around the box: a click there closes it (the notch's margins beside the chat count)
                Color.black.opacity(dim).contentShape(Rectangle())
                    .padding(dim > 0 ? 0 : -Space.xl)
                    .onTapGesture { spot.close() }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                FileViewerBox(content: content, close: { spot.close() })
                    .padding(inset)
                    .id(content.url)
                    // it grows out of the chat where it stands with the panel's spring and leaves faster than it came
                    // (FileViewerSpot); with Reduce Motion it only fades
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .scale(scale: 0.96).combined(with: .opacity),
                        removal: .scale(scale: 0.98).combined(with: .opacity)))
            }
        }
    }
}

/// The box: the lab's look head (re.given.open, `LookHead`: the name, what it is, the way back) over the file's own
/// view, on the notch's black glass, its corners the chat cards' scaled up to the box's size.
struct FileViewerBox: View {
    @ObservedObject var content: FileViewerContent
    let close: () -> Void

    /// The chat's card corner (Radius.surface, 14) scaled up for a box the chat's whole size.
    static let radius: CGFloat = 20
    static let headerHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            ZStack {
                FileViewerBody(view: content.view, radius: Self.radius)
                if content.kind == .audio {
                    // a sound has no picture: its file's icon above the player's controls
                    Image(nsImage: NSWorkspace.shared.icon(forFile: content.url.path)).resizable().scaledToFit()
                        .frame(width: 96, height: 96).padding(.bottom, 60).allowsHitTesting(false)
                }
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

    private var header: some View {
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
                        .keyboardShortcut("-", modifiers: .command)
                    Button { content.zoomReset() } label: {
                        Text("\(percent)%").ink(.caption, .dim).monospacedDigit().frame(minWidth: 38)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("0", modifiers: .command)
                    .help("Back to the start · ⌘0")
                    .accessibilityLabel("Zoom \(percent) percent. Back to the start")
                    IconButton("plus", label: "Zoom in · ⌘+", size: 24) { content.zoom(in: true) }
                        .keyboardShortcut("=", modifiers: .command)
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
                    .background(ShareAnchor(content: content))
                IconButton("xmark", label: "Close · Esc", size: 26, action: close)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close \(content.name)")
            }
            .fixedSize()
        }
        .padding(.leading, Space.l)
        .padding(.trailing, Space.s)
        .frame(height: Self.headerHeight)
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
private struct FileViewerBody: NSViewRepresentable {
    let view: NSView
    let radius: CGFloat

    func makeNSView(context: Context) -> NSView {
        let carrier = NSView()
        carrier.wantsLayer = true
        carrier.layer?.cornerRadius = radius
        carrier.layer?.cornerCurve = .continuous
        carrier.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]   // the lower two
        carrier.layer?.masksToBounds = true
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
