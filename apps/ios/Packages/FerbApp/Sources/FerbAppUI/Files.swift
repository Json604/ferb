import FerbAppModel
import FerbDesign
import FerbMobile
import SwiftUI

/// MobileScreens.swift PhoneFilesPage (Android's Files.kt): search, the transfers under way (the lab's progress card),
/// the places and recent files, and sending files to the Mac; a place opens as a folder of the lab's rows. A key
/// place's entry shows its lock and asks for Face ID for that very path (PHN-121). A fetched file opens only on the
/// owner's tap: QuickLook, or the share sheet (PHN-517).
/// What the Files page shows under its search field: the places, a folder (by its depth) or a search's answer.
private struct FilesKey: Hashable {
    let id: String
    let depth: Int
    init(_ f: FilesUi) {
        if f.search != nil { id = "search"; depth = 0 }
        else if let folder = f.folder { id = folder.path; depth = 1 + folder.path.filter { $0 == "/" }.count }
        else { id = "places"; depth = 0 }
    }
}

struct FilesView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let waiting: PhoneTab?
    let picking: Picking
    @State private var query = ""
    @State private var preview: URL?
    @State private var share: ShareItem?
    @Environment(\.skyInk) private var ink

    var body: some View {
        let files = model.ui.files
        VStack(spacing: 0) {
            TopBar(chosen: .files, waiting: waiting, onTab: { model.choose($0) }, onProfile: { model.show(.profile) })
            // a page that fits is drawn without a scroll view, as the lab draws it (FitOrScroll)
            FitOrScroll {
                // the lab's TabPage: the page's parts 8 apart (phonemore.files)
                VStack(alignment: .leading, spacing: 8) {
                    searchField(files)
                    // on the shared relay the reason sits on FERB's surface under the search (phonemore.files)
                    if relayOnly { FerbNote(L.s("files_needs_better_path"), attention: true) }
                    ForEach(groups(model.transfers.list), id: \.first!.key) { g in
                        TransferGroupCard(model: model, group: g, batch: g.first?.batch.flatMap { model.transfers.batches[$0] },
                                          open: { t in preview = URL(fileURLWithPath: t.local); model.handedOut(t.key) },
                                          share: { urls, key in share = ShareItem(urls: urls); if let key { model.handedOut(key) } })
                            .padding(.top, 6)
                            .transition(.motionItem)  // a transfer's card that arrives rises in (kb PHN-624)
                    }
                    // a folder opened comes in from the right, going up from the left (kb PHN-623)
                    MotionSwitch(FilesKey(files), kind: .tab, direction: { a, b in b.depth - a.depth }) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            if files.search != nil { found(files) }
                            else if let opening = openingFolder(files) { folderComing(opening) }
                            else if files.folder == nil { places(files) } else { folder(files) }
                        }
                    }
                }
                .animation(FerbMotion.item.animation, value: groups(model.transfers.list).map { $0.first?.key })
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 12)
            }
            // dimmed while files can't travel here (the reason is said at the top)
            PhonePill("Send files to your Mac", symbol: "arrow.up.doc") { picking.ask(forChat: false) }
                .unavailable(relayOnly)
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, insets.bottom + 4)
        }
        .onAppear { model.filesOpened() }
        .ferbFullScreenCover(item: $preview) { url in QuickLookView(url: url) { preview = nil } }
        .ferbSheet(item: $share) { s in ShareSheet(urls: s.urls) { share = nil } }
    }

    /// A folder still opening (phonemore.files.folder's Loading): its name with the way back, and rows in the shape of
    /// what is coming under it, never the page it came from waiting on its row. A key place asks for Face ID first:
    /// its page shows once the prompt is past (the row's spinner says it until then).
    private func openingFolder(_ files: FilesUi) -> String? {
        guard let p = files.loading, files.problem == nil, p != files.folder?.path, files.folder != nil || !AppModel.places.contains(p) else {
            return nil
        }
        return p
    }

    @ViewBuilder private func folderComing(_ path: String) -> some View {
        FolderComing(name: nameOf(path), onBack: { model.folderUp() })
    }

    /// A file of the folder on its way to the phone (its fetch under way): the row says "Opening…" with the spinner
    /// where its chevron was (phonemore.files.folder's Opening a file).
    private func fetching(_ e: FileEntry) -> Bool {
        !e.dir && model.transfers.list.contains { $0.way == .fetch && $0.batch == nil && $0.macPath == e.path && $0.phase == .running }
    }

    /// Files can't travel on this path (the shared relay): the reason at the top, Send dimmed.
    private var relayOnly: Bool { model.ui.link?.phase == .online && model.ui.link?.bulkAllowed == false }

    /// The red problem box with Try again (phonemore.files, Couldn't open), where the rows it was for would be.
    @ViewBuilder private func problem(_ files: FilesUi) -> some View {
        if let p = files.problem {
            PaperProblem(p.text, action: L.s("try_again"), phase: model.ui.busy.contains("folder") || model.ui.busy.contains("more") ? .working(L.s("try_again")) : .idle,
                         onAction: { model.retryFiles() })
        }
    }

    /// The lab's search capsule, now a field: the Mac's names, inside the folder open (or the whole home folder).
    private func searchField(_ files: FilesUi) -> some View {
        // a folder still opening already names itself (phonemore.files.folder's Loading)
        let hint = (files.loading.flatMap { AppModel.places.contains($0) && files.folder == nil ? nil : $0 } ?? files.folder?.path)
            .map { L.s("search_in", nameOf($0)) } ?? "Search your Mac"
        let typed = files.search != nil || !query.isEmpty
        return SearchField(hint: hint, query: $query, looking: files.search?.loading == true, typed: typed,
                           onSubmit: { model.search(query) }, onClose: { query = ""; model.closeSearch() })
    }

    @ViewBuilder private func found(_ files: FilesUi) -> some View {
        if let s = files.search {
            // while FERB looks, "Looking…" is the section's label and rows in their shape hold the place
            SkyLabel(text: s.loading ? L.s("search_looking") : (s.path.map { L.s("search_found_in", nameOf($0)) } ?? L.s("search_found_mac")))
                .padding(.bottom, -4)   // the lab's label sits 2 above what follows; the page's parts are 8 apart
            if s.loading {
                PaperList(inset: 40) {
                    FileSkeleton(160, 120)
                    FileSkeleton(130, 150)
                    FileSkeleton(180, 100)
                }
                .accessibilityLabel(L.s("search_looking"))
            }
            else if let p = s.problem { PaperProblem(p.text) }
            else if let f = s.found {
                if f.files.isEmpty { PaperWords(L.s("search_none", s.query), role: .body) } else {
                    let busy = model.ui.busy.contains("more")
                    Revealing(key: "\(s.query)\u{0}\(s.path ?? "")", total: f.files.count) { n in
                        PaperList(inset: 40) {
                            ForEach(Array(f.files.prefix(n).enumerated()), id: \.offset) { _, e in
                                PaperFileRow(e.name, detail: foundDetail(e), folder: e.dir, onClick: { model.openFound(e) })
                            }
                            // more pages (PHN-609): "Load more" is the list's last row, "Loading more…" in place
                            if f.next != nil { loadMoreRow(busy) { model.searchMore() } }
                        }
                    }
                }
                if f.next == nil, f.cut { SkyFootnote(L.s("search_cut", f.files.count)) }
                if f.incomplete { SkyFootnote(L.s("search_incomplete", Int(f.looked))) }
                if f.skipped > 0 { SkyFootnote(L.plural("search_skipped", Int(f.skipped))) }
            }
        }
    }

    /// "Load more" (PHN-609) as a list's last row: the next page of 500 from the Mac, "Loading more…" with the spinner
    /// in place while it comes.
    private func loadMoreRow(_ busy: Bool, _ action: @escaping () -> Void) -> some View {
        WrapRow(L.s(busy ? "files_loading_more" : "files_load_more"), symbol: "arrow.down.circle", onClick: busy ? nil : action) {
            if busy { Spin(size: 15, color: PhoneTone.onPaperDim) }
        }
    }

    @ViewBuilder private func places(_ files: FilesUi) -> some View {
        let places: [(String, String, String)] = [(AppModel.places[0], "place_desktop", "menubar.dock.rectangle"),
                                                  (AppModel.places[1], "place_documents", "doc"),
                                                  (AppModel.places[2], "place_downloads", "arrow.down.circle")]
        SkyLabel(text: L.s("files_places")).padding(.bottom, -4)
        PaperList(inset: 40) {
            ForEach(Array(places.enumerated()), id: \.offset) { _, p in
                let opening = files.loading == p.0
                WrapRow(L.s(p.1), detail: opening ? L.s("files_opening") : nil, symbol: p.2, onClick: opening ? nil : { model.openFolder(p.0) }) {
                    if opening { Spin(size: 15, color: PhoneTone.onPaperDim) }
                    else if let n = files.counts[p.0] { PaperChevron(String(n)) }
                    // the count on its way: its shape before the chevron
                    else { HStack(spacing: 8) { PhoneSkeleton(width: 22, height: 12, onPaper: true); PaperChevron() } }
                }
            }
        }
        problem(files)
        SkyLabel(text: L.s("files_recent")).padding(.bottom, -4)
        if let recent = files.recent {
            if recent.files.isEmpty { PaperWords(L.s("recent_empty")) } else {
                PaperList(inset: 40) {
                    ForEach(Array(recent.files.enumerated()), id: \.offset) { _, e in
                        PaperFileRow(e.name, detail: recentDetail(e), folder: e.dir, onClick: { model.openFound(e) })
                    }
                }
            }
            if recent.skipped > 0 { SkyFootnote(L.plural("recent_skipped", Int(recent.skipped))) }
        } else if let n = files.recentNote {
            SkyFootnote(n.text)
        } else {
            PaperList(inset: 40) {
                FileSkeleton(150, 110)
                FileSkeleton(190, 90)
                FileSkeleton(130, 120)
            }
        }
    }

    @ViewBuilder private func folder(_ files: FilesUi) -> some View {
        if let f = files.folder {
            FolderComing(name: nameOf(f.path), locked: f.locked, onBack: { model.folderUp() }, opening: false)
            if f.entries.isEmpty { PaperWords(L.s("files_empty"), role: .body) } else {
                let busy = model.ui.busy.contains("more")
                Revealing(key: f.path, total: f.entries.count) { n in
                    PaperList(inset: 40) {
                        ForEach(Array(f.entries.prefix(n).enumerated()), id: \.offset) { _, e in
                            FolderEntryRow(entry: e, detail: entryDetail(e), coming: fetching(e)) { model.openEntry(e) }
                        }
                        if f.next != nil { loadMoreRow(busy) { model.folderMore() } }
                    }
                }
                if f.cut || f.next != nil { SkyFootnote(L.s("files_cut", f.entries.count, Int(f.total))) }
                problem(files)
                // a key place's folder isn't fetched whole: each of its files asks for Face ID by itself (PHN-121)
                if !f.locked, f.entries.contains(where: { !$0.locked }) {
                    let getting = model.ui.busy.contains("tree")
                    PaperList(inset: 40) {
                        WrapRow(L.s(getting ? "files_getting_list" : "files_get_folder"), symbol: "square.and.arrow.down",
                                onClick: getting ? nil : { model.fetchFolder() }) {
                            if getting { Spin(size: 15, color: PhoneTone.onPaperDim) }
                        }
                    }
                }
            }
        }
    }

    private func entryDetail(_ e: FileEntry) -> String? {
        if e.locked { return L.bio("files_key_place") }
        // how many it holds arrives with the Mac's count (contract/requests: FileEntry.children); until then "Folder"
        if e.dir { return L.s("files_folder_row") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file)
        guard e.modified > 0 else { return size }
        return L.s("file_detail", size, dayWords(Date(timeIntervalSince1970: TimeInterval(e.modified))))
    }

    private func foundDetail(_ e: FoundFile) -> String? {
        let where_ = breadcrumb(e.path)
        if e.dir { return where_.map { L.s("found_folder", $0) } ?? L.s("files_folder_row") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file)
        return where_.map { L.s("file_detail", $0, size) } ?? size
    }

    private func recentDetail(_ e: FoundFile) -> String? {
        let date = e.at.flatMap { ISO8601DateFormatter().date(from: $0) }
            ?? (e.modified > 0 ? Date(timeIntervalSince1970: TimeInterval(e.modified)) : nil)
        guard let date else { return nil }
        let day = dayWords(date)
        switch e.source {
        case "made": return e.taskName.flatMap { $0.isEmpty ? nil : L.s("recent_made_for", $0, day) } ?? L.s("recent_made", day)
        case "fetched": return L.s("recent_fetched", day)
        case "sent": return L.s("recent_sent", day)
        default: return day
        }
    }
}

