import AVFoundation
import FerbAppModel
import FerbDesign
import FerbMobile
import ImageIO
import PDFKit
import QuickLook
import SwiftUI
import UIKit

// The chat's viewer (the owner, 2026-12-05: "i want a smooth curved box on teh chat view only, whatever size the chat
// is - inside it ... the smae viewer in phone apps too ... i wanna see evey sent/attached all"; Android's ui/Viewer.kt,
// one look on both phones). A tap on a thing in the chat opens it in a rounded black box over the chat's own place,
// between the top bar and the composer: never a new screen, a full-screen sheet or another app. Pictures zoom, videos
// play, PDFs page, text reads; the documents QuickLook draws are drawn inside the box; anything else is its name, its
// size and Open with. The ×, a swipe down or a tap beside it closes it.

/// What the box shows, worked out from the model: its two header lines and its body.
struct ViewerShown {
    enum Body {
        case picture(UIImage)
        case video(URL)
        case pdf(PDFDocument)
        /// `cut`: only its start was read (the most the viewer reads).
        case text(String, mono: Bool, cut: Bool = false)
        /// QuickLook, inside the box.
        case document(URL)
        /// What the phone can't draw: its name and size, Open with (`canOpen` false: no bytes can come, a gone file).
        case other(name: String, size: String, canOpen: Bool, phase: ActionPhase)
        case fetching(name: String, fraction: Double, words: String, thumbnail: UIImage?)
        case failed(name: String, words: String)
        case link(title: String, summary: String?, site: String, picture: UIImage?, url: URL?)
    }

    var name: String
    var detail: String
    var body: Body
    /// A window of the Mac: kept out of screenshots as in the chat.
    var shielded = false
}

