import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// Settings → Data → Everything FERB stores (owner STORE-422; agent STORE-423, STORE-424, STORE-425): everything FERB
/// keeps in its database, read only, grouped for a person with every raw table one click away; a row opened in full; a
/// search across the tables; what the planner would read on its next turn; and the owner's deletes (a turn, a memory)
/// behind a question that says what goes and what stays.
@MainActor
final class StoredDataModel: ObservableObject {
    enum Shown: Equatable {
        case nothing
        case table(StoredPage, filtered: Bool)
        case row(StoredFullRow)
        case search(StoredSearch)
        case context(StoredContext)
    }

    @Published private(set) var tables: StoredTables?
    @Published private(set) var shown: Shown = .nothing
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published private(set) var note: String?
    /// The delete the owner is asked about (its preview), until Yes or Cancel.
    @Published var asking: StoredDeletion?
    /// A memory the owner is asked to forget, until Yes or Cancel.
    @Published var forgetting: String?
    @Published var showInternal = false
    /// Rows the owner deleted or forgot, said in their place in the table (window.storeddata: Deleted, ST-G50):
    /// "table:rowid" → its title and what happened.
    @Published private(set) var gone: [String: (title: String, words: String)] = [:]
    /// The row a delete or forget asked about.
    private var pendingRow: (table: String, rowid: Int)?
    /// Where Back goes from a row: the page or the search it was opened from.
    private var back: Shown = .nothing
    private let rpc: any DaemonRPCTransport
    /// The chat this app holds drops a deleted turn (`NotchModel.removeTurns`).
    var turnDeleted: ((String) -> Void)?
    /// FERB.app's own chat starts a fresh conversation (`NotchModel.startFreshConversation`); nil when it can't here.
    var freshConversation: (() async -> String?)?

    init(rpc: any DaemonRPCTransport) {
        self.rpc = rpc
    }

    private func ask(_ method: String, _ params: [String: Any] = [:]) async -> [String: Any]? {
        loading = true
        defer { loading = false }
        do {
            let reply = try await rpc.call(method, params: params)
            problem = nil
            return reply
        } catch {
            problem = ErrorWords.shown(error, otherwise: ErrorWords.noAnswer)
            return nil
        }
    }

    func loadTables() async {
        if let reply = await ask("data.tables"), let tables = StoredTables(reply) { self.tables = tables }
    }

    /// A table's newest rows; `modelCalls` shows only the model calls of the trace (what the AI was given).
    func open(_ table: String, modelCalls: Bool = false) async {
        note = nil
        var params: [String: Any] = ["table": table, "limit": 50]
        if modelCalls { params["filter"] = ["column": "kind", "starts_with": "model."] }
        if let reply = await ask("data.rows", params), let page = StoredPage(reply) {
            shown = .table(page, filtered: modelCalls)
        }
    }

    func loadMore() async {
        guard case let .table(page, filtered) = shown, let next = page.next else { return }
        var params: [String: Any] = ["table": page.table, "limit": 50, "cursor": next]
        if filtered { params["filter"] = ["column": "kind", "starts_with": "model."] }
        if let reply = await ask("data.rows", params), let more = StoredPage(reply) {
            var page = page
            page.append(more)
            shown = .table(page, filtered: filtered)
        }
    }

    func openRow(table: String, rowid: Int?) async {
        guard let rowid else { note = "This table’s rows can only be read in its list."; return }
        if case .row = shown {} else { back = shown }
        if let reply = await ask("data.row", ["table": table, "rowid": rowid]), let row = StoredFullRow(reply) {
            shown = .row(row)
        }
    }

    func goBack() { shown = back }

    /// The rest of a cut cell, a piece at a time.
    func more(_ column: String) async {
        guard case var .row(row) = shown, let (text, left) = row.shown(column), left > 0 else { return }
        if let reply = await ask("data.cell", ["table": row.table, "rowid": row.rowid, "column": column,
                                               "offset": text.count, "chars": 100_000]) {
            row.add(piece: reply)
            shown = .row(row)
        }
    }

    func search(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let reply = await ask("data.search", ["text": text]), let found = StoredSearch(reply) {
            shown = .search(found)
            back = shown
        }
    }

    func openContext() async {
        if let reply = await ask("data.context"), let context = StoredContext(reply) { shown = .context(context) }
    }