/// A day as the redesign says it under a file: today, yesterday, the weekday within the week, else "12 Nov" (with the
/// year when it isn't this one). The same words as Android's `dayWords`.
func dayWords(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let day = calendar.startOfDay(for: date)
    let today = calendar.startOfDay(for: now)
    let back = calendar.dateComponents([.day], from: day, to: today).day ?? 0
    if back == 0 { return L.s("file_today") }
    if back == 1 { return L.s("file_yesterday") }
    let f = DateFormatter()
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    if back > 1 && back < 7 { f.setLocalizedDateFormatFromTemplate("EEEE") }
    else if calendar.component(.year, from: day) == calendar.component(.year, from: today) { f.setLocalizedDateFormatFromTemplate("dMMM") }
    else { f.setLocalizedDateFormatFromTemplate("dMMMyyyy") }
    return f.string(from: date)
}

/// The folders a path is in under the Mac's home folder, joined by " › " ("Documents › Bills"); nil for one right in
/// the home folder. The same as Android's `breadcrumb`.
func breadcrumb(_ path: String) -> String? {
    var p = path
    while p.hasSuffix("/") { p.removeLast() }
    guard let cut = p.lastIndex(of: "/") else { return nil }
    var parent = String(p[..<cut])
    if parent.hasPrefix("~/") { parent.removeFirst(2) }
    else if let r = parent.range(of: "^/Users/[^/]+/?", options: .regularExpression) { parent.removeSubrange(r) }
    let parts = parent.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "~" }
    return parts.isEmpty ? nil : parts.joined(separator: " › ")
}

