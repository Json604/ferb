import AppKit
import FerbKit
import NotchCore
import SwiftUI

// Files FERB made or moved, answers shown whole (a table, a list), and pictures (APP-1192, the redesign's
// re.thing.files, .answers, .pictures and re.given.answers). A file's first verb is Open, in FERB's own viewer (owner,
// 2026-12-05), and Show in Finder its second (the lab over APP-1222); a file moved since says so at once with Find it. The context menu and the drag-out stay
// every file's own (APP-573, FileCardMenu).

// MARK: - Files

/// What a file on this Mac says under its name: its pages for a document ("2 pages"), else its size.
@MainActor
private func fileLength(_ url: URL, facts: GivenFileFacts) -> String? {
    facts.facts(url)?.detail?.components(separatedBy: " · ").first
}

/// Finds a file FERB made by its name after it was moved (Spotlight's index, on this Mac only) and shows it in Finder.
@MainActor
final class FileFinder: ObservableObject {
    @Published private(set) var notFound = false
    @Published private(set) var looking = false

    func find(_ name: String, model: NotchModel) {
        looking = true
        Task.detached(priority: .userInitiated) {
            let found = Self.search(name)
            await MainActor.run {
                self.looking = false
                if let found { self.notFound = !model.revealFile(found) } else { self.notFound = true }
            }
        }
    }

    nonisolated static func search(_ name: String) -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-onlyin", FileManager.default.homeDirectoryForCurrentUser.path, "-name", name]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            .first { $0.lastPathComponent == name && FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// A file FERB made, in a request's slip: its first page, its name, the folder it is in and how long it is, with Open
/// and Show in Finder. A picture is the picture across the slip; a video its poster with its length and Play.
struct FileThing: View {
    let url: URL
    @ObservedObject var model: NotchModel
    /// A file FERB made in this request can be taken back whole (e1 5: to the Trash, and back).
    var undo: ResultThingFacts.Undo? = nil
    @ObservedObject private var undos = ResultUndo.shared
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()
    /// The place this card opens its file in (the FERB window's page; nil, the chat).
    @Environment(\.fileViewerSpot) private var viewerSpot
    @StateObject private var finder = FileFinder()
    @Environment(\.cardsLive) private var live

    /// Moved or deleted since FERB made it (never when his own Undo took it to the Trash).
    private var gone: Bool { (card.unavailable || facts.facts(url)?.missing == true) && !takenBack }
    private var takenBack: Bool {
        if case .undone = undos.phase(undo) { return true }
        return false
    }
    private var kind: GivenFileKind { GivenFileKind(url) }

