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

    /// A sound (a voice memo, a recording): drawn as its waveform and length.
    static func isAudio(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true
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
        /// A screen capture, as macOS marks it (`kMDItemIsScreenCapture`): the picture is called what it is.
        var screenshot = false
        /// A sound's loudness in 26 steps, read from the file (its waveform).
        var wave: [Double]?
        /// A contact card's person (a .vcf: its name and how to reach them).
        var person: GivenKind?
        /// A table's header row and size (CSV and TSV, read from the file's start).
        var header: [String]?
        var rows = 0
        var columns = 0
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
        case .document where GivenFileKind.isAudio(url):
            let seconds = (try? await AVURLAsset(url: url).load(.duration)).map(CMTimeGetSeconds) ?? .nan
            return Facts(detail: size(url), length: seconds.isFinite && seconds > 0 ? length(seconds) : nil, wave: wave(url))
        case .document where url.pathExtension.lowercased() == "vcf":
            let card = (try? FileHandle(forReadingFrom: url)).flatMap { handle in
                defer { try? handle.close() }
                return try? handle.read(upToCount: 1 << 20)
            }
            return Facts(detail: size(url), person: card.flatMap(GivenKind.person(vCard:)))
        case .document where ["csv", "tsv"].contains(url.pathExtension.lowercased()):
            guard let table = table(url) else { return Facts(detail: size(url)) }
            return Facts(detail: size(url), header: table.header, rows: table.rows, columns: table.header.count)
        case .document:
            let pages = url.pathExtension.lowercased() == "pdf" ? PDFDocument(url: url)?.pageCount : nil
            let parts = [pages.map { $0 == 1 ? "1 page" : "\($0) pages" }, size(url)].compactMap { $0 }
            return Facts(detail: parts.isEmpty ? nil : parts.joined(separator: " · "))
        case .picture:
            let item = MDItemCreateWithURL(nil, url as CFURL)
            let capture = item.flatMap { MDItemCopyAttribute($0, "kMDItemIsScreenCapture" as CFString) as? Bool } ?? false
            return Facts(detail: size(url), screenshot: capture)
        }
    }

    /// A sound's loudness in `bars` steps: the peak of each stretch of its first channel (at most ten minutes read).
    nonisolated static func wave(_ url: URL, bars: Int = 26) -> [Double]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let frames = AVAudioFrameCount(min(file.length, Int64(file.processingFormat.sampleRate * 600)))
        guard frames > AVAudioFrameCount(bars),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              (try? file.read(into: buffer, frameCount: frames)) != nil, let samples = buffer.floatChannelData?[0] else { return nil }
        let count = Int(buffer.frameLength), step = max(1, count / bars)
        var peaks: [Double] = (0..<bars).map { bar in
            var peak: Float = 0
            for index in stride(from: bar * step, to: min(count, (bar + 1) * step), by: 1) { peak = max(peak, abs(samples[index])) }
            return Double(peak)
        }
        let top = peaks.max() ?? 0
        guard top > 0 else { return nil }
        peaks = peaks.map { $0 / top }
        return peaks
    }

    /// A CSV or TSV file's header row and how many rows follow it (its first megabyte read; quoted cells kept whole).
    nonisolated static func table(_ url: URL) -> (header: [String], rows: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1 << 20), let text = String(data: data, encoding: .utf8) else { return nil }
        let separator: Character = url.pathExtension.lowercased() == "tsv" ? "\t" : ","
        let lines = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = lines.first else { return nil }
        var cells: [String] = [], cell = "", quoted = false
        for character in first {
            if character == "\"" { quoted.toggle() }
            else if character == separator && !quoted { cells.append(cell); cell = "" }
            else { cell.append(character) }
        }
        cells.append(cell)
        let header = cells.map { $0.trimmingCharacters(in: .whitespaces) }
        guard header.count > 1 else { return nil }
        return (header, lines.count - 1)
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
/// blue. A click opens it in FERB's viewer, with the same menu and drag as a reply's file (APP-573); a file that is gone says
/// so on itself, stepped back (the lab's `ProblemFace`).
struct GivenFileTile: View {
    let url: URL
    @ObservedObject var model: NotchModel
    var onBlue = false
    var onRemove: (() -> Void)? = nil
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()
    /// The place this card opens its file in (the FERB window's page; nil, the chat).
    @Environment(\.fileViewerSpot) private var viewerSpot
    @State private var hovered = false

