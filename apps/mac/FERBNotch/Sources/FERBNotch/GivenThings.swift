import AppKit
import AVFoundation
import FerbKit
import NotchCore
import PDFKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// What the owner gives FERB, shown as the things they are (the owner's redesign lab, APP-1161: re.given, re.given.sent,
// re.given.many; ~/Desktop/ferb-ui-redesign ExhibitsRGiven/Kit+RGiven.swift `ThingView`, `ThingTray`, `ThingBubble`,
// `ThingCell`, `PictureCell`; the kit's `GivenView`): every thing is a 52-point tile, light on the glass in the composer
// and white on his blue once sent; a picture is its picture, a video its first frame with its length, a document a page
// with its kind, its name and "12 pages · 2.1 MB", a folder its folder with "8 files · 2.1 MB", a long paste its first
// words. In place of the lab's stand-in pictures the app draws the file's own (Quick Look's thumbnail).

/// What a file on this Mac is, for the face it gets.
enum GivenFileKind: Equatable {
    case picture
    case video
    case folder
    /// A document; `kind` is its short type on the page ("PDF", "DOCX").
    case document(kind: String)

    init(_ url: URL) {
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
           !Self.isPackage(url) {
            self = .folder
            return
        }
        let type = UTType(filenameExtension: url.pathExtension)
        if let type, type.conforms(to: .image) { self = .picture }
        else if let type, type.conforms(to: .movie) || type.conforms(to: .audiovisualContent) && !type.conforms(to: .audio) {
            self = .video
        } else {
            let ext = url.pathExtension.uppercased()
            self = .document(kind: ext.isEmpty ? "File" : ext)
        }
    }

    /// An app or another bundle is one thing, not a folder.
    private static func isPackage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    /// Shown as a picture: a picture or a video's first frame.
    var isPicture: Bool { self == .picture || self == .video }
}

/// The facts a thing's second line says, read from the file once while the app runs: a document's pages and size, a
/// video's length, a folder's count and size. Nothing leaves the Mac; a file that is gone has none.
@MainActor
final class GivenFileFacts: ObservableObject {
    static let shared = GivenFileFacts()
    struct Facts: Equatable {
        var detail: String?
        var length: String?
        var missing = false
    }
    @Published private(set) var facts: [URL: Facts] = [:]
    private var asked: Set<URL> = []

    func facts(_ url: URL) -> Facts? { facts[url] }

    func load(_ url: URL) {
        guard !asked.contains(url) else { return }
        asked.insert(url)
        let kind = GivenFileKind(url)
        Task.detached(priority: .utility) {
            let read = await Self.read(url, kind: kind)
            await MainActor.run { self.facts[url] = read }
        }
    }

    nonisolated static func read(_ url: URL, kind: GivenFileKind) async -> Facts {
        guard FileManager.default.fileExists(atPath: url.path) else { return Facts(missing: true) }
        switch kind {
        case .folder:
            return Facts(detail: folderLine(url))
        case .video:
            let seconds = (try? await AVURLAsset(url: url).load(.duration)).map(CMTimeGetSeconds) ?? .nan
            return Facts(detail: size(url), length: seconds.isFinite && seconds > 0 ? length(seconds) : nil)
        case .document:
            let pages = url.pathExtension.lowercased() == "pdf" ? PDFDocument(url: url)?.pageCount : nil
            let parts = [pages.map { $0 == 1 ? "1 page" : "\($0) pages" }, size(url)].compactMap { $0 }
            return Facts(detail: parts.isEmpty ? nil : parts.joined(separator: " · "))
        case .picture:
            return Facts(detail: size(url))
        }
    }