    var body: some View {
        Group {
            if !gone, kind.isPicture {
                VStack(alignment: .leading, spacing: Space.m) {
                    BigPicture(path: url.path, height: kind == .video ? 186 : 196,
                               length: kind == .video ? facts.facts(url)?.length : nil, video: kind == .video)
                        .onTapGesture { open() }
                    ThingRow(url.lastPathComponent, line: pictureLine) { EmptyView() } verbs: {
                        if kind == .video {
                            Verb("Play") { open() }
                        } else {
                            Verb("Show in Finder", .quiet) { card.reveal(url, with: model) }
                            Verb("Open") { open() }
                        }
                    }
                }
            } else {
                ThingRow(url.lastPathComponent, line: (gone ? "No longer i" : "I") + ThingWords.folder(of: url).dropFirst(),
                         foot: gone ? (finder.notFound ? "FERB couldn’t find it on this Mac." : "It was moved or renamed after FERB made it")
                            : fileLength(url, facts: facts),
                         undo: gone || !live ? nil : undos.phase(undo),
                         onUndo: { if let id = undo?.id { undos.undo(id, model: model) } },
                         onPutBack: { if let id = undo?.id { undos.putBack(id, model: model) } }, oneLine: true) {
                    visual.opacity(gone ? 0.5 : 1)
                } verbs: {
                    if gone {
                        if live && !finder.notFound {
                            ActionButton("Find it", phase: finder.looking ? .working("Finding it") : .idle, compact: true) {
                                finder.find(url.lastPathComponent, model: model)
                            }
                        }
                    } else {
                        Verb("Open") { open() }
                        // with Undo beside them three verbs leave the name no room: Show in Finder stays in its menu
                        if undo == nil || !live { Verb("Show in Finder", .quiet) { card.reveal(url, with: model) } }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .modifier(FileCardMenu(url: url, model: model, card: card))
        .onAppear { GivenFileFacts.shared.load(url) }
    }

    @ViewBuilder private var visual: some View {
        switch kind {
        case .folder: FolderGlyph().frame(width: 34, height: 28).frame(width: ThingSlot.side, height: ThingSlot.side)
        case .document(let short): PageBlock(label: short == "File" ? nil : short, path: gone ? nil : url.path)
        default: PageBlock(path: nil)
        }
    }

    private var pictureLine: String {
        let place = String(ThingWords.folder(of: url).dropFirst(3))
        if kind == .video, let length = facts.facts(url)?.length { return length + " · " + place }
        return place
    }

    func open() { card.open(url, with: model, in: viewerSpot) }
}

/// Several files FERB made: one thing, their pages fanned, how many and the folder, then each file by name and length,
/// each a row that opens.
struct FilesThing: View {
    let urls: [URL]
    @ObservedObject var model: NotchModel
    @ObservedObject private var facts = GivenFileFacts.shared

    private var folder: URL? {
        let folders = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
        return folders.count == 1 ? folders.first : nil
    }

    private var label: String? {
        let kinds = Set(urls.map { $0.pathExtension.uppercased() })
        return kinds.count == 1 ? kinds.first.flatMap { $0.isEmpty ? nil : $0 } : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ThingRow("\(urls.count) files", line: folder.map { "In " + ThingWords.place($0) }, oneLine: true) {
                PagesBlock(label: label, paths: urls.prefix(3).map(\.path))
            } verbs: {
                if let folder { Verb("Open folder") { model.onOpenDocument?(folder) } }
            }
            VStack(spacing: 0) {
                ForEach(urls, id: \.self) { url in FileLine(url: url, model: model) }
            }
            .padding(.horizontal, -Space.s)
        }
        .onAppear { urls.forEach { GivenFileFacts.shared.load($0) } }
    }
}

/// One file in a list of several: a small page, its name cut in the middle, its length; a click opens it.
private struct FileLine: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()
    /// The place this card opens its file in (the FERB window's page; nil, the chat).
    @Environment(\.fileViewerSpot) private var viewerSpot

    var body: some View {
        // the click is the row's own button's: a tap put around Hoverable never got it, so a click opened nothing
        Hoverable(radius: Radius.chip, rest: .clear, action: { card.open(url, with: model, in: viewerSpot) }) { _ in
            HStack(spacing: Space.s) {
                Paper(label: nil, width: 13)
                Text(url.lastPathComponent).ink(.note).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Space.s)
                if facts.facts(url)?.missing == true || card.unavailable {
                    Text(FileCardState.unavailableLine).ink(.caption, .faint).lineLimit(1)
                } else if let length = fileLength(url, facts: facts) {
                    Text(length).ink(.caption, .faint)
                }
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, 5)
        }
        .modifier(FileCardMenu(url: url, model: model, card: card))
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Open \(url.lastPathComponent)")
    }
}

/// A file inside FERB's answer (out of a slip, re.given.answers "A file"): its first page, its name, its length and
/// size, Open and Show in Finder.
struct AnswerFile: View {
    let url: URL
    @ObservedObject var model: NotchModel
    @ObservedObject private var facts = GivenFileFacts.shared
    @StateObject private var card = FileCardState()
    /// The place this card opens its file in (the FERB window's page; nil, the chat).
    @Environment(\.fileViewerSpot) private var viewerSpot

    func open() { card.open(url, with: model, in: viewerSpot) }