/// Kit+PhoneMore.swift `SearchCapsule`, as a field: on FERB's surface, the glass and the hint in FERB's dim ink, what
/// he typed in white, the spinner while FERB looks, and the × in its round fill (a 44-point target).
struct SearchField: View {
    let hint: String
    @Binding var query: String
    var looking: Bool
    var typed: Bool
    var onSubmit: () -> Void
    var onClose: () -> Void
    @Environment(\.ferbSurface) private var surface

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium)).foregroundStyle(PhoneTone.onFerbDim)
            TextField("", text: $query, prompt: Text(hint).foregroundColor(PhoneTone.onFerbDim))
                .phone(.body, .white).tint(.white)
                .submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                .onSubmit(onSubmit)
                .accessibilityLabel(hint)
            if looking { Spin(size: 15, color: PhoneTone.onFerbDim).transition(.opacity) }
            if typed {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(PhoneTone.ferbFill, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L.s("search_close"))
            }
        }
        .padding(.leading, 18).padding(.trailing, typed ? 4 : 18)
        .frame(minHeight: 50)
        .background(surface, in: Capsule())
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let urls: [URL]
}

/// A Mac path's last part (`~` is the Mac's home folder).
func nameOf(_ path: String) -> String {
    if path == "~" || path.isEmpty { return L.s("search_mac") }
    let last = (path.hasSuffix("/") ? String(path.dropLast()) : path).split(separator: "/").last.map(String.init)
    return last ?? path
}