/// The viewer over the chat's place: the dimmed chat behind (a tap closes), the box inset 8 on every side. It grows out
/// of what he tapped into the box (the sheet's spring, about 0.3 s; the owner, 2026-12-05: "it shoudl be smooth
/// expanded transition with curved borders"), its corners going from the tile's to the box's and what it shows fading in
/// as it grows; it shrinks back into the tile when it closes. A swipe down carries it with the finger, smaller and
/// rounder as it goes, and it springs back or closes. One whose tile went (scrolled away) gets a short scale and fade;
/// under Reduce Motion it fades. Android: ui/Viewer.kt `ChatViewer`.
struct ChatViewerHost: View {
    @Bindable var model: AppModel
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.viewerOrigins) private var origins
    @State private var share: ShareItem?
    /// How far the box has grown out of what he tapped: 0 the tile (or nothing), 1 the whole box (at rest).
    @State private var grow: CGFloat = 1
    /// What goes back into its tile while the box closes.
    @State private var closing: ViewerState?
    /// What it opened from, and where that is (global points) with its corners; none: a scale and a fade.
    @State private var fromKey: String?
    @State private var from: CGRect?
    @State private var fromRadius: CGFloat = 0
    /// His swipe down, in points.
    @State private var drag: CGFloat = 0
    /// This view's place on the screen, for the tile's place in it.
    @State private var area: CGRect = .zero

    var body: some View {
        GeometryReader { geo in
            let open = model.viewer != nil
            let pull = min(max(drag / max(geo.size.height - 16, 1), 0), 1)
            ZStack {
                if let v = model.viewer ?? closing {
                    Color.black.opacity(Self.scrim * Double(min(max(grow, 0), 1)) * (1 - 0.5 * pull))
                        .contentShape(Rectangle())
                        .onTapGesture { model.closeViewer() }
                        .allowsHitTesting(open)
                        .accessibilityHidden(true)
                    ViewerBox(shown: ViewerShown.of(v, model: model), drag: $drag, onClose: { model.closeViewer() },
                              onOpenWith: { model.viewerOpenWith() }, onRetry: { model.viewerRetry() },
                              onOpenPage: { openURL($0) })
                        .modifier(Growing(p: grow, from: tile(in: geo.size), fromRadius: fromRadius, drag: drag, size: geo.size, reduce: reduce))
                        .allowsHitTesting(open)
                        .id(v.what)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area = $0 }
        .onChange(of: model.viewer) { old, new in moved(from: old, to: new) }
        // Open with: the share sheet once the bytes are here (PHN-517: only on his tap)
        .onChange(of: model.viewer?.sharing == true && model.viewerFile?.phase == .done, initial: true) { _, ready in
            guard ready, let t = model.viewerFile else { return }
            share = ShareItem(urls: [URL(fileURLWithPath: t.local)])
            model.viewerShared()
        }
        .ferbSheet(item: $share) { s in ShareSheet(urls: s.urls) { share = nil } }
    }

    /// The scrim over the chat behind the box (Motion's SCRIM_ALPHA on Android).
    static let scrim = 0.5
    /// Growing and shrinking: the sheet's spring (0.30 s, bounce 0.08), as on Android.
    static let growing = FerbMotion.sheet.animation
    /// A box whose tile went closes with a short scale and fade, easing out; under Reduce Motion it only fades.
    static let fading = Animation.easeOut(duration: 0.25)
    static let reduced = Animation.linear(duration: 0.12)

    /// The tile's place in this view (a tile under its edge, the composer's, opens from that edge).
    private func tile(in size: CGSize) -> CGRect? {
        guard let f = from else { return nil }
        let t = f.offsetBy(dx: -area.minX, dy: -area.minY)
        let top = min(max(t.minY, 0), size.height)
        return CGRect(x: t.minX, y: top, width: t.width, height: min(max(t.maxY, top), size.height) - top)
    }

    private func moved(from old: ViewerState?, to new: ViewerState?) {
        guard old?.what != new?.what else { return }
        if new != nil {
            if closing != nil {
                // opened again while it went back: on from where it is
                closing = nil
                withAnimation(reduce ? Self.reduced : Self.growing) { grow = 1 }
            } else if old == nil {
                drag = 0
                fromKey = origins?.take()
                let o = reduce ? nil : origins?.frame(fromKey)
                from = o?.rect
                fromRadius = o?.radius ?? 0
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { grow = 0 }
                DispatchQueue.main.async { withAnimation(reduce ? Self.reduced : Self.growing) { grow = 1 } }
            }
        } else if let old {
            // back into the tile where it is now; one that went: a short scale and fade
            closing = old
            let o = reduce ? nil : origins?.frame(fromKey)
            from = o?.rect
            fromRadius = o?.radius ?? 0
            withAnimation(reduce ? Self.reduced : o != nil ? Self.growing : Self.fading, completionCriteria: .logicallyComplete) {
                grow = 0
            } completion: {
                guard model.viewer == nil else { return }
                closing = nil
                grow = 1
                drag = 0
            }
        }
    }
}

/// The box at one moment of its growing (`p`, 0 the tile, 1 the whole box): where it is, its corners, its surface and
/// what it shows. What it shows is laid out once at the whole box's size and scaled to the box's width, so nothing in it
/// is laid out again as it grows. FERB's black, the corners and the panel's shadow are drawn here.
struct Growing: ViewModifier, Animatable {
    var p: CGFloat
    let from: CGRect?
    let fromRadius: CGFloat
    let drag: CGFloat
    let size: CGSize
    let reduce: Bool

    var animatableData: CGFloat {
        get { p }
        set { p = newValue }
    }

    func body(content: Content) -> some View {
        let pad: CGFloat = 8
        let w = max(size.width - 2 * pad, 1), h = max(size.height - 2 * pad, 1)
        // his swipe carries it down with the finger, up to a fifth smaller and rounder
        let pull = min(max(drag / h, 0), 1)
        let k = 1 - 0.2 * pull
        let whole = CGRect(x: pad + w * (1 - k) / 2, y: pad + drag, width: w * k, height: h * k)
        let round = PhoneRadius.card * (1 + 0.6 * min(pull * 4, 1))
        let q = min(max(p, 0), 1)
        let rect: CGRect
        let radius: CGFloat
        let surface: Double
        let inner: Double
        if let from {
            rect = CGRect(x: from.minX + (whole.minX - from.minX) * p, y: from.minY + (whole.minY - from.minY) * p,
                          width: from.width + (whole.width - from.width) * p, height: from.height + (whole.height - from.height) * p)
            radius = fromRadius + (round - fromRadius) * q
            surface = Double(min(q / 0.3, 1))
            inner = Double(max((q - 0.3) / 0.7, 0))
        } else {
            let s = reduce ? 1 : 0.94 + 0.06 * p
            rect = CGRect(x: whole.midX - whole.width * s / 2, y: whole.midY - whole.height * s / 2, width: whole.width * s, height: whole.height * s)
            radius = round
            surface = Double(q)
            inner = 1
        }
        let shape = PhoneRadius.shape(radius)
        return content
            .frame(width: w, height: h)
            .scaleEffect(max(rect.width, 1) / w)
            .opacity(inner)
            .frame(width: max(rect.width, 1), height: max(rect.height, 1))
            .clipShape(shape)
            // the shadow is the box's alone: on the whole view SwiftUI would give every page and line inside one too
            .background { shape.fill(PhoneTone.ferb).panelShadow() }
            .opacity(surface)
            .position(x: rect.midX, y: rect.midY)
    }
}

/// The box itself: the name, its detail and the × on top, the thing under them (FERB's black, the card's corners and
/// the panel's shadow are the host's `Growing`). Dragged down past a quarter of its height (or flung) it closes; less,
/// it springs back.
struct ViewerBox: View {
    let shown: ViewerShown
    /// His swipe down: the host carries the box with it.
    @Binding var drag: CGFloat
    var onClose: () -> Void = {}
    var onOpenWith: () -> Void = {}
    var onRetry: () -> Void = {}
    var onOpenPage: (URL) -> Void = { _ in }
    @State private var height: CGFloat = 1

    /// Past this share of the box's height, or faster than `fling` points a second, a drag down closes it.
    static let dismissShare: CGFloat = 0.25
    static let fling: CGFloat = 900

    var body: some View {
        VStack(spacing: 0) {
            header.contentShape(Rectangle()).gesture(dismissDrag)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(PhoneRadius.shape(PhoneRadius.inner))
                .padding(.horizontal, 8).padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max($0, 1) }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { onClose() }
        .modifier(Shield(on: shown.shielded))
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(shown.name).phone(.strong, .white).lineLimit(1).truncationMode(.middle)
                if !shown.detail.isEmpty { Text(shown.detail).phone(.note, PhoneTone.onFerbDim).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(PhoneTone.ferbFill, in: Circle())
                .frame(width: PhoneMetric.hitTarget, height: PhoneMetric.hitTarget)
                .contentShape(Circle())
                .pressable(onClose, label: L.s("viewer_close"))
                .accessibilityIdentifier("viewer-close")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
    }

    /// The drag that closes it: on the header always, on a body that doesn't scroll or pan itself. Read on the screen:
    /// the box moves and shrinks under the finger.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { drag = max(0, $0.translation.height) }
            .onEnded { v in dragEnded(v.translation.height, v.velocity.height) }
    }

    private func dragEnded(_ dy: CGFloat, _ speed: CGFloat) {
        if dy > height * Self.dismissShare || speed > Self.fling {
            onClose()
        } else {
            withAnimation(FerbMotion.sheet.animation) { drag = 0 }
        }
    }

    @ViewBuilder private var content: some View {
        switch shown.body {
        case .picture(let image):
            ZoomablePicture(image: image, onDrag: { drag = max(0, $0) }, onDragEnd: dragEnded)
                .accessibilityLabel(shown.name)
        case .video(let url):
            ViewerVideo(url: url)
        case .pdf(let doc):
            ViewerPdf(doc: doc)
        case .text(let text, let mono, let cut):
            ViewerText(text: text, mono: mono, cut: cut)
        case .document(let url):
            ViewerQuickLook(url: url).background(Color.white)
        case .other(let name, let size, let canOpen, let phase):
            centered {
                FileIcon(name: name, width: 56)
                VStack(spacing: 4) {
                    Text(name).phone(.heading, .white).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    if !size.isEmpty { Text(size).phone(.note, PhoneTone.onFerbDim) }
                }
                if canOpen {
                    VerbPill(L.s("open_with"), look: .main, phase: phase) { onOpenWith() }
                        .accessibilityIdentifier("viewer-open-with")
                }
            }
        case .fetching(let name, let fraction, let words, let thumbnail):
            if let thumbnail {
                ZStack(alignment: .bottom) {
                    Image(uiImage: thumbnail).resizable().scaledToFit().opacity(0.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 6) {
                        ProgressBar(value: fraction, tint: .white, height: 4).frame(width: 160)
                        Text(words).phone(.caption, PhoneTone.onFerbDim)
                    }
                    .padding(.bottom, 20)
                }
                .contentShape(Rectangle()).gesture(dismissDrag)
            } else {
                centered {
                    FileIcon(name: name, width: 48)
                    Text(L.s("trail_loading")).phone(.note, PhoneTone.onFerbDim)
                    ProgressBar(value: fraction, tint: .white, height: 4).frame(width: 160)
                    Text(words).phone(.caption, PhoneTone.onFerbDim)
                }
            }
        case .failed(let name, let words):
            centered {
                FileIcon(name: name, width: 48)
                Text(words).phone(.note, PhoneTone.redOnFerb).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                VerbPill(L.s("try_again"), look: .main) { onRetry() }.accessibilityIdentifier("viewer-retry")
            }
        case .link(let title, let summary, let site, let picture, let url):
            VStack(alignment: .leading, spacing: 12) {
                if let picture {
                    Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { Image(uiImage: picture).resizable().scaledToFill() }
                        .clipShape(PhoneRadius.shape(PhoneRadius.inner))
                }
                Text(title).phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
                if let summary, !summary.isEmpty {
                    Text(summary).phone(.body, PhoneTone.onFerbDim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                Text(site).phone(.caption, PhoneTone.onFerbDim)
                if let url { VerbPill(L.s("viewer_open_page"), look: .main) { onOpenPage(url) }.padding(.top, 4) }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle()).gesture(dismissDrag)
        }
    }

    /// A body in the middle of the box; dragged down it closes the box.
    private func centered<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 16) { c() }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle()).gesture(dismissDrag)
    }

    private struct Shield: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View {
            if on { content.screenshotShielded() } else { content }
        }
    }
}