    var body: some View {
        let gone = card.unavailable || facts.facts(url)?.missing == true
        HStack(alignment: .top, spacing: Space.m) {
            ZStack {
                Color.white
                if !gone { FileThumbnail(path: url.path, size: CGSize(width: 66, height: 88)) }
            }
            .frame(width: 66, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .opacity(gone ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).ink(.strong).lineLimit(1).truncationMode(.middle)
                Text(gone ? FileCardState.unavailableLine : facts.facts(url)?.detail ?? "").ink(.caption, .faint)
                Spacer(minLength: Space.s)
                if !gone {
                    HStack(spacing: 6) {
                        Button("Open", action: open).buttonStyle(.ferb(.regular, compact: true))
                        Button("Show in Finder") { card.reveal(url, with: model) }.buttonStyle(.ferb(.quiet, compact: true))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: 88)
        .padding(Space.s)
        .background(Tone.fill1, in: Radius.shape(Radius.inner))
        .modifier(FileCardMenu(url: url, model: model, card: card))
        .onAppear { GivenFileFacts.shared.load(url) }
    }
}

/// Files moved or tidied: how many and where they went, See the list, the list folder by folder, and Undo (FERB keeps
/// where everything was).
struct MovesThing: View {
    let card: ResultCard
    var model: NotchModel?
    @State private var open = false
    @Environment(\.cardsLive) private var live
    @Environment(\.finishStopped) private var finish
    @ObservedObject private var undos = ResultUndo.shared

    /// Fewer moved than there were (a stop part-way): the rest are where they were.
    static func partly(_ card: ResultCard) -> Bool {
        guard card.type == "moves" else { return false }
        let count = card.count ?? (card.facts.folders ?? []).reduce(0) { $0 + $1.count }
        return (card.facts.moved ?? count) < count
    }

    var body: some View {
        let facts = card.facts, folders = facts.folders ?? []
        let count = card.count ?? folders.reduce(0) { $0 + $1.count }
        let moved = facts.moved ?? count
        let partly = moved < count
        let into = folders.count == 1 ? "1 folder" : "\(folders.count) folders"
        let from = facts.from ?? "Files"
        let undo = live && model != nil ? undos.phase(facts.undo) : nil
        VStack(alignment: .leading, spacing: Space.s) {
            ThingRow(from + (partly ? ", partly tidied" : ", tidied"),
                     line: partly ? "\(moved) of \(count) files into \(into)" : "\(count) files into \(into)",
                     foot: open ? nil : partly ? "The other \(count - moved) are where they were" : summary(folders),
                     undo: undo,
                     onUndo: { if let model, let id = facts.undo?.id { undos.undo(id, model: model) } },
                     onPutBack: { if let model, let id = facts.undo?.id { undos.putBack(id, model: model) } }) {
                CountBlock(String(moved), "FILES")
            } verbs: {
                // re.thing.failed "Stopped by you": the way to finish what the stop left, on the thing itself
                if partly, live, let finish { Verb("Finish it") { finish() } }
                if !folders.isEmpty {
                    Verb(open ? "Hide the list" : "See the list", open ? .quiet : .regular) {
                        withAnimation(Motion.move) { open.toggle() }
                    }
                }
            }
            if open {
                Divided {
                    ForEach(Array(folders.enumerated()), id: \.offset) { _, folder in
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(folder.name).ink(.strong)
                                Text(some(folder)).ink(.caption, .faint).lineLimit(1)
                            }
                            Spacer(minLength: Space.s)
                            Text("\(folder.count)").ink(.note, .dim).monospacedDigit()
                        }
                        .padding(.vertical, Space.s)
                        .contentShape(Rectangle())
                        .onTapGesture { if let path = folder.path { model?.onOpenDocument?(URL(fileURLWithPath: path)) } }
                    }
                }
                .padding(.horizontal, Space.m)
                .background(Tone.fill1, in: Radius.shape(Radius.inner))
                .transition(.arrive)
            }
        }
    }

    /// "Pictures 14 · Documents 11 · 3 more folders".
    private func summary(_ folders: [ResultThingFacts.Folder]) -> String? {
        guard !folders.isEmpty else { return nil }
        let shown = folders.prefix(2).map { "\($0.name) \($0.count)" }
        let rest = folders.count - shown.count
        return (shown + (rest > 0 ? [rest == 1 ? "1 more folder" : "\(rest) more folders"] : [])).joined(separator: " · ")
    }

    /// "IMG_2041.jpeg, Lantern menu.png and 12 more", or all of them when there are few.
    private func some(_ folder: ResultThingFacts.Folder) -> String {
        let names = folder.names.prefix(2)
        let rest = folder.count - names.count
        if rest <= 0 || folder.names.count >= folder.count { return folder.names.joined(separator: ", ") }
        return names.joined(separator: ", ") + " and \(rest) more"
    }
}

// MARK: - Answers shown whole

/// The answer's own table, for a comparison card to draw as the lab's Comparison (e1 10: the table stays the answer's
/// Markdown; the card says which column FERB picked and why).
struct AnswerTable: Equatable {
    var columns: [String]
    var rows: [(label: String, values: [String])]