    private var kind: GivenFileKind { GivenFileKind(url) }
    private var read: GivenFileFacts.Facts? { facts.facts(url) }
    private var gone: Bool { card.unavailable || read?.missing == true }
    /// Why it can't go (FERB's `files.check`), said on itself (re.given.many).
    private var fill: Color { onBlue ? .white.opacity(0.16) : Tone.fill2 }
    private var dim: Color { onBlue ? .white.opacity(0.75) : Tone.textFaint }
    private var ink: Color { onBlue ? .white : Tone.text }
    /// In the composer a picture or a document opens above the row (re.given.open); anything else, and anything
    /// already sent, opens in FERB's viewer (a folder in Finder).
    private var opensInPlace: Bool {
        guard onRemove != nil, !gone else { return false }
        switch kind {
        case .picture, .document: return true
        case .video, .folder: return false
        }
    }
    private var selected: Bool { onRemove != nil && model.shownFile == url }
    /// In the composer every name card is one width (ComposerThingRow.nameCard); a picture keeps its square and a video
    /// its frame. Once sent, each keeps the lab's own size.
    private var nameWidth: CGFloat? {
        guard onRemove != nil else { return nil }
        return gone || !kind.isPicture ? ComposerThingRow.nameCard : nil
    }
    func open() {
        if opensInPlace { model.toggleShownFile(url) } else { card.open(url, with: model, in: viewerSpot) }
    }

    var body: some View {
        Button(action: open) { face }
            .buttonStyle(.plain)
            .help(url.lastPathComponent)
            .accessibilityLabel(opensInPlace ? "Look at \(url.lastPathComponent)" : "Open \(url.lastPathComponent)")
            .modifier(FileCardMenu(url: url, model: model, card: card))
            .overlay { if selected { Radius.shape(Radius.inner).fill(Tone.text.opacity(0.12)).allowsHitTesting(false) } }
            .animation(Motion.quick, value: selected)
            .overlay(alignment: .topTrailing) {
                if let onRemove, hovered { RemoveDisc(name: url.lastPathComponent, action: onRemove).transition(.opacity) }
            }
            .onHover { hovered = $0 }
            .animation(Motion.hover, value: hovered)
            .onAppear { GivenFileFacts.shared.load(url) }
    }