// MARK: The bodies

/// A picture that fits the box, zooms with two fingers (to five times) or a double tap (two and a half), and pans
/// when zoomed; at its own size a drag down closes the box.
struct ZoomablePicture: View {
    let image: UIImage
    var onDrag: (CGFloat) -> Void = { _ in }
    var onDragEnd: (CGFloat, CGFloat) -> Void = { _, _ in }
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var start: CGSize = .zero

    static let most: CGFloat = 5
    static let doubleTap: CGFloat = 2.5

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image).resizable().scaledToFit()
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(offset)
                .contentShape(Rectangle())
                .gesture(MagnifyGesture()
                    .onChanged { v in scale = min(max(base * v.magnification, 1), Self.most) }
                    .onEnded { _ in
                        base = scale
                        if scale <= 1.01 { withAnimation(KitMotion.move) { scale = 1; base = 1; offset = .zero; start = .zero } }
                    })
                .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { v in
                        if scale > 1 {
                            offset = clamp(CGSize(width: start.width + v.translation.width, height: start.height + v.translation.height), geo.size)
                        } else {
                            onDrag(v.translation.height)
                        }
                    }
                    .onEnded { v in
                        if scale > 1 { start = offset } else { onDragEnd(v.translation.height, v.velocity.height) }
                    })
                .onTapGesture(count: 2) {
                    withAnimation(KitMotion.move) {
                        if scale > 1 { scale = 1; base = 1; offset = .zero; start = .zero } else { scale = Self.doubleTap; base = Self.doubleTap }
                    }
                }
        }
        .clipped()
    }

    /// Keeps the zoomed picture over the box: it never pans off past its own edge.
    private func clamp(_ o: CGSize, _ size: CGSize) -> CGSize {
        let x = size.width * (scale - 1) / 2, y = size.height * (scale - 1) / 2
        return CGSize(width: min(max(o.width, -x), x), height: min(max(o.height, -y), y))
    }
}