    /// What deleting this turn removes and keeps, for the owner's Yes.
    func prepareDelete(_ action: StoredAction) async {
        if case let .row(row) = shown { pendingRow = (row.table, row.rowid) }
        switch action.kind {
        case "forget": forgetting = action.id
        default:
            if let reply = await ask("data.delete", ["request_id": action.id]) { asking = StoredDeletion(reply) }
        }
    }

    func confirmDelete() async {
        guard let preview = asking else { return }
        asking = nil
        guard let reply = await ask("data.delete", ["request_id": preview.requestID, "confirm": true]),
              let done = StoredDeletion(reply) else { return }
        turnDeleted?(done.requestID)
        let learned = done.forgets.count
        let words = "Deleted" + (learned == 0 ? "" : ", with the \(StoredDataModel.count(learned)) "
            + (learned == 1 ? "thing" : "things") + " FERB learned only from it") + "."
        said(title: "Turn", words: words, otherwise: "Deleted: " + (done.removes.isEmpty ? "nothing was left." : done.removes.joined(separator: "; ")) + ".")
        await refreshAfterChange()
    }

    func confirmForget() async {
        guard let id = forgetting else { return }
        forgetting = nil
        guard await ask("memory.forget", ["id": id, "confirm": true]) != nil else { return }
        said(title: "Memory", words: "Forgotten.", otherwise: "Forgotten.")
        await refreshAfterChange()
    }

    func startFresh() async {
        guard let fresh = freshConversation else { return }
        if let problem = await fresh() { self.problem = problem; return }
        note = "A fresh conversation started: FERB no longer reads the earlier messages. They stay in your chat history."
    }

    /// What a delete did, in the row it removed; the note only when it wasn't asked from a row.
    private func said(title: String, words: String, otherwise: String) {
        if let row = pendingRow {
            gone["\(row.table):\(row.rowid)"] = ("\(title) \(row.rowid)", words)
        } else {
            note = otherwise
        }
        pendingRow = nil
    }

    static func count(_ n: Int) -> String {
        let words = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return n < words.count ? words[n] : "\(n)"
    }

    private func refreshAfterChange() async {
        await loadTables()
        switch back {
        case let .table(page, filtered): await open(page.table, modelCalls: filtered); back = shown
        case let .search(found): await search(found.text)
        default: shown = .nothing
        }
    }
}