    @ViewBuilder private var face: some View {
        if gone {
            // a thing that can't be shown or can't go: its picture stepped back, its name, and why in one line
            HStack(spacing: Space.s) {
                thumb.opacity(0.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent).ink(.label, color: onBlue ? dim : Tone.textDim).lineLimit(1).truncationMode(.middle)
                    Text(FileCardState.unavailableLine).ink(.caption, color: Lamp.redSoft).lineLimit(1)
                }
            }
            .padding(.horizontal, Space.s).padding(.trailing, Space.xs)
            .frame(height: 52).frame(maxWidth: 236, alignment: .leading)
            .frame(width: nameWidth, alignment: .leading)
            .background(onBlue ? Color.white.opacity(0.1) : Tone.fill1, in: Radius.shape(Radius.inner))
        } else {
            tile
                .frame(width: nameWidth, height: 52, alignment: .leading)
                .background(fill, in: Radius.shape(Radius.inner))
                .clipShape(Radius.shape(Radius.inner))
                .overlay { if hovered && onRemove == nil { Radius.shape(Radius.inner).fill(ink.opacity(0.08)) } }
                .contentShape(Radius.shape(Radius.inner))
        }
    }

    @ViewBuilder private var tile: some View {
        switch kind {
        case .document where read?.person != nil:
            // a contact card: their initial, their name, how to reach them (re.given.kinds "Person")
            GivenKindFace(kind: read!.person!, onBlue: onBlue)
        case .picture:
            if read?.screenshot == true {
                // a screen capture is called what it is (re.given.kinds "Screenshot")
                FileThumbnail(path: url.path, size: CGSize(width: 84, height: 52), onBlue: onBlue)
                    .overlay(alignment: .bottomLeading) {
                        Text("Screenshot").ink(.micro, color: .white)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(.black.opacity(0.55), in: Capsule()).padding(4)
                    }
            } else {
                FileThumbnail(path: url.path, size: 52, onBlue: onBlue)
            }
        case .document where GivenFileKind.isAudio(url):
            // a sound: play, its waveform from the file, its length (re.given.kinds "Voice memo or audio")
            HStack(spacing: Space.s) {
                Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(ink)
                    .frame(width: 28, height: 28).background(onBlue ? Color.white.opacity(0.18) : Tone.fill2, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    if let wave = read?.wave { GivenWaveform(levels: wave, color: ink).frame(minWidth: 56, maxWidth: 104).frame(height: 15) }
                    Text(([url.deletingPathExtension().lastPathComponent] + [read?.length].compactMap { $0 }).joined(separator: " · "))
                        .ink(.caption, color: dim).monospacedDigit().lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(.horizontal, Space.s).padding(.trailing, Space.xs)
            .frame(maxWidth: 210, alignment: .leading)
        case .document where read?.header != nil:
            // a table: its header row and its size (re.given.kinds "Table or CSV")
            HStack(spacing: Space.s) {
                GivenTableGlyph(onBlue: onBlue).frame(width: 28, height: 32)
                VStack(alignment: .leading, spacing: 3) {
                    ViewThatFits(in: .horizontal) {
                        headerRow(read?.header ?? [], 4, ink)
                        headerRow(read?.header ?? [], 3, ink)
                        headerRow(read?.header ?? [], 2, ink)
                    }
                    ViewThatFits(in: .horizontal) {
                        Text("\(read?.rows ?? 0) rows × \(read?.columns ?? 0) columns").ink(.caption, color: dim).monospacedDigit().lineLimit(1)
                        Text("\(read?.rows ?? 0) rows").ink(.caption, color: dim).monospacedDigit().lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, Space.s).padding(.trailing, Space.xs)
            .frame(maxWidth: 260, alignment: .leading)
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
            case .picture, .video:
                if gone { Radius.shape(Radius.chip).fill(fill) }
                else { FileThumbnail(path: url.path, size: 34, onBlue: onBlue).clipShape(Radius.shape(Radius.chip)) }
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
/// 48 lines", the composer's one name-card width (176, the lab's); a click opens the whole text above the row to read
/// and edit (APP-1143), lit while open.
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
            .frame(width: ComposerThingRow.nameCard, height: 52, alignment: .leading)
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

/// A promised file still on its way (APP-936): already its final size and face, stepped back to 70% with its own thin
/// bar along its foot until it is whole (re.given "Still arriving", re.given.drop "Dropped"). A promise reports no
/// fraction, so the bar breathes (the kit's loading shape) instead of claiming how far it is; the ✕ stops waiting.
struct ArrivingFileTile: View {
    let file: ReceivingFile
    @ObservedObject var model: NotchModel
    @State private var hovered = false

    private var title: String { file.name ?? "Dropped file" }
    private var kind: GivenFileKind? { file.name.map { GivenFileKind(URL(fileURLWithPath: $0)) } }
    private var short: String {
        file.name.map { URL(fileURLWithPath: $0).pathExtension.uppercased() }.flatMap { $0.isEmpty ? nil : $0 } ?? "File"
    }

    var body: some View {
        face
            .frame(height: 52)
            .background(Tone.fill2, in: Radius.shape(Radius.inner))
            .clipShape(Radius.shape(Radius.inner))
            .overlay(alignment: .bottom) { ArrivingBar().padding(.horizontal, Space.s).padding(.bottom, 4) }
            .opacity(0.7)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title), arriving")
            .overlay(alignment: .topTrailing) {
                if hovered { RemoveDisc(name: title) { model.cancelReceiving(file.id) }.transition(.opacity) }
            }
            .onHover { hovered = $0 }
            .animation(Motion.hover, value: hovered)
    }

    @ViewBuilder private var face: some View {
        switch kind {
        case .picture?:
            Rectangle().fill(Tone.fill2).frame(width: 52, height: 52)
        case .video?:
            Rectangle().fill(Tone.fill2).frame(width: 84, height: 52)
        case .folder?:
            HStack(spacing: Space.s) {
                FolderGlyph().frame(width: 32, height: 26)
                lines(title, "Folder")
            }
            .padding(.horizontal, Space.s).padding(.trailing, Space.xs)
            .frame(width: ComposerThingRow.nameCard, alignment: .leading)
        default:
            HStack(spacing: Space.s) {
                PageGlyph(kind: short)
                lines(title, short)
            }
            .padding(.horizontal, Space.s)
            .frame(width: ComposerThingRow.nameCard, alignment: .leading)
        }
    }

    private func lines(_ first: String, _ second: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(first).ink(.label).lineLimit(1).truncationMode(.middle)
            Text(second).ink(.caption, .faint).lineLimit(1)
        }
    }
}

/// The thin bar on a thing that is still coming in, 2 points, breathing because nothing measures how far it is.
private struct ArrivingBar: View {
    @State private var low = false
    @Calm private var calm
    var body: some View {
        Capsule().fill(Tone.text.opacity(low && !calm ? 0.25 : 0.6))
            .frame(height: 2)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: low)
            .onAppear { low = true }
            .accessibilityHidden(true)
    }
}

/// The things waiting to go with a message, in one row that scrolls sideways (the lab's `ThingTray`). When some are out
/// of sight the row fades at its edge and says how many more there are.
struct ComposerThingRow: View {
    /// Every name card waiting here (a file, document, folder, link, long paste, kind, one arriving or one gone) is this
    /// one width, its name and line cut to fit, so no two differ; a picture stays its square, a video its frame (owner,
    /// 2026-12-05: "the same card size i said isnt done, they're all diff"). 176 is the lab's one fixed name-card
    /// width (the kit's GivenView, a long paste); its link and document cards are at most 210 and 190 and shrink to
    /// share the row.
    static let nameCard: CGFloat = 176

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
                    Group {
                        if model.heldLinks.contains(paste.id) { HeldLinkTile(paste: paste, model: model) }
                        else if let kind = GivenKind.shown(paste.text) { HeldKindTile(paste: paste, kind: kind, model: model) }
                        else { HeldPasteTile(paste: paste, model: model) }
                    }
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
    /// His links and long pastes, after his files.
    var given: [GivenItem] = []
    /// When he sent it.
    var sentAt: Date? = nil

    private var kinds: [GivenFileKind] { files.map(GivenFileKind.init) }
    /// Pictures get squares only when there are at least two; a lone picture among other things is a tile.
    private var squares: Bool { kinds.filter(\.isPicture).count >= 2 }
    private var pictures: [URL] { squares ? files.filter { GivenFileKind($0).isPicture } : [] }
    private var others: [URL] { squares ? files.filter { !GivenFileKind($0).isPicture } : files }

    /// One picture or video sent alone, with no words and no quote.
    static func alone(_ words: String, _ files: [URL], quoted: Bool, given: [GivenItem] = []) -> URL? {
        guard files.count == 1, given.isEmpty, words.isEmpty, !quoted, let only = files.first, GivenFileKind(only).isPicture else { return nil }
        return only
    }

    var body: some View {
        if let only = Self.alone(words, files, quoted: hasQuote, given: given) {
            AlonePicture(url: only, model: model)
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                quote
                if files.count + given.count >= 2 { block } else {
                    HStack(spacing: 6) {
                        ForEach(files, id: \.self) { GivenFileTile(url: $0, model: model, onBlue: true) }
                        ForEach(given, id: \.self) { SentGivenTile(item: $0, model: model, sentAt: sentAt) }
                    }
                }
                if !words.isEmpty {
                    NativeMessageText(words, size: Ink.body.size, color: .white).padding(.horizontal, 2)
                }
            }
            .padding(Space.s)
            .background(Lamp.blue, in: Radius.shape(Radius.surface))
        }
    }

    /// `width` wide, or as wide as the chat gives when that is less: a fixed width wider than a narrow chat (360) pushed
    /// the whole turn past the chat's edges, FERB's reply under it cut off on the left (the owner, 2026-12-05: "what
    /// happned with this box, why isnt it adjustign like all teh before???").
    private var block: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !pictures.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), alignment: .leading, spacing: 6) {
                    ForEach(pictures, id: \.self) { PictureSquare(url: $0, model: model) }
                }
            }
            if !others.isEmpty || !given.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), alignment: .leading, spacing: 6) {
                    ForEach(others, id: \.self) { ThingCellTile(url: $0, model: model) }
                    ForEach(given, id: \.self) { SentGivenTile(item: $0, model: model, cell: true, sentAt: sentAt) }
                }
            }
        }
        .frame(maxWidth: width, alignment: .leading)
    }
}