/// A video that plays as it opens; a tap pauses and plays it again, the play disc showing while it waits.
struct ViewerVideo: View {
    let url: URL
    @State private var player: AVPlayer?
    @State private var playing = false

    var body: some View {
        ZStack {
            Color.black
            if let player { PlayerLayerView(player: player) }
            if !playing {
                Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white)
                    .frame(width: 56, height: 56).background(Color.white.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard let player else { return }
            if playing { player.pause() } else { player.play() }
            playing.toggle()
        }
        .onAppear {
            let p = AVPlayer(url: url)
            player = p
            p.play()
            playing = true
        }
        .onDisappear { player?.pause() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { n in
            guard let item = n.object as? AVPlayerItem, item === player?.currentItem else { return }
            player?.seek(to: .zero)
            playing = false
        }
    }

    private struct PlayerLayerView: UIViewRepresentable {
        let player: AVPlayer
        func makeUIView(context: Context) -> PlayerView {
            let v = PlayerView()
            v.playerLayer.player = player
            v.playerLayer.videoGravity = .resizeAspect
            return v
        }
        func updateUIView(_ v: PlayerView, context: Context) { v.playerLayer.player = player }

        final class PlayerView: UIView {
            override static var layerClass: AnyClass { AVPlayerLayer.self }
            var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        }
    }
}

/// A PDF's pages top to bottom, each the box's width on white, 8 apart, with the page he is on in a capsule at the foot.
/// In a still picture (the screenshots) its first pages without the scroll view, which ImageRenderer can't draw.
struct ViewerPdf: View {
    let doc: PDFDocument
    @State private var showing: Set<Int> = [0]
    @Environment(\.stillMotion) private var still

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .bottom) {
                if still != nil {
                    VStack(spacing: 8) {
                        ForEach(0..<min(doc.pageCount, 3), id: \.self) { i in page(i, width: width) }
                    }
                    .frame(width: width, height: geo.size.height, alignment: .top)
                    .clipped()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(0..<doc.pageCount, id: \.self) { i in
                                page(i, width: width)
                                    .onAppear { showing.insert(i) }
                                    .onDisappear { showing.remove(i) }
                            }
                        }
                    }
                }
                if doc.pageCount > 1 {
                    Text(L.s("viewer_page_of", (showing.min() ?? 0) + 1, doc.pageCount))
                        .phone(.status, PhoneTone.onFerbDim)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(PhoneTone.ferbLifted, in: Capsule())
                        .padding(.bottom, 10)
                        .accessibilityIdentifier("viewer-page")
                }
            }
        }
    }

    private func page(_ i: Int, width: CGFloat) -> some View {
        let p = doc.page(at: i)
        let box = p?.bounds(for: .cropBox).size ?? CGSize(width: 612, height: 792)
        let height = width * box.height / max(box.width, 1)
        return ZStack {
            Color.white
            if let p { Image(uiImage: PageCache.image(doc, i, p, width: width)).resizable().scaledToFit() }
        }
        .frame(width: width, height: height)
        .accessibilityLabel(L.s("viewer_page_of", i + 1, doc.pageCount))
    }

    /// Pages drawn once at the box's width (three pixels a point), the newest few kept.
    @MainActor enum PageCache {
        private static var made: [String: UIImage] = [:]
        private static var order: [String] = []
        static func image(_ doc: PDFDocument, _ i: Int, _ page: PDFPage, width: CGFloat) -> UIImage {
            let key = "\(ObjectIdentifier(doc).hashValue):\(i):\(Int(width))"
            if let m = made[key] { return m }
            // drawn by hand on white: PDFKit's own thumbnail adds a shadow under the page
            let bounds = page.bounds(for: .cropBox)
            let w = max(width, 1)
            let size = CGSize(width: w, height: w * bounds.height / max(bounds.width, 1))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            format.opaque = true
            let img = UIGraphicsImageRenderer(size: size, format: format).image { c in
                UIColor.white.setFill()
                c.fill(CGRect(origin: .zero, size: size))
                let g = c.cgContext
                g.translateBy(x: 0, y: size.height)
                g.scaleBy(x: size.width / max(bounds.width, 1), y: -size.height / max(bounds.height, 1))
                g.translateBy(x: -bounds.minX, y: -bounds.minY)
                page.draw(with: .cropBox, to: g)
            }
            made[key] = img
            order.append(key)
            while order.count > 24 { made[order.removeFirst()] = nil }
            return img
        }
    }
}