/// The page one step into Data (T-1369): the search across the tables, the tables in one soft list with their counts,
/// and what was chosen beside it: a table's newest rows, one row in full, what a search found, or what FERB would read
/// on its next turn. Values are shown as stored, in the code face; a deletion asks first and is said where it happened.
struct StoredDataSettingsPage: View {
    @ObservedObject var model: StoredDataModel
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: Space.s) {
                FerbKit.FerbField("Find words anywhere in FERB’s data", text: $query).onSubmit(search)
                ActionButton("Search", compact: true, action: search).disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let problem = model.problem { Problem(problem).textSelection(.enabled) }
            if let note = model.note {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Tick(size: 10, color: Lamp.green)
                    Text(note).ink(.note, .dim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .padding(.horizontal, 14)
                .transition(.arrive)
            }
            HStack(alignment: .top, spacing: 14) {
                tables.frame(width: 206)
                detail.frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .task { await model.loadTables() }
        .settingsAsk(ask)
    }

    private func search() { Task { await model.search(query) } }

    // MARK: The tables

    private var tables: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let tables = model.tables {
                ForEach(tables.groups) { group in
                    Overline(group.title).padding(.leading, Space.s).padding(.top, Space.s).padding(.bottom, 2)
                    if group.id == "model_input" {
                        // the lab's short names (ST-G52); what each holds is in its help
                        pick("Next turn", count: nil, chosen: isContext) { await model.openContext() }
                            .help("What FERB would read now")
                        pick("Model calls", count: nil, chosen: isTable("spans", filtered: true)) {
                            await model.open("spans", modelCalls: true)
                        }
                        .help("Each with what it was given")
                    }
                    ForEach(tables.tables(in: group.id, internal: model.showInternal)) { table in
                        pick(table.name, count: table.rows.formatted(), chosen: isTable(table.name, filtered: false)) { await model.open(table.name) }
                    }
                }
                Hairline().padding(.vertical, Space.xs).padding(.horizontal, Space.s)
                HStack {
                    Text("Internal tables").ink(.caption, .dim).help("\(tables.hiddenCount) of them")
                    Spacer(minLength: Space.s)
                    FerbSwitch("Show internal tables", isOn: $model.showInternal)
                }
                .padding(.horizontal, Space.s)
                .frame(height: 28)
            } else {
                ForEach(0..<6, id: \.self) { index in
                    Skeleton(width: [120, 90, 140, 100, 80, 130][index], height: 10).padding(.horizontal, Space.s).padding(.vertical, 6)
                }
            }
        }
        .padding(Space.xs)
        .background(Tone.fill1, in: Radius.shape(Radius.group))
        .animation(Motion.move, value: model.showInternal)
    }

    private func pick(_ title: String, count: String?, chosen: Bool, _ action: @escaping () async -> Void) -> some View {
        SettingsTablePick(title: title, count: count, chosen: chosen) { Task { await action() } }
    }

    private var isContext: Bool { if case .context = model.shown { return true } else { return false } }

    private func isTable(_ name: String, filtered: Bool) -> Bool {
        switch model.shown {
        case let .table(page, isFiltered): return page.table == name && isFiltered == filtered
        case let .row(row): return row.table == name && !filtered
        default: return false
        }
    }

    // MARK: What was chosen

    @ViewBuilder private var detail: some View {
        switch model.shown {
        case .nothing:
            if model.loading {
                VStack(alignment: .leading, spacing: Space.s) {
                    Skeleton(width: 180, height: 11).padding(.leading, 14).padding(.vertical, 2)
                    SettingsSkeleton(rows: 5, control: 10)
                }
            } else {
                ListCard {
                    ListRow("Choose a table, or search", "Kept as stored; secrets were removed when they were saved", dimmed: true)
                }
            }
        case let .table(page, _):
            VStack(alignment: .leading, spacing: Space.s) {
                SettingsCaption(left: page.table, right: "\(page.total.formatted()) rows, newest first").help(page.columns.joined(separator: " · "))
                if !page.note.isEmpty { Text(page.note).ink(.caption, .faint).padding(.horizontal, 14) }
                ListCard {
                    // what each row says, its id, who and when under it (ST-G51); a deleted one stays, dimmed, saying so (ST-G50)
                    ForEach(listed(page), id: \.id) { item in
                        switch item {
                        case let .row(row):
                            SettingsLinkRow(action: { Task { await model.openRow(table: page.table, rowid: row.rowid) } }) {
                                ListRow(page.title(row), page.line(row)) { RowChevron() }
                            }
                            .help(page.summary(row))
                        case let .gone(_, title, words):
                            ListRow(title, note: .done(words), dimmed: true)
                        }
                    }
                }
                if page.next != nil {
                    Button("Load More") { Task { await model.loadMore() } }.buttonStyle(.ferb(.regular, wide: true))
                }
            }
        case let .row(row):
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Hoverable(radius: Radius.control, action: { model.goBack() }) { _ in
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                            Text(row.table).font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(Tone.textDim)
                        .padding(.horizontal, 8)
                        .frame(height: Metric.control - 4)
                    }
                    .accessibilityLabel("Back")
                    Text("Row \(String(row.rowid))").ink(.strong)
                    Spacer()
                    if let action = row.action {
                        Button(action.title) { Task { await model.prepareDelete(action) } }
                            .buttonStyle(.ferb(.destructive, compact: true))
                    }
                }
                if !row.note.isEmpty { Text(row.note).ink(.caption, .faint).padding(.horizontal, 14) }
                ListCard {
                    ForEach(Array(row.columns.enumerated()), id: \.offset) { index, column in
                        SettingsFieldRow(name: column, value: cellText(row.cells[index])) {
                            if let left = row.shown(column)?.left, left > 0 {
                                Button("Show All") { Task { await model.more(column) } }.help("\(left.formatted()) more characters")
                                    .buttonStyle(.ferb(.quiet, compact: true))
                            }
                        }
                    }
                }
            }
        case let .search(found):
            VStack(alignment: .leading, spacing: Space.s) {
                SettingsCaption(left: "“\(found.text)”", right: "\(found.hits.count) found" + (found.stopped ? ", not every table read" : ""))
                    .help(found.stopped ? "The search stopped early; not every table was read." : "")
                if found.hits.isEmpty {
                    ListCard {
                        ListRow("Nothing holds “\(found.text)”", "Try fewer words, or part of one: text matches as it was stored",
                                dimmed: true)
                    }
                } else {
                    ListCard {
                        ForEach(found.hits) { hit in
                            SettingsLinkRow(action: { Task { await model.openRow(table: hit.table, rowid: hit.rowid) } }) {
                                ListRow(hit.snippet, "\(hit.table) · \(hit.column)") { RowChevron() }
                            }
                            .help(hit.snippet)
                        }
                    }
                }
            }
        case let .context(context):
            VStack(alignment: .leading, spacing: Space.s) {
                SettingsCaption(left: "What FERB would read next", right: "conversation \(context.conversation)")
                ListCard {
                    if context.blocks.isEmpty { ListRow("Nothing: a fresh conversation.", dimmed: true) }
                    // plain rows: what FERB reads, and where it comes from under it (ST-G52)
                    ForEach(context.blocks) { block in
                        ListRow(block.text, block.origins.isEmpty ? nil : "from " + joinedWords(block.origins))
                    }
                }
            }
        }
    }

    private enum Listed {
        case row(StoredRow)
        case gone(rowid: Int, title: String, words: String)
        var id: String {
            switch self {
            case let .row(row): return row.id
            case let .gone(rowid, _, _): return "gone-\(rowid)"
            }
        }
        var rowid: Int {
            switch self {
            case let .row(row): return row.rowid ?? Int.min
            case let .gone(rowid, _, _): return rowid
            }
        }
    }

    /// The page's rows with the ones deleted here put back in their place, newest first.
    private func listed(_ page: StoredPage) -> [Listed] {
        let gone: [Listed] = model.gone.compactMap { key, said in
            let parts = key.split(separator: ":")
            guard parts.count == 2, String(parts[0]) == page.table, let rowid = Int(parts[1]),
                  !page.rows.contains(where: { $0.rowid == rowid }) else { return nil }
            return .gone(rowid: rowid, title: said.title, words: said.words)
        }
        guard !gone.isEmpty else { return page.rows.map { .row($0) } }
        let lowest = page.rows.compactMap(\.rowid).min() ?? Int.min
        var items: [Listed] = page.rows.map { .row($0) }
        for item in gone where item.rowid >= lowest || page.next == nil {
            let at = items.firstIndex { $0.rowid < item.rowid } ?? items.count
            items.insert(item, at: at)
        }
        return items
    }

    private func cellText(_ cell: StoredCell) -> String {
        if case let .text(t) = cell { return StoredData.readable(t) }
        return cell.short
    }

    // MARK: Asking first

    private var ask: SettingsAsk? {
        if let preview = model.asking {
            return SettingsAsk(id: "deleteTurn:" + preview.requestID, title: "Delete this turn?", message: preview.question,
                               confirm: "Delete", working: "Deleting",
                               onCancel: { model.asking = nil }, act: { await model.confirmDelete() })
        }
        if let id = model.forgetting {
            return SettingsAsk(id: "forget:" + id, title: "Forget this memory?",
                               message: "FERB deletes it and where it came from, and won’t use it again. This can’t be undone.",
                               confirm: "Forget", working: "Forgetting",
                               onCancel: { model.forgetting = nil }, act: { await model.confirmForget() })
        }
        return nil
    }
}