    nonisolated static func size(_ url: URL) -> String? {
        guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// "8 files · 2.1 MB": its files at any depth; past `countLimit` only the count it reached, with no size.
    nonisolated static func folderLine(_ url: URL, countLimit: Int = 5000) -> String? {
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                        options: [.skipsHiddenFiles]) else { return nil }
        var files = 0
        var bytes: Int64 = 0
        for case let item as URL in walk {
            guard let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            files += 1
            bytes += Int64(values.fileSize ?? 0)
            if files >= countLimit { return "\(files.formatted())+ files" }
        }
        let count = files == 1 ? "1 file" : "\(files.formatted()) files"
        return files == 0 ? "Empty" : "\(count) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    /// "0:42", "12:05", "1:02:10".
    nonisolated static func length(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// A file's own picture: Quick Look's thumbnail, made once per path and size while the app runs. Until it comes, or
/// when the file is gone, a soft shape in its place (the lab's loading rule, ExhibitsRThings/Pictures.swift), never an
/// invented picture.
struct FileThumbnail: View {
    let path: String
    let size: CGSize
    var onBlue = false
    /// Told once the file's own picture is there (a drawn stand-in under it can then step back).
    var onReady: (() -> Void)? = nil
    @State private var image: NSImage?

    @MainActor private static var made: [String: NSImage] = [:]

    init(path: String, size: CGFloat, onBlue: Bool = false) {
        self.init(path: path, size: CGSize(width: size, height: size), onBlue: onBlue)
    }

    init(path: String, size: CGSize, onBlue: Bool = false, onReady: (() -> Void)? = nil) {
        self.path = path
        self.size = size
        self.onBlue = onBlue
        self.onReady = onReady
    }

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { Rectangle().fill(onBlue ? Color.white.opacity(0.16) : Tone.fill2) }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
        .task(id: path) {
            let key = "\(path)#\(Int(size.width))x\(Int(size.height))"
            if let kept = Self.made[key] { image = kept; onReady?(); return }
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let side = max(size.width, size.height)
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                       scale: scale, representationTypes: .thumbnail)
            guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return }
            Self.made[key] = made.nsImage
            image = made.nsImage
            onReady?()
        }
    }
}

/// A sheet of paper with its kind written on it (the lab's `PageGlyph`).
struct PageGlyph: View {
    var kind: String
    var onBlue = false
    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(onBlue ? .white : Tone.text)
            .frame(width: 26, height: 34)
            .overlay(alignment: .bottom) {
                Text(kind.uppercased().prefix(6)).font(.system(size: 7, weight: .heavy)).foregroundStyle(.black.opacity(0.7))
                    .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 2).padding(.bottom, 4)
            }
            .overlay(alignment: .top) {
                VStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { _ in Capsule().fill(.black.opacity(0.18)).frame(height: 1.5) }
                }
                .padding(.horizontal, 5).padding(.top, 6)
            }
            .accessibilityHidden(true)
    }
}

/// A folder: its tab and its body (the lab's `FolderGlyph`).
struct FolderGlyph: View {
    var onBlue = false
    var body: some View {
        let ink: Color = onBlue ? .white : Tone.text
        ZStack(alignment: .topLeading) {
            UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 3,
                                   style: .continuous)
                .fill(ink.opacity(0.6)).frame(width: 13, height: 6)
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ink.opacity(0.92)).padding(.top, 4)
        }
        .accessibilityHidden(true)
    }
}

/// A video's length on its picture (the lab's `lengthTag`).
private func lengthTag(_ length: String) -> some View {
    Text(length).ink(.micro, color: .white).monospacedDigit()
        .padding(.horizontal, 5).padding(.vertical, 1.5)
        .background(.black.opacity(0.55), in: Capsule()).padding(5)
}

/// The kit's way to take a given thing away again: a small ivory disc with its ✕, shown while the pointer is on the
/// thing (re.given.many "Hovering one").
private struct RemoveDisc: View {
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(.black)
                .frame(width: 15, height: 15).background(Tone.text, in: Circle())
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .pointingHand("button")
        .offset(x: 9, y: -9)
        .help("Remove \(name)")
        .accessibilityLabel("Remove \(name)")
    }
}

/// One file as a 52-point thing (the kit's `GivenView`): in the composer it can be taken away, once sent it sits on his
/// blue. A click shows it in Finder, with the same menu and drag as a reply's file (APP-573); a file that is gone says
/// so on itself, stepped back (the lab's `ProblemFace`).
struct GivenFileTile: View {
    let url: URL
    @ObservedObject var model: NotchModel
    var onBlue = false
    var onRemove: (() -> Void)? = nil
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()
    @State private var hovered = false