    static func == (a: AnswerTable, b: AnswerTable) -> Bool {
        a.columns == b.columns && a.rows.map(\.label) == b.rows.map(\.label) && a.rows.map(\.values) == b.rows.map(\.values)
    }

    /// The first table in the words: its first column the rows' names, the others the things compared.
    static func first(in text: String) -> AnswerTable? {
        for block in MarkdownDocument(text).blocks {
            if case .table(let headers, let rows, _) = block, headers.count >= 2 {
                return AnswerTable(columns: Array(headers.dropFirst()),
                                   rows: rows.map { ($0.first ?? "", Array($0.dropFirst())) })
            }
        }
        return nil
    }

    /// The words without their first table (it is drawn as the comparison instead).
    static func removingFirst(from text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        let isRow: (String) -> Bool = { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }
        guard let start = lines.indices.first(where: { index in
            isRow(lines[index]) && index + 1 < lines.count && isRow(lines[index + 1])
                && lines[index + 1].contains("-")
        }) else { return text }
        var end = start
        while end < lines.count && isRow(lines[end]) { end += 1 }
        lines.removeSubrange(start..<end)
        return lines.joined(separator: "\n").replacingOccurrences(of: "\n\n\n", with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct RequestNameKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// The name of the request a result belongs to (a gallery's title).
    var requestName: String? {
        get { self[RequestNameKey.self] }
        set { self[RequestNameKey.self] = newValue }
    }
}

private struct AnswerTableKey: EnvironmentKey { static let defaultValue: AnswerTable? = nil }
extension EnvironmentValues {
    /// The turn's answer's table, for its comparison card.
    var answerTable: AnswerTable? {
        get { self[AnswerTableKey.self] }
        set { self[AnswerTableKey.self] = newValue }
    }
}

/// A comparison as a table with FERB's pick lit, the reason in a sentence under it, Copy and Open as a sheet.
struct ComparisonThing: View {
    let card: ResultCard
    var model: NotchModel?
    @Environment(\.cardsLive) private var live
    @Environment(\.answerTable) private var answerTable

    /// The card's own table when it has one, else the answer's.
    private var table: AnswerTable? {
        if let columns = card.facts.columns, let rows = card.facts.rows {
            return AnswerTable(columns: columns, rows: rows.map { ($0.label, $0.values) })
        }
        return answerTable
    }

    private var pick: Int? {
        if let pick = card.facts.pick { return pick }
        guard let name = card.facts.pickName?.lowercased() else { return nil }
        return table?.columns.firstIndex { $0.lowercased() == name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let table { Comparison(columns: table.columns, rows: table.rows.map { ($0.label, $0.values) }, pick: pick) }
            if let reason = card.facts.reason {
                Text(reason).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
            }
            if live, let model, table != nil {
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Verb("Copy", .quiet) { model.copyText(text(separator: "\t")) }
                    Verb("Open as a sheet") { openSheet(model) }
                }
            }
        }
    }

    private func text(separator: String) -> String {
        guard let table else { return "" }
        func cell(_ text: String) -> String {
            separator == "," && (text.contains(",") || text.contains("\"")) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
        }
        let head = ([""] + table.columns).map(cell).joined(separator: separator)
        let rows = table.rows.map { ([$0.label] + $0.values).map(cell).joined(separator: separator) }
        return ([head] + rows).joined(separator: "\n")
    }

    /// The table as a .csv in a folder of FERB's own under the temporary folder, opened in the Mac's app for sheets.
    private func openSheet(_ model: NotchModel) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FERB sheets", isDirectory: true)
        let name = (card.title ?? "Comparison").replacingOccurrences(of: "/", with: "-")
        let file = folder.appendingPathComponent(name + ".csv")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text(separator: ",").write(to: file, atomically: true, encoding: .utf8)
            model.onOpenDocument?(file)
        } catch {
            model.showProblem(error, otherwise: "FERB couldn’t make the sheet.")
        }
    }
}

/// A list FERB wrote: numbered rows with hairlines and Copy. The lab's Add to Reminders waits on the owner (e1 10:
/// writing into Apple's Reminders is a new permission and a new path out of FERB).
struct ListThing: View {
    let card: ResultCard
    var model: NotchModel?
    @Environment(\.cardsLive) private var live