/// A picture or video sent alone: the picture itself, 232 × 164, with a video's play mark and length (the lab's
/// `ThingBubble.alonePicture`). A click opens it in FERB's viewer.
private struct AlonePicture: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()
    /// The place this card opens its file in (the FERB window's page; nil, the chat).
    @Environment(\.fileViewerSpot) private var viewerSpot

    var body: some View {
        Button { card.open(url, with: model, in: viewerSpot) } label: {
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
        .accessibilityLabel("Open \(url.lastPathComponent)")
        .modifier(FileCardMenu(url: url, model: model, card: card))
        .onAppear { GivenFileFacts.shared.load(url) }
    }
}

/// A picture in a sent message's grid: square, filling its cell (the lab's `PictureCell`), as wide as the cell is.
private struct PictureSquare: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()
    /// The place this card opens its file in (the FERB window's page; nil, the chat).
    @Environment(\.fileViewerSpot) private var viewerSpot

    var body: some View {
        Button { card.open(url, with: model, in: viewerSpot) } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { GeometryReader { FileThumbnail(path: url.path, size: $0.size.width, onBlue: true) } }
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
        .accessibilityLabel("Open \(url.lastPathComponent)")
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
    /// The place this card opens its file in (the FERB window's page; nil, the chat).
    @Environment(\.fileViewerSpot) private var viewerSpot

    var body: some View {
        Button { card.open(url, with: model, in: viewerSpot) } label: {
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
        .accessibilityLabel("Open \(url.lastPathComponent)")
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

// MARK: - Links he pasted (re.given.paste, re.given.sent)

/// A link's face, 200 wide (the lab's `MoreFace.link`): while FERB reads the page a grey square where the icon will be
/// and a grey bar where the name will be, the site under them; then the site's icon and the page's name fade in; a
/// link FERB didn't open (GATE-645: every pasted link now) shows the site's own icon and name, the address under it.
struct LinkFace: View {
    let url: String
    var onBlue = false
    /// 200, the lab's; in the composer its one name-card width.
    var width: CGFloat = 200
    @ObservedObject private var pages = GivenLinkPages.shared

    private var page: GivenLinkPages.Page { pages.page(url) }
    private var ink: Color { onBlue ? .white : Tone.text }
    private var dim: Color { onBlue ? .white.opacity(0.75) : Tone.textFaint }

    var body: some View {
        let phase = page.phase
        HStack(spacing: Space.s) {
            ZStack {
                switch phase {
                case .reading: Skeleton(width: 28, height: 28, radius: 7).transition(.swap)
                case .read: Favicon(page.site, size: 28).transition(.swap)
                case .unread: Favicon(page.site, size: 28).transition(.swap)
                }
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                ZStack(alignment: .leading) {
                    switch phase {
                    case .reading: Skeleton(width: 118, height: 9).padding(.vertical, 3).transition(.swap)
                    case .read: Text(page.title ?? page.site).ink(.label, color: ink).lineLimit(1).transition(.swap)
                    case .unread: Text(page.site).ink(.label, color: ink).lineLimit(1).transition(.swap)
                    }
                }
                .frame(height: 15, alignment: .leading)
                ZStack(alignment: .leading) {
                    Text(phase == .unread ? GivenLink.shortAddress(url) : page.site).ink(.caption, color: dim).lineLimit(1)
                        .truncationMode(.middle).id(phase == .unread).transition(.swap)
                }
            }
        }
        .padding(.horizontal, Space.s)
        .frame(width: width, alignment: .leading)
        .animation(Motion.quick, value: phase)
        .accessibilityElement(children: .combine)
    }
}

/// A link waiting in the composer: its face on the composer's light; a click opens the page above the row (re.given.open
/// "A link"), the ✕ on hover takes it away.
struct HeldLinkTile: View {
    let paste: HeldPaste
    @ObservedObject var model: NotchModel
    @State private var hovered = false

    var body: some View {
        Button { model.toggleShownPaste(paste.id) } label: {
            LinkFace(url: paste.text, width: ComposerThingRow.nameCard)
                .frame(height: 52)
                .background(Tone.fill2, in: Radius.shape(Radius.inner))
                .overlay {
                    if model.shownPaste == paste.id { Radius.shape(Radius.inner).fill(Tone.text.opacity(0.12)) }
                }
                .clipShape(Radius.shape(Radius.inner))
                .contentShape(Radius.shape(Radius.inner))
        }
        .buttonStyle(.plain)
        .help(paste.text)
        .overlay(alignment: .topTrailing) {
            if hovered { RemoveDisc(name: "the link") { model.removeHeldPaste(paste.id) }.transition(.opacity) }
        }
        .onHover { hovered = $0 }
        .animation(Motion.hover, value: hovered)
        .animation(Motion.quick, value: model.shownPaste == paste.id)
    }
}

/// A link or a long paste in his sent message, on his blue: the link opens its page in the browser (APP-589's safe
/// links only); the paste is its first words and "Pasted text · 48 lines" (the lab's `ThingCell`).
struct SentGivenTile: View {
    let item: GivenItem
    @ObservedObject var model: NotchModel
    /// In a block's cell: as wide as the cell.
    var cell = false
    /// When the message was sent (a date read from words reads right only on that day).
    var sentAt: Date? = nil

    var body: some View {
        switch item {
        case .link(let address):
            Button { if let url = GivenLink.address(address) { model.openURL(url) } } label: {
                LinkFace(url: address, onBlue: true)
                    .frame(maxWidth: cell ? .infinity : nil, alignment: .leading)
                    .frame(height: 52)
                    .background(.white.opacity(0.16), in: Radius.shape(Radius.inner))
                    .clipShape(Radius.shape(Radius.inner))
                    .contentShape(Radius.shape(Radius.inner))
            }
            .buttonStyle(.plain)
            .help(address)
            .pointingHand("link")
        case .paste(let text) where GivenKind.shown(text, sentAt: sentAt) != nil:
            // words he gave as a thing that wholly are a place, a time, a number…: that kind, on his blue
            GivenKindFace(kind: GivenKind.shown(text, sentAt: sentAt)!, onBlue: true, text: text)
                .frame(maxWidth: cell ? .infinity : nil, alignment: .leading)
                .frame(height: 52)
                .background(.white.opacity(0.16), in: Radius.shape(Radius.inner))
                .clipShape(Radius.shape(Radius.inner))
                .help(text)
                .accessibilityElement(children: .combine)
        case .paste(let text):
            VStack(alignment: .leading, spacing: 3) {
                Text(HeldPaste.firstWords(text)).ink(.caption, color: .white).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Pasted text · \(HeldPaste(id: UUID(), text: text, location: 0).size)").ink(.micro, color: .white.opacity(0.75))
                    .lineLimit(1)
            }
            .padding(.horizontal, Space.s)
            .frame(width: cell ? nil : 176, alignment: .leading)
            .frame(maxWidth: cell ? .infinity : nil, alignment: .leading)
            .frame(height: 52)
            .background(.white.opacity(0.16), in: Radius.shape(Radius.inner))
            .accessibilityElement(children: .combine)
        }
    }
}

extension HeldPaste {
    /// The first line with words in it, as the tile shows it.
    static func firstWords(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
    }
}

// MARK: - Looking before sending (re.given.open)

/// The head of a thing opened above the row: what it is, and the way back.
struct LookHead: View {
    let title: String
    let detail: String
    let done: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(title).ink(.strong).lineLimit(1).truncationMode(.middle)
            Text(detail).ink(.caption, .faint).lineLimit(1)
            Spacer(minLength: Space.s)
            Button("Done", action: done).buttonStyle(.ferb(.quiet, compact: true))
        }
    }
}

/// A link's page above the row: the page's own picture, its icon and name, a summary, from FERB's reading of it.
struct LinkLookView: View {
    let paste: HeldPaste
    @ObservedObject var model: NotchModel
    @ObservedObject private var pages = GivenLinkPages.shared

    var body: some View {
        let page = pages.page(paste.text)
        VStack(alignment: .leading, spacing: Space.s) {
            LookHead(title: page.title ?? page.site, detail: page.site) { model.closeShownPaste() }
            VStack(alignment: .leading, spacing: 0) {
                if page.phase != .unread {
                    Group {
                        if let picture = page.picture {
                            Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Rectangle().fill(Tone.fill2)
                        }
                    }
                    .frame(height: 132).frame(maxWidth: .infinity).clipped()
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Favicon(page.site, size: 14)
                        Text(page.title ?? page.site).ink(.strong).lineLimit(1)
                    }
                    // a link FERB didn't open (GATE-645): the whole address, to read and copy
                    Text(page.summary ?? (page.phase == .unread ? paste.text : " ")).ink(.note, .dim)
                        .lineLimit(page.phase == .unread ? 3 : 2).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.black.opacity(0.28))
            .clipShape(Radius.shape(Radius.inner))
        }
        .padding(.top, 6)
        .padding(.horizontal, Space.s)
        .frame(height: NotchModel.linkLookHeight, alignment: .top)
    }
}

/// A picture large, or a document's first pages, above the row.
struct FileLookView: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @State private var pixels: String?
    @ObservedObject private var facts = GivenFileFacts.shared

    private var size: String? { GivenFileFacts.size(url) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if GivenFileKind(url) == .picture {
                LookHead(title: url.lastPathComponent, detail: [pixels, size].compactMap { $0 }.joined(separator: " · ")) {
                    model.closeShownPaste()
                }
                FileThumbnail(path: url.path, size: CGSize(width: 520, height: 230))
                    .frame(height: 230).frame(maxWidth: .infinity)
                    .clipShape(Radius.shape(Radius.inner))
            } else {
                LookHead(title: url.lastPathComponent, detail: documentDetail) { model.closeShownPaste() }
                HStack(spacing: Space.m) {
                    PageThumbnail(url: url, page: 0).frame(width: 150, height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    if pageCount > 1 {
                        PageThumbnail(url: url, page: 1).frame(width: 150, height: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .opacity(0.55)
                    }
                }
                .padding(.vertical, Space.m)
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.28), in: Radius.shape(Radius.inner))
            }
        }
        .padding(.top, 6)
        .padding(.horizontal, Space.s)
        .frame(height: GivenFileKind(url) == .picture ? NotchModel.pictureLookHeight : NotchModel.documentLookHeight,
               alignment: .top)
        .task(id: url) {
            if let rep = NSImageRep(contentsOf: url), rep.pixelsWide > 0 { pixels = "\(rep.pixelsWide) × \(rep.pixelsHigh)" }
        }
    }

    private var pageCount: Int { url.pathExtension.lowercased() == "pdf" ? (PDFDocument(url: url)?.pageCount ?? 1) : 1 }

    /// "Page 1 of 12 · 2.1 MB".
    private var documentDetail: String {
        let pages = pageCount
        return [pages > 1 ? "Page 1 of \(pages)" : nil, size].compactMap { $0 }.joined(separator: " · ")
    }
}