/// Text as it is, selectable, white on the box's black; code and data in the fixed face. In a still picture without
/// its scroll view.
struct ViewerText: View {
    let text: String
    let mono: Bool
    var cut = false
    @Environment(\.stillMotion) private var still

    var body: some View {
        let words = VStack(alignment: .leading, spacing: 16) {
            Text(text)
                .font(mono ? .system(size: 13, design: .monospaced) : .system(size: 15))
                .foregroundStyle(.white)
                .lineSpacing(mono ? 2 : 3)
                .textSelection(.enabled)
            if cut { Text(L.s("viewer_text_cut")).phone(.note, PhoneTone.onFerbDim) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        if still != nil {
            words.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).clipped()
        } else {
            ScrollView { words }
        }
    }
}

/// QuickLook's preview of a document, inside the box (never its own full screen).
struct ViewerQuickLook: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        return ql
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            controller.reloadData()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}

// MARK: From the model

extension ViewerShown {
    /// The most of a text file read: past it, the start shows.
    static let textMost = 1 << 20
    /// Prose; everything else of the text kinds is code or data, in the fixed face.
    private static let proseKinds: Set<String> = ["txt", "md", "markdown"]

    @MainActor static func of(_ v: ViewerState, model: AppModel) -> ViewerShown {
        let name = v.what.name
        switch v.what {
        case .picture(let id, _, let window):
            if let data = model.answerPictures[id], let image = UIImage(data: data) {
                return ViewerShown(name: name, detail: "", body: .picture(image), shielded: window)
            }
            return ViewerShown(name: name, detail: "", body: .fetching(name: name, fraction: 0, words: "", thumbnail: nil), shielded: window)
        case .pasted(let text, _):
            let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
            return ViewerShown(name: name, detail: lines == 1 ? L.s("given_pasted_line") : L.s("given_pasted_lines", lines),
                               body: .text(text, mono: false))
        case .link(let url, _):
            let page = model.linkPages[url]
            let site = page?.site ?? URL(string: url)?.host ?? url
            return ViewerShown(name: page?.title ?? site, detail: site,
                               body: .link(title: page?.title ?? site, summary: page?.summary, site: shortAddress(url),
                                           picture: page?.picture.flatMap(UIImage.init(data:)), url: Present.webPage(url) ?? URL(string: url)))
        case .held(let path, _, let size):
            return local(path, name: name, kind: v.kind, size: size, detail: Thumbnail.detail(path, name, size: size), v: v)
        case .macFile(let path, _, let size, _, let gone):
            let given = model.given[path]
            let detail = ChatRowView.givenDetail(given)
            if gone || given?.gone == true {
                return ViewerShown(name: name, detail: L.s("given_gone"), body: .other(name: name, size: "", canOpen: false, phase: .idle))
            }
            let bytes = size > 0 ? size : Int64(given?.size ?? 0)
            return fromTransfer(model.viewerFile, name: name, kind: v.kind, size: bytes, detail: detail, v: v,
                                thumbnail: model.givenPictures[path].flatMap(UIImage.init(data:)))
        case .taskFile(_, _, _, let detail):
            return fromTransfer(model.viewerFile, name: name, kind: v.kind, size: 0, detail: detail ?? "", v: v, thumbnail: nil)
        }
    }