    private var kind: GivenFileKind { GivenFileKind(url) }
    private var read: GivenFileFacts.Facts? { facts.facts(url) }
    private var gone: Bool { card.unavailable || read?.missing == true }
    private var fill: Color { onBlue ? .white.opacity(0.16) : Tone.fill2 }
    private var dim: Color { onBlue ? .white.opacity(0.75) : Tone.textFaint }
    private var ink: Color { onBlue ? .white : Tone.text }
    func reveal() { card.reveal(url, with: model) }

    var body: some View {
        Button(action: reveal) { face }
            .buttonStyle(.plain)
            .help(url.lastPathComponent)
            .accessibilityLabel("Show \(url.lastPathComponent) in Finder")
            .modifier(FileCardMenu(url: url, model: model, card: card))
            .overlay(alignment: .topTrailing) {
                if let onRemove, hovered { RemoveDisc(name: url.lastPathComponent, action: onRemove).transition(.opacity) }
            }
            .onHover { hovered = $0 }
            .animation(Motion.hover, value: hovered)
            .onAppear { GivenFileFacts.shared.load(url) }
    }

    @ViewBuilder private var face: some View {
        if gone {
            // a thing that can't be shown: its picture stepped back, its name, and why in one line
            HStack(spacing: Space.s) {
                thumb.opacity(0.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent).ink(.label, color: dim).lineLimit(1).truncationMode(.middle)
                    Text(FileCardState.unavailableLine).ink(.caption, color: Lamp.redSoft).lineLimit(1)
                }
            }
            .padding(.horizontal, Space.s).padding(.trailing, Space.xs)
            .frame(height: 52).frame(maxWidth: 236, alignment: .leading)
            .background(onBlue ? Color.white.opacity(0.1) : Tone.fill1, in: Radius.shape(Radius.inner))
        } else {
            tile
                .frame(height: 52)
                .background(fill, in: Radius.shape(Radius.inner))
                .clipShape(Radius.shape(Radius.inner))
                .overlay { if hovered && onRemove == nil { Radius.shape(Radius.inner).fill(ink.opacity(0.08)) } }
                .contentShape(Radius.shape(Radius.inner))
        }
    }

    @ViewBuilder private var tile: some View {
        switch kind {
        case .picture:
            FileThumbnail(path: url.path, size: 52, onBlue: onBlue)
        case .video:
            FileThumbnail(path: url.path, size: CGSize(width: 84, height: 52), onBlue: onBlue)
                .overlay { Color.black.opacity(0.22) }
                .overlay {
                    Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(.black.opacity(0.45), in: Circle())
                }
                .overlay(alignment: .bottomTrailing) {
                    if let length = read?.length {
                        Text(length).font(.system(size: 9, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                            .background(.black.opacity(0.55), in: Capsule()).padding(4)
                    }
                }
        case .folder:
            HStack(spacing: Space.s) {
                FolderGlyph(onBlue: onBlue).frame(width: 32, height: 26)
                lines(url.lastPathComponent, read?.detail ?? "Folder")
            }
            .padding(.horizontal, Space.s).padding(.trailing, Space.xs)
            .frame(maxWidth: 210, alignment: .leading)
        case .document(let short):
            HStack(spacing: Space.s) {
                PageGlyph(kind: short, onBlue: onBlue)
                lines(url.lastPathComponent, read?.detail ?? short)
            }
            .padding(.horizontal, Space.s)
            .frame(maxWidth: 190, alignment: .leading)
        }
    }

    private var thumb: some View {
        Group {
            switch kind {
            case .picture, .video: Radius.shape(Radius.chip).fill(fill)
            case .folder: FolderGlyph(onBlue: onBlue).frame(width: 30, height: 24)
            case .document(let short): PageGlyph(kind: short, onBlue: onBlue).scaleEffect(0.85)
            }
        }
        .frame(width: 34, height: 34)
    }

    private func lines(_ first: String, _ second: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(first).ink(.label, color: ink).lineLimit(1).truncationMode(.middle)
            Text(second).ink(.caption, color: dim).lineLimit(1)
        }
    }
}

/// A long paste held in the composer (APP-935) as the lab draws it: its first words over two lines, then "Pasted text ·
/// 48 lines", 176 wide; a click opens the whole text above the row to read and edit (APP-1143), lit while open.
struct HeldPasteTile: View {
    let paste: HeldPaste
    @ObservedObject var model: NotchModel
    @State private var hovered = false