    var body: some View {
        let items = card.facts.items ?? []
        VStack(alignment: .leading, spacing: Space.s) {
            ThingList(items: items)
            if live, let model {
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Verb("Copy", .quiet) {
                        model.copyText(items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
                    }
                }
            }
        }
    }
}

// MARK: - Pictures

/// The pictures FERB showed him in a reply (e2 §1, `owner.show_image`): a `picture` card names one by `id`; the daemon
/// holds its bytes in memory and hands them to this app (`pictures.get`). Each is kept in this app's own temporary
/// folder, emptied when the app first needs it, so the views that draw a file (and Open, Save) draw it too. A picture
/// of a file on this Mac is that file. While it comes it is its shape; one FERB no longer holds (`{}`: the daemon
/// restarted) says so, as a file that's gone does (re.notch.trouble).
///
/// ORCH-832: a shown picture is one-time unless he asked to keep it: the daemon's answer says which (`kept`, live: a
/// Keep tapped since the card was stored counts). A one-time one carries a small "One-time" mark with Keep
/// (`pictures.keep`); once kept the mark goes and it shows as any picture. A one-time one that's gone says so.
@MainActor
final class ShownPictures: ObservableObject {
    static let shared = ShownPictures()
    @Published private(set) var paths: [String: String] = [:]
    /// Pictures FERB no longer holds.
    @Published private(set) var gone: Set<String> = []
    /// ORCH-832: the pictures FERB holds only for now (the daemon said `kept` false), until he keeps them.
    @Published private(set) var oneTime: Set<String> = []
    /// Keeps on their way to the daemon.
    @Published private(set) var keeping: Set<String> = []
    /// The daemon's `pictures.get`; nil (a test, the lab) asks nothing.
    var fetch: ((String) async -> [String: Any]?)?
    /// The daemon's `pictures.keep`: true kept, false FERB no longer has it, nil the daemon couldn't be asked.
    var keepCall: ((String) async -> Bool?)?
    private var asked: Set<String> = []

    private lazy var folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FERB pictures", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return folder
    }()

    /// Where the card's picture is now; nil while it comes (or when FERB no longer holds it).
    func path(_ card: ResultCard) -> String? {
        if card.type != "picture" { return card.path }
        if card.facts.from == "file", let path = card.path, FileManager.default.fileExists(atPath: path) { return path }
        return card.id.flatMap { paths[$0] }
    }

    func load(_ card: ResultCard) {
        guard card.type == "picture", path(card) == nil, let id = card.id, !id.isEmpty, !asked.contains(id),
              let fetch else { return }
        asked.insert(id)
        Task {
            guard let reply = await fetch(id) else { asked.remove(id); return }     // not reached: asked again later
            guard let image = reply["image"] as? String, let data = Data(base64Encoded: image) else {
                gone.insert(id)
                return
            }
            let name = String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
            let url = folder.appendingPathComponent(name + (reply["mime"] as? String == "image/png" ? ".png" : ".jpg"))
            guard (try? data.write(to: url, options: .atomic)) != nil else { return }
            if reply["kept"] as? Bool != true { oneTime.insert(id) }
            paths[id] = url.path
        }
    }

    /// For the shots: a picture as if FERB had handed it over, one-time or kept.
    func set(_ id: String, path: String, oneTime once: Bool = false) {
        paths[id] = path
        if once { oneTime.insert(id) } else { oneTime.remove(id) }
    }
    /// For the shots: a picture FERB no longer holds.
    func setGone(_ id: String) { gone.insert(id) }

    func isGone(_ card: ResultCard) -> Bool { card.type == "picture" && path(card) == nil && card.id.map(gone.contains) == true }

    /// ORCH-832: whether the card's picture is one FERB holds only for now.
    func isOneTime(_ card: ResultCard) -> Bool { card.type == "picture" && card.id.map(oneTime.contains) == true }