/// A fetch is its own card; the files sent together share one (the lab's "Sending 2 photos to your Mac").
func groups(_ all: [FileTransfer]) -> [[FileTransfer]] {
    var out: [[FileTransfer]] = []
    var seen: Set<String> = []
    // a file fetched for the chat's viewer is shown there, never here (the owner, 2026-12-05)
    for t in all where !t.viewer {
        if let b = t.batch {
            if seen.insert(b).inserted { out.append(all.filter { $0.batch == b }) }
        } else {
            out.append([t])
        }
    }
    return out
}

/// The lab's progress card with Pause or Go on and Cancel; a fetched file gets Open and Share, on the owner's tap only.
/// A whole folder says how many of its files and bytes are done and what was left out; its files are shared together.
struct TransferGroupCard: View {
    @Bindable var model: AppModel
    let group: [FileTransfer]
    let batch: TransferBatch?
    var open: (FileTransfer) -> Void = { _ in }
    var share: ([URL], String?) -> Void = { _, _ in }

    var body: some View {
        let first = group[0]
        let folder = batch?.folder
        let done = group.allSatisfy { $0.phase == .done }
        let total = max(group.reduce(0) { $0 + $1.total }, 1)
        let fraction = min(max(Double(group.reduce(0) { $0 + $1.done }) / Double(total), 0), 1)
        let photos = group.allSatisfy { FileKind(name: $0.name) == .image }
        let title: String = {
            if let folder, first.way == .fetch { return done ? L.s("tr_folder_here", folder) : L.s("tr_getting", folder) }
            if let folder { return done ? L.s("tr_sent_one", folder) : L.s("tr_sending_one", folder) }
            if first.way == .fetch { return done ? first.name : L.s("tr_getting", first.name) }
            if done { return group.count == 1 ? L.s("tr_sent_one", first.name) : L.s("tr_sent_files", group.count) }
            if group.count == 1 { return L.s("tr_sending_one", first.name) }
            return photos ? L.s("tr_sending_photos", group.count) : L.s("tr_sending_files", group.count)
        }()
        let paused = group.contains { [.paused, .waitingPath, .failed].contains($0.phase) } && !group.contains { $0.phase == .running }
        let notes: [String] = {
            var lines: [String] = []
            if folder != nil, let batch {
                if batch.cut { lines.append(L.s("files_tree_cut", group.count)) }
                if batch.skipped > 0 { lines.append(L.plural("files_tree_skipped", Int(batch.skipped))) }
                if batch.unreadable > 0 { lines.append(L.plural("tr_unreadable", batch.unreadable)) }
            }
            if let p = group.compactMap(\.problem).first { lines.append(p.text) }
            else if first.way == .fetch, done { lines.append(L.s(first.keyPlace && folder == nil ? "tr_key_place" : "tr_on_phone")) }
            else if first.way == .send, done {
                // where it is on the Mac (PHN-608): the Mac's words when the library carries them, else the default place
                lines.append(L.s("tr_place", group.compactMap(\.macPlace).first ?? model.ui.mac?.uploadFolder?.shown ?? L.s("tr_place_default")))
            }
            return lines
        }()
        let failed = !done && group.contains { $0.phase == .failed } && !group.contains { $0.phase == .running }
        // waiting for a better path is its own state, never paused: "Waiting", the reason, only Cancel (phonemore.files.transfers)
        let waitingPath = !done && !failed && group.contains { $0.phase == .waitingPath } && !group.contains { $0.phase == .running }
        let stage: TransferCard<AnyView>.Stage = done ? .done : failed ? .failed : waitingPath ? .waitingPath : paused ? .paused : .running
        // the amount in words under the bar: "2.3 of 3.8 MB", "3 of 12 files, 11 of 41 MB", "2 of 3 photos, …"
        let count: String? = done ? nil : {
            let bytes = { (n: Int64) in ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
            let amount = L.s("tr_count_bytes", bytes(group.reduce(0) { $0 + $1.done }), bytes(group.reduce(0) { $0 + $1.total }))
            if group.count == 1 && folder == nil { return amount }
            let n = group.filter { $0.phase == .done }.count
            return L.s(photos && folder == nil ? "tr_count_photos" : "tr_count_files", n, group.count, amount)
        }()
        let problem = failed ? group.compactMap(\.problem).first?.text : nil
        TransferCard(title: title, fraction: done ? 1 : fraction, stage: stage, count: count,
                     notes: waitingPath ? [L.s("tr_waiting_path")] : notes.filter { $0 != problem }, problem: problem,
                     name: first.name, folder: folder != nil,
                     words: .init(paused: L.s("tr_paused"), waiting: L.s("tr_waiting"), stopped: L.s("tr_stopped"))) {
            AnyView(HStack(spacing: 8) {
                if done && first.way == .fetch && folder != nil {
                    PhonePill(L.s("tr_share"), look: .black, height: 44) { share(group.map { URL(fileURLWithPath: $0.local) }, nil) }
                    PhonePill(L.s("tr_done"), look: .grey, height: 44) { model.transfers.remove(first.key) }
                } else if done && first.way == .fetch {
                    PhonePill(L.s("tr_open"), look: .black, height: 44) { open(first) }
                    PhonePill(L.s("tr_share"), look: .grey, height: 44) { share([URL(fileURLWithPath: first.local)], first.key) }
                    PhonePill(L.s("tr_done"), look: .grey, height: 44) { model.transfers.remove(first.key) }
                } else if done {
                    PhonePill(L.s("tr_add_message"), look: .black, height: 44) { if let b = first.batch { model.attachToChat(b) } }
                    PhonePill(L.s("tr_done"), look: .grey, height: 44) { model.transfers.remove(first.key) }
                } else {
                    if failed { PhonePill(L.s("try_again"), look: .black, height: 44) { model.transfers.resume(first.key) } }
                    else if waitingPath { EmptyView() }
                    else if paused { PhonePill(L.s("tr_resume"), look: .black, height: 44) { model.transfers.resume(first.key) } }
                    else { PhonePill(L.s("tr_pause"), look: .grey, height: 44) { model.pause(first.key) } }
                    PhonePill(L.s("tr_cancel"), look: .grey, height: 44) { model.transfers.remove(first.key) }
                }
            })
        }
    }
}

/// A list's rows built a screenful at a time (Android's `revealed`, kb PHN-715): 40 at once, then 40 more on each frame
/// after, so a folder of 500 (a page, PHN-609) never holds one frame for all of them. The rows past the first screen are
/// below the fold while they come; the page, its slide and its rows look and move as before. [key] names the list (a
/// folder, a search): another starts again at 40; more rows of the same one ("Load more") keep what is shown.
private struct Revealing<Content: View>: View {
    let key: String
    let total: Int
    @ViewBuilder var content: (Int) -> Content
    @State private var shown = revealFirst
    @State private var shownKey: String?