    private var first: String {
        paste.text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }

    var body: some View {
        Button { model.toggleShownPaste(paste.id) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(first).ink(.caption).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("Pasted text · \(paste.size)").ink(.micro, .faint).lineLimit(1)
            }
            .padding(.horizontal, Space.s)
            .frame(width: 176, height: 52, alignment: .leading)
            .background(Tone.fill2, in: Radius.shape(Radius.inner))
            .overlay {
                if model.shownPaste == paste.id || hovered { Radius.shape(Radius.inner).fill(Tone.text.opacity(0.12)) }
            }
            .contentShape(Radius.shape(Radius.inner))
        }
        .buttonStyle(.plain)
        .help("Click to see and edit the text")
        .accessibilityLabel("Pasted text, \(paste.size). Show and edit the text")
        .overlay(alignment: .topTrailing) {
            if hovered { RemoveDisc(name: "pasted text") { model.removeHeldPaste(paste.id) }.transition(.opacity) }
        }
        .onHover { hovered = $0 }
        .animation(Motion.hover, value: hovered)
        .animation(Motion.quick, value: model.shownPaste == paste.id)
    }
}

/// A promised file still on its way (APP-936): already its final size, stepped back while it arrives (re.given "Still
/// arriving"); the ✕ stops waiting for it.
struct ArrivingFileTile: View {
    let file: ReceivingFile
    @ObservedObject var model: NotchModel
    @State private var hovered = false

    private var title: String { file.name ?? "Dropped file" }

    var body: some View {
        HStack(spacing: Space.s) {
            PageGlyph(kind: file.name.map { URL(fileURLWithPath: $0).pathExtension }.flatMap { $0.isEmpty ? nil : $0 } ?? "File")
            VStack(alignment: .leading, spacing: 1) {
                Text(title).ink(.label).lineLimit(1).truncationMode(.middle)
                Text("Arriving…").ink(.caption, .faint).lineLimit(1)
            }
        }
        .padding(.horizontal, Space.s)
        .frame(height: 52).frame(maxWidth: 190, alignment: .leading)
        .background(Tone.fill2, in: Radius.shape(Radius.inner))
        .opacity(0.7)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), arriving")
        .overlay(alignment: .topTrailing) {
            if hovered { RemoveDisc(name: title) { model.cancelReceiving(file.id) }.transition(.opacity) }
        }
        .onHover { hovered = $0 }
        .animation(Motion.hover, value: hovered)
    }
}

/// The things waiting to go with a message, in one row that scrolls sideways (the lab's `ThingTray`). When some are out
/// of sight the row fades at its edge and says how many more there are.
struct ComposerThingRow: View {
    @ObservedObject var model: NotchModel
    @State private var frames: [Int: CGRect] = [:]
    @State private var visibleWidth: CGFloat = 0

    private var count: Int { model.session.attachments.count + model.receivingFiles.count + model.heldPastes.count }

    /// How many things lie wholly or partly past the right edge.
    private var more: Int {
        guard visibleWidth > 0 else { return 0 }
        return frames.values.filter { $0.maxX > visibleWidth - 2 }.count
    }