/// One page of a document as a picture: a PDF's page drawn by PDFKit, anything else Quick Look's thumbnail of it.
private struct PageThumbnail: View {
    let url: URL
    let page: Int
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { Rectangle().fill(.white.opacity(0.9)) }
        }
        .task(id: "\(url.path)#\(page)") {
            if url.pathExtension.lowercased() == "pdf", let doc = PDFDocument(url: url), let at = doc.page(at: page) {
                image = at.thumbnail(of: CGSize(width: 300, height: 400), for: .mediaBox)
                return
            }
            guard page == 0 else { return }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 300, height: 400), scale: 2,
                                                       representationTypes: .thumbnail)
            image = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request))?.nsImage
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The drop place (re.given.drop)

/// The place the closed notch grows under the camera when a drag starts anywhere (the lab's `DropWell`): what is
/// carried, then “Drop here”; over it, his blue and “Let go to drop” (owner, 2026-12-05: "drop the line 'to give ferb x
/// things' - its jsut wierd af. jsut keep texts normla for a drop box."); while FERB listens, red and “FERB is
/// listening. Drop these again when it’s done.”
struct DropWellView: View {
    @ObservedObject var model: NotchModel

    enum Well { case waiting, over, refused }

    private var well: Well {
        if model.session.phase == .listening { return .refused }
        return model.isDropTarget ? .over : .waiting
    }
    private var count: Int { model.dropWell?.count ?? 0 }