/// One thing in a list the owner chooses from (a table): its name, its count, a clear chosen state, the hover every
/// clickable thing has.
struct SettingsTablePick: View {
    let title: String
    let count: String?
    let chosen: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Text(title).font(Ink.body.font).foregroundStyle(chosen ? Tone.text : Tone.textDim).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.xs)
                if let count { Text(count).ink(.caption, .faint).monospacedDigit() }
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xs)
            .frame(minHeight: 28)
            .background(chosen ? Tone.fill3 : (hovered ? Tone.fill1 : .clear), in: Radius.shape(Radius.control - 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(SinkOnly())
        .ferbHover(pointing: true, label: "table") { hovered = $0 }
        .animation(Motion.hover, value: hovered)
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
}

/// One value of a stored row: the column's name small above, the value as stored in the code face (two lines, or whole
/// with `whole`), and its one action at the end.
struct SettingsFieldRow<Control: View>: View {
    let name: String
    let value: String
    var whole = false
    @ViewBuilder var control: Control

    init(name: String, value: String, whole: Bool = false, @ViewBuilder control: () -> Control = { EmptyView() }) {
        self.name = name
        self.value = value
        self.whole = whole
        self.control = control()
    }

    var body: some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                if !name.isEmpty { Text(name).ink(.caption, .faint) }
                Text(verbatim: value).font(.system(size: 12, design: .monospaced)).foregroundStyle(Tone.text)
                    .lineLimit(whole ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: Space.m)
            control
        }
        .padding(.trailing, 14)
        .padding(.vertical, Space.s)
        .frame(minHeight: 52)
    }
}