    /// The row is wider than its place, so the native scroller shows (APP-1175): room under the things for it, so it
    /// never lies over one (owner, 2026-12-04, APP-1194).
    var scrolls: Bool { more > 0 || (frames.values.map(\.minX).min() ?? 0) < -1 }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(model.session.attachments.enumerated()), id: \.element) { index, url in
                    GivenFileTile(url: url, model: model, onRemove: { model.removeAttachment(url) })
                        .measured(index, in: "things")
                        .transition(.arrive)
                }
                ForEach(Array(model.receivingFiles.enumerated()), id: \.element.id) { index, file in
                    ArrivingFileTile(file: file, model: model)
                        .measured(model.session.attachments.count + index, in: "things")
                        .transition(.arrive)
                }
                ForEach(Array(model.heldPastes.enumerated()), id: \.element.id) { index, paste in
                    HeldPasteTile(paste: paste, model: model)
                        .measured(model.session.attachments.count + model.receivingFiles.count + index, in: "things")
                        .transition(.arrive)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, scrolls ? 14 : 0)
            .padding(.trailing, more > 0 ? 40 : 6)
            .padding(.leading, 2)
        }
        .scrollIndicators(.automatic)   // the native scroller, like every list (owner, 2026-12-04, APP-1175)
        .coordinateSpace(name: "things")
        .onPreferenceChange(ThingFrames.self) { frames = $0.filter { $0.key < count } }
        .background(GeometryReader { geo in Color.clear.onAppear { visibleWidth = geo.size.width }
            .onChange(of: geo.size.width) { _, width in visibleWidth = width } })
        .mask {
            LinearGradient(stops: more > 0
                           ? [.init(color: .black, location: 0), .init(color: .black, location: 0.68),
                              .init(color: .clear, location: 0.88), .init(color: .clear, location: 1)]
                           : [.init(color: .black, location: 0), .init(color: .black, location: 0.96),
                              .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .overlay(alignment: .trailing) {
            if more > 0 {
                Text("+\(more)").ink(.caption, weight: .semibold).monospacedDigit()
                    .padding(.horizontal, Space.s)
                    .frame(height: Metric.controlCompact)
                    .background(Tone.fill2, in: Capsule())
                    .padding(.top, 6).padding(.trailing, 4)
                    .help("Show the other \(more)")
                    .accessibilityLabel("\(more) more out of sight")
                    .transition(.swap)
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.move, value: count)
        .animation(Motion.quick, value: more)
        .animation(Motion.quick, value: scrolls)
    }
}

private struct ThingFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func measured(_ index: Int, in space: String) -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: ThingFrames.self, value: [index: geo.frame(in: .named(space))])
        })
    }
}

/// His message with the files he gave (the lab's `ThingBubble`): one picture or video alone is the picture itself, with
/// no blue around it; one other thing its tile on the blue; from two on a neat block: two or more pictures as squares
/// three across, everything else as tiles two across, then his words.
struct SentThingsBubble<Quote: View>: View {
    let words: String
    let files: [URL]
    @ObservedObject var model: NotchModel
    /// The message it quotes, above everything (a reply).
    @ViewBuilder var quote: Quote
    var hasQuote = false
    var width: CGFloat = 336

    private var kinds: [GivenFileKind] { files.map(GivenFileKind.init) }
    /// Pictures get squares only when there are at least two; a lone picture among other things is a tile.
    private var squares: Bool { kinds.filter(\.isPicture).count >= 2 }
    private var pictures: [URL] { squares ? files.filter { GivenFileKind($0).isPicture } : [] }
    private var others: [URL] { squares ? files.filter { !GivenFileKind($0).isPicture } : files }

    /// One picture or video sent alone, with no words and no quote.
    static func alone(_ words: String, _ files: [URL], quoted: Bool) -> URL? {
        guard files.count == 1, words.isEmpty, !quoted, let only = files.first, GivenFileKind(only).isPicture else { return nil }
        return only
    }