    var body: some View {
        VStack(spacing: Space.s) {
            HStack(spacing: -8) {
                ForEach(Array(thumbs.enumerated()), id: \.offset) { index, url in
                    DropThumb(url: url)
                        .rotationEffect(.degrees(Double(index - (thumbs.count - 1) / 2) * 6))
                }
            }
            .opacity(well == .refused ? 0.5 : 1)
            ZStack {
                switch well {
                case .waiting: Text("Drop here").ink(.strong, .dim).transition(.swap)
                case .over: Text("Let go to drop").ink(.strong).transition(.swap)
                case .refused:
                    Text("FERB is listening. Drop these again when it’s done.").ink(.note, color: Lamp.redSoft).transition(.swap)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 96)
        .background(fill, in: Radius.shape(Radius.surface))
        .padding(.horizontal, Space.l)           // the lab's Peek: 16 at each side of the 360
        .padding(.top, Space.s)
        .animation(Motion.quick, value: well)
        .accessibilityElement(children: .combine)
    }

    /// Up to three of what is carried: the files' own small pictures, else a plain tile per thing.
    private var thumbs: [URL?] {
        let files = model.dropWell?.files ?? []
        let shown = min(3, max(count, files.count))
        return (0..<shown).map { $0 < files.count ? files[$0] : nil }
    }

    private var fill: Color {
        switch well {
        case .waiting: return Tone.fill1
        case .over: return Lamp.blue.opacity(0.32)
        case .refused: return Lamp.red.opacity(0.17)
        }
    }
}

/// One carried thing at 30 points: a picture its picture, a folder its folder, anything else a page with its kind.
private struct DropThumb: View {
    let url: URL?
    var body: some View {
        Group {
            switch url.map(GivenFileKind.init) {
            case .picture?, .video?: FileThumbnail(path: url!.path, size: 30)
            case .folder?: FolderGlyph().frame(width: 27, height: 22).frame(width: 30, height: 30)
            case .document(let short)?: PageGlyph(kind: short).scaleEffect(0.8).frame(width: 30, height: 30)
            case nil: Radius.shape(Radius.chip).fill(Tone.fill2)
            }
        }
        .frame(width: 30, height: 30)
        .background(Tone.ink3, in: Radius.shape(Radius.chip))
        .clipShape(Radius.shape(Radius.chip))
    }
}

/// A table's first cells, split by thin rules, as many as fit.
private func headerRow(_ header: [String], _ count: Int, _ ink: Color) -> some View {
    HStack(spacing: 5) {
        ForEach(Array(header.prefix(count).enumerated()), id: \.offset) { index, cell in
            if index > 0 { Rectangle().fill(ink.opacity(0.35)).frame(width: 1, height: 11) }
            Text(cell).ink(.label, color: ink).lineLimit(1).fixedSize()
        }
    }
}

/// The lab's `TableGlyph`: a small grid, its header row bright.
struct GivenTableGlyph: View {
    var onBlue = false
    var body: some View {
        let ink: Color = onBlue ? .white : Tone.text
        VStack(spacing: 1.5) {
            ForEach(0..<5, id: \.self) { row in
                HStack(spacing: 1.5) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ink.opacity(row == 0 ? 0.85 : 0.3))
                    }
                }
            }
        }
        .padding(3)
        .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// A sound's waveform as the lab draws it (`Waveform`), from the file's own levels.
struct GivenWaveform: View {
    let levels: [Double]
    var color: Color = Tone.text
    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 1.5) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    Capsule().fill(color.opacity(0.55)).frame(height: max(2, geo.size.height * (0.2 + 0.8 * level)))
                }
            }
            .frame(height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}