    var body: some View {
        content(min(shownKey == nil || shownKey == key ? shown : revealFirst, total))
            .task(id: "\(key)\u{0}\(total)") {
                if shownKey != key {
                    shownKey = key
                    shown = revealFirst
                }
                while shown < total {
                    try? await Task.sleep(for: .milliseconds(16))
                    if Task.isCancelled { return }
                    shown += revealStep
                }
            }
    }
}

private let revealFirst = 40
private let revealStep = 40

/// Files.swift `FolderHead`: the folder's name on the sky with the way back (a 44-point target), its lock in dim ink for a
/// key place; while it opens, rows in the shape of what is coming under it (phonemore.files.folder's Loading), never the
/// page it came from waiting on its row.
struct FolderComing: View {
    let name: String
    var locked = false
    var onBack: (() -> Void)?
    /// Still opening: the rows' shapes (false: the head alone, as an open folder's).
    var opening = true
    @Environment(\.skyInk) private var ink
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { onBack?() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(ink.top)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L.s("files_back"))
                Text(name).phone(.heading, ink.top).lineLimit(1)
                if locked { Image(systemName: "lock.fill").font(.system(size: 14)).foregroundStyle(ink.top.opacity(ink.top == .black ? 0.62 : 0.72)) }
                Spacer(minLength: 0)
            }
            .padding(.leading, -8).padding(.top, 2)
            if opening {
                PaperList(inset: 40) {
                    FileSkeleton(120, 160)
                    FileSkeleton(170, 140)
                    FileSkeleton(140, 150)
                    FileSkeleton(110, 130)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L.s("files_opening"))
            }
        }
    }
}

/// A folder's row (Kit+PhoneMore.swift `FileRow`): the black folder or the file's icon, its name on up to two lines, its
/// line; a key place's entry carries a lock; while the file comes to the phone (its fetch under way) the line says
/// "Opening…" and the spinner stands where its chevron was (phonemore.files.folder's Opening a file).
struct FolderEntryRow: View {
    let entry: FileEntry
    let detail: String?
    var coming = false
    var onOpen: (() -> Void)?
    var body: some View {
        PaperFileRow(entry.name, detail: coming ? L.s("files_opening") : detail, folder: entry.dir, onClick: coming ? nil : onOpen) {
            if coming { Spin(size: 15, color: PhoneTone.onPaperDim) }
            else if entry.locked { Image(systemName: "lock.fill").font(.system(size: 15)).foregroundStyle(PhoneTone.onPaperFaint) }
            else { PaperChevron() }
        }
    }
}