    var body: some View {
        if let only = Self.alone(words, files, quoted: hasQuote) {
            AlonePicture(url: only, model: model)
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                quote
                if files.count >= 2 { block } else {
                    HStack(spacing: 6) { ForEach(files, id: \.self) { GivenFileTile(url: $0, model: model, onBlue: true) } }
                }
                if !words.isEmpty {
                    NativeMessageText(words, size: Ink.body.size, color: .white).padding(.horizontal, 2)
                }
            }
            .padding(Space.s)
            .background(Lamp.blue, in: Radius.shape(Radius.surface))
        }
    }

    private var block: some View {
        let side = (width - 12) / 3
        let cell = (width - 6) / 2
        return VStack(alignment: .leading, spacing: 6) {
            if !pictures.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: 6), count: 3), alignment: .leading, spacing: 6) {
                    ForEach(pictures, id: \.self) { PictureSquare(url: $0, side: side, model: model) }
                }
            }
            if !others.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: 6), count: 2), alignment: .leading, spacing: 6) {
                    ForEach(others, id: \.self) { ThingCellTile(url: $0, model: model) }
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

/// A picture or video sent alone: the picture itself, 232 × 164, with a video's play mark and length (the lab's
/// `ThingBubble.alonePicture`). A click shows it in Finder.
private struct AlonePicture: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()

    var body: some View {
        Button { card.reveal(url, with: model) } label: {
            FileThumbnail(path: url.path, size: CGSize(width: 232, height: 164))
                .overlay {
                    if GivenFileKind(url) == .video {
                        Color.black.opacity(0.2)
                        Image(systemName: "play.fill").font(.system(size: 15)).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(.black.opacity(0.45), in: Circle())
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let length = facts.facts(url)?.length { lengthTag(length) }
                }
                .clipShape(Radius.shape(Radius.surface))
                .contentShape(Radius.shape(Radius.surface))
        }
        .buttonStyle(.plain)
        .help(url.lastPathComponent)
        .accessibilityLabel("\(url.lastPathComponent). Show in Finder")
        .modifier(FileCardMenu(url: url, model: model, card: card))
        .onAppear { GivenFileFacts.shared.load(url) }
    }
}

/// A picture in a sent message's grid: square, filling its cell (the lab's `PictureCell`).
private struct PictureSquare: View {
    let url: URL
    let side: CGFloat
    @ObservedObject var model: NotchModel
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()

    var body: some View {
        Button { card.reveal(url, with: model) } label: {
            FileThumbnail(path: url.path, size: side, onBlue: true)
                .overlay {
                    if GivenFileKind(url) == .video {
                        Color.black.opacity(0.2)
                        Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(.white)
                            .frame(width: 26, height: 26).background(.black.opacity(0.45), in: Circle())
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let length = facts.facts(url)?.length { lengthTag(length) }
                }
                .clipShape(Radius.shape(Radius.inner))
                .contentShape(Radius.shape(Radius.inner))
        }
        .buttonStyle(.plain)
        .help(url.lastPathComponent)
        .accessibilityLabel("\(url.lastPathComponent). Show in Finder")
        .modifier(FileCardMenu(url: url, model: model, card: card))
        .onAppear { GivenFileFacts.shared.load(url) }
    }
}

/// One thing in a sent message's grid: the same face at the cell's width, so many things make a neat block (the lab's
/// `ThingCell`): a picture among other things is its picture with its name and "Photo", a video "Video · 0:42".
private struct ThingCellTile: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()

    var body: some View {
        Button { card.reveal(url, with: model) } label: {
            Group {
                switch GivenFileKind(url) {
                case .picture:
                    picture("Photo")
                case .video:
                    picture(facts.facts(url)?.length.map { "Video · \($0)" } ?? "Video")
                case .folder:
                    row { FolderGlyph(onBlue: true).frame(width: 28, height: 22) }
                case .document(let short):
                    row { PageGlyph(kind: short, onBlue: true).scaleEffect(0.9) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 52)
            .background(.white.opacity(0.16), in: Radius.shape(Radius.inner))
            .clipShape(Radius.shape(Radius.inner))
            .contentShape(Radius.shape(Radius.inner))
        }
        .buttonStyle(.plain)
        .help(url.lastPathComponent)
        .accessibilityLabel("\(url.lastPathComponent). Show in Finder")
        .modifier(FileCardMenu(url: url, model: model, card: card))
        .onAppear { GivenFileFacts.shared.load(url) }
    }

    private var second: String {
        let read = facts.facts(url)
        if read?.missing == true || card.unavailable { return FileCardState.unavailableLine }
        if case .document(let short) = GivenFileKind(url) { return read?.detail ?? short }
        return read?.detail ?? "Folder"
    }

    private func picture(_ second: String) -> some View {
        HStack(spacing: Space.s) {
            FileThumbnail(path: url.path, size: 52, onBlue: true)
            texts(url.lastPathComponent, second)
        }
        .padding(.trailing, Space.s)
    }

    private func row<Lead: View>(@ViewBuilder _ lead: () -> Lead) -> some View {
        HStack(spacing: Space.s) {
            lead()
            texts(url.lastPathComponent, second)
        }
        .padding(.horizontal, Space.s)
    }

    private func texts(_ first: String, _ second: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(first).ink(.label, color: .white).lineLimit(1).truncationMode(.middle)
            Text(second).ink(.caption, color: .white.opacity(0.75)).lineLimit(1)
        }
    }
}