    /// A file of the Mac, by where its transfer stands.
    @MainActor private static func fromTransfer(_ t: FileTransfer?, name: String, kind: ViewKind, size: Int64, detail: String, v: ViewerState,
                                                thumbnail: UIImage?) -> ViewerShown {
        let sizeWords = size > 0 ? ByteCountFormatter.string(fromByteCount: size, countStyle: .file) : ""
        let lineTwo = detail.isEmpty ? sizeWords : detail
        guard let t else {
            // not asked for yet: what can't be drawn waits for Open with
            return ViewerShown(name: name, detail: lineTwo, body: .other(name: name, size: sizeWords, canOpen: true, phase: .idle))
        }
        switch t.phase {
        case .done:
            if kind == .other {
                return ViewerShown(name: name, detail: lineTwo, body: .other(name: name, size: sizeWords, canOpen: true, phase: .idle))
            }
            return local(t.local, name: name, kind: kind, size: t.total, detail: lineTwo, v: v)
        case .running:
            let amount = L.s("tr_card_amount", ByteCountFormatter.string(fromByteCount: t.done, countStyle: .file),
                             ByteCountFormatter.string(fromByteCount: max(t.total, size), countStyle: .file))
            if kind == .other || v.sharing {
                return ViewerShown(name: name, detail: lineTwo,
                                   body: .other(name: name, size: sizeWords, canOpen: true, phase: .working(L.s("trail_loading").trimmingCharacters(in: CharacterSet(charactersIn: "…")))))
            }
            return ViewerShown(name: name, detail: lineTwo, body: .fetching(name: name, fraction: t.fraction, words: amount, thumbnail: thumbnail))
        case .paused, .failed, .waitingPath:
            let words = t.problem?.text ?? (t.keyPlace ? L.bio("files_not_opened") : L.s("tr_card_paused_word"))
            return ViewerShown(name: name, detail: lineTwo, body: .failed(name: name, words: words))
        }
    }