    /// His Keep (ORCH-832): stored on the Mac with its chat. Kept, the mark goes; FERB no longer having it, the
    /// picture is gone; the daemon not answering, Keep is there again.
    func keep(_ ids: [String]) {
        let ids = ids.filter { oneTime.contains($0) && !keeping.contains($0) }
        guard !ids.isEmpty, let keepCall else { return }
        keeping.formUnion(ids)
        Task {
            for id in ids {
                let kept = await keepCall(id)
                keeping.remove(id)
                switch kept {
                case true?: oneTime.remove(id)
                case false?: oneTime.remove(id); paths[id] = nil; gone.insert(id)
                case nil: break
                }
            }
        }
    }

    /// `pictures.keep` (ORCH-832) over `rpc`: true kept, false refused (FERB no longer has it), nil not answered.
    static func keep(_ id: String, rpc: any DaemonRPCTransport) async -> Bool? {
        do {
            return try await rpc.call("pictures.keep", params: ["id": id])["kept"] as? Bool ?? false
        } catch DaemonRPCError.remote(_, _) {
            return false
        } catch {
            return nil
        }
    }

    /// ORCH-832: every shown picture that's gone is a one-time one (a kept one stays with its chat).
    static let goneLine = "This one-time picture is gone."
    static let oneTimeLine = "One-time"
    static let keepLabel = "Keep"
    static let keepingLabel = "Keeping…"
}

/// ORCH-832: a one-time picture's mark: "One-time" and Keep, quiet, under the picture (and Keeping… while it goes).
struct OneTimeMark: View {
    let keeping: Bool
    let keep: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "1.circle").font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.textFaint)
                .accessibilityHidden(true)
            Text(ShownPictures.oneTimeLine).ink(.caption, .faint)
            Spacer(minLength: 0)
            Button(keeping ? ShownPictures.keepingLabel : ShownPictures.keepLabel, action: keep)
                .buttonStyle(.ferb(.quiet, compact: true))
                .disabled(keeping)
                .help("Keep this picture with the chat")
        }
        .accessibilityElement(children: .contain)
    }
}

/// When the answer is pictures FERB brought in (file cards of kind picture or video, e1 4b), the pictures: one across
/// the slip with what it is and where it came from and Save and Open; several a gallery with Open all; a video its
/// picture with the play mark and Play (re.thing.pictures). Outside a slip, inside FERB's answer, the lab's answer
/// forms (re.given.answers). FERB sends these only for what it saved for him (ORCH-807).
struct PicturesThing: View {
    let cards: [ResultCard]
    @ObservedObject var model: NotchModel
    @Environment(\.requestName) private var requestName
    @Environment(\.inSlip) private var inSlip
    @Environment(\.cardsLive) private var live
    @Environment(\.fileViewerSpot) private var viewerSpot
    @ObservedObject private var shown = ShownPictures.shared