    /// A file on this phone, drawn as what it is.
    @MainActor private static func local(_ path: String, name: String, kind: ViewKind, size: Int64, detail: String, v: ViewerState) -> ViewerShown {
        let url = URL(fileURLWithPath: path)
        let sizeWords = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        let fallback = ViewerShown(name: name, detail: detail, body: .other(name: name, size: sizeWords, canOpen: true, phase: .idle))
        switch kind {
        case .picture:
            guard let image = Loaded.picture(path) else { return fallback }
            return ViewerShown(name: name, detail: detail, body: .picture(image))
        case .video:
            return ViewerShown(name: name, detail: detail, body: .video(url))
        case .pdf:
            guard let doc = Loaded.pdf(path) else { return fallback }
            let pages = L.plural("given_pages", doc.pageCount)
            return ViewerShown(name: name, detail: "\(pages) · \(sizeWords)", body: .pdf(doc))
        case .text:
            guard let read = Loaded.text(path, most: textMost) else { return fallback }
            let ext = (name as NSString).pathExtension.lowercased()
            return ViewerShown(name: name, detail: detail, body: .text(read.text, mono: !proseKinds.contains(ext), cut: read.cut))
        case .document:
            guard QLPreviewController.canPreview(url as NSURL) else { return fallback }
            return ViewerShown(name: name, detail: detail, body: .document(url))
        case .other:
            return fallback
        }
    }
}

/// What the viewer read of a file on this phone, kept by path (the newest few), so a redraw never reads it again. A
/// picture is decoded at most 2048 pixels a side.
@MainActor enum Loaded {
    private static var pictures: [String: UIImage] = [:]
    private static var pdfs: [String: PDFDocument] = [:]
    private static var texts: [String: (text: String, cut: Bool)] = [:]
    private static var order: [String] = []

    private static func keep(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > 8 {
            let k = order.removeFirst()
            pictures[k] = nil; pdfs[k] = nil; texts[k] = nil
        }
    }

    static func picture(_ path: String) -> UIImage? {
        if let p = pictures[path] { return p }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 2048]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        pictures[path] = image
        keep(path)
        return image
    }

    static func pdf(_ path: String) -> PDFDocument? {
        if let d = pdfs[path] { return d }
        guard let d = PDFDocument(url: URL(fileURLWithPath: path)), d.pageCount > 0 else { return nil }
        pdfs[path] = d
        keep(path)
        return d
    }

    static func text(_ path: String, most: Int) -> (text: String, cut: Bool)? {
        if let t = texts[path] { return t }
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: most)) ?? Data()
        let size = ((try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber)?.intValue ?? 0
        let t = (String(decoding: data, as: UTF8.self), size > data.count)
        texts[path] = t
        keep(path)
        return t
    }
}

// MARK: A picture the Mac no longer holds

/// A picture FERB showed in an answer that the Mac no longer holds (ORCH-807: it lives in the Mac's memory only, so a
/// restart loses it): its place, the bubble's width and 170 high on a chip's corners, and FERB.app's own line under it
/// (ShownPictures.goneLine). Android: Main.kt `AnswerPicture`.
struct PictureGone: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PhoneRadius.shape(PhoneRadius.chip).fill(PhoneTone.ferbFill.opacity(0.6))
                .frame(maxWidth: .infinity).frame(height: 170)
            Text(L.s("answer_picture_gone")).phone(.caption, PhoneTone.onFerbDim)
        }
        .accessibilityElement(children: .combine)
    }
}