    var body: some View {
        Group {
            if cards.count == 1, let card = cards.first {
                if let path = shown.path(card) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        one(card, path: path)
                        if shown.isOneTime(card), let id = card.id {
                            OneTimeMark(keeping: shown.keeping.contains(id)) { shown.keep([id]) }
                        }
                    }
                } else if shown.isGone(card) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        RoundedRectangle(cornerRadius: Radius.inner).fill(Tone.fill1).frame(height: 120).opacity(0.45)
                        Text(ShownPictures.goneLine).ink(.caption, .faint)
                    }
                } else {
                    PictureSkeleton()
                }
            } else {
                VStack(alignment: .leading, spacing: Space.xs) {
                    several
                    // ORCH-832: one mark for the gallery's one-time pictures; Keep keeps them all
                    let once = cards.filter(shown.isOneTime).compactMap(\.id)
                    if !once.isEmpty {
                        OneTimeMark(keeping: once.contains(where: shown.keeping.contains)) { shown.keep(once) }
                    }
                }
            }
        }
        .onAppear { cards.forEach(shown.load) }
    }

    /// Where a picture came from, as a site: a page's or the web's `site` for a picture FERB showed (e2 §1, whose
    /// `from` says the kind of source), else the brought-in file's `from`.
    private func site(_ card: ResultCard) -> String? {
        card.type == "picture" ? card.site : card.facts.from
    }

    private func isVideo(_ card: ResultCard) -> Bool {
        card.kind == "video" || GivenFileKind(URL(fileURLWithPath: card.path ?? "")) == .video
    }

    @ViewBuilder private func one(_ card: ResultCard, path: String) -> some View {
        let video = isVideo(card)
        let caption = card.type == "picture" ? card.line.flatMap { $0.isEmpty ? nil : $0 } : nil
        let name = card.title ?? card.name ?? caption ?? (card.type == "picture" ? card.site ?? card.app ?? "A picture"
                                                           : URL(fileURLWithPath: path).lastPathComponent)
        let line = card.facts.detail ?? site(card)
        if inSlip {
            VStack(alignment: .leading, spacing: Space.m) {
                BigPicture(path: path, height: video ? 186 : 196, video: video).onTapGesture { open(path) }
                ThingRow(name, line: line, oneLine: card.title == nil) { EmptyView() } verbs: {
                    if live {
                        if video {
                            Verb("Play") { open(path) }
                        } else {
                            Verb("Save", .quiet) { save(path) }
                            Verb("Open") { open(path) }
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                FileThumbnailFill(path: path, height: 168)
                    .overlay { if video { Color.black.opacity(0.2) } }
                    .overlay {
                        if video {
                            Image(systemName: "play.fill").font(.system(size: 15)).foregroundStyle(.white)
                                .frame(width: 40, height: 40).background(.black.opacity(0.45), in: Circle())
                        }
                    }
                    .clipShape(Radius.shape(Radius.inner))
                    .onTapGesture { open(path) }
                if let site = site(card) {
                    // where it came from opens on a click; a source that is no site (an app) is only its name
                    HStack {
                        SiteChip(site, title: card.title) { _ = model.openSite(site) }
                            .allowsHitTesting(VisitedSites.link(site) != nil)
                        Spacer(minLength: 0)
                    }
                } else if live, !video {
                    HStack(spacing: 6) { Button("Save") { save(path) }.buttonStyle(.ferb(.quiet, compact: true)) }
                }
            }
        }
    }

    private var several: some View {
        let paths = cards.compactMap { shown.path($0) }
        let places = Set(cards.compactMap(site)).count
        let from = places == 1 ? "1 place" : "\(places) places"
        let kind = cards.allSatisfy(isVideo) ? "videos" : cards.contains(where: isVideo) ? "pictures and videos" : "pictures"
        return VStack(alignment: .leading, spacing: Space.m) {
            Gallery(paths: paths, more: max(0, cards.count - 5), loaded: min(paths.count, 5)) { index in
                if index < paths.count { open(paths[index]) }
            }
            // the request's name over how many and from where (re.thing.pictures)
            let count = places > 0 ? "\(cards.count) \(kind) from \(from)" : "\(cards.count) \(kind)"
            ThingRow(requestName ?? count, line: requestName == nil ? nil : count) {
                EmptyView()
            } verbs: {
                if live { Verb("Open all") { openAll(paths) } }
            }
        }
    }

    private func open(_ path: String) {
        let url = URL(fileURLWithPath: path)
        model.openFile(url, in: viewerSpot)
    }

    private func openAll(_ paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let first = urls.first, let app = NSWorkspace.shared.urlForApplication(toOpen: first) else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Save: where he chooses, with the Mac's own save panel.
    private func save(_ path: String) {
        let source = URL(fileURLWithPath: path)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = source.lastPathComponent
        guard AppWindowPresentation.runModal(panel) == .OK, let target = panel.url else { return }   // on this Space (APP-796)
        do {
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: source, to: target)
        } catch {
            model.showProblem(error, otherwise: "FERB couldn’t save the picture.")
        }
    }
}

/// A file's own picture filling the width at a set height (an answer's picture, 168 high).
private struct FileThumbnailFill: View {
    let path: String
    let height: CGFloat
    var body: some View {
        GeometryReader { geo in FileThumbnail(path: path, size: CGSize(width: geo.size.width, height: height)) }
            .frame(height: height).frame(maxWidth: .infinity)
            .background(Tone.fill1)
            .clipShape(Radius.shape(Radius.inner))
    }
}
