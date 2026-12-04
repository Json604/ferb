import Foundation
import NotchCore

/// The window places' own calls (T-1369): each one is one RPC that already exists, and nothing here decides anything; a
/// refusal is the store's problem line, in FERB's words. The pages' other calls are the store's (tasks, verdicts,
/// schedules, memory, the import).
extension FERBWindowStore {
    /// Stops exactly this request (`task.stop` with its id; with no ids it would stop every task), whether it runs,
    /// waits for the owner's answer or is paused in place: FERB decides what stopping means for it.
    func stopRequest(_ id: String) async {
        guard !id.isEmpty, await ask("task.stop", ["task_ids": [id]]) != nil else { return }
        await loadTasks()
    }

    /// Not right taken back (MEM-14, `memory.restore`): what FERB set aside holds again. True when FERB did it.
    @discardableResult
    func restore(_ item: MemoryRow) async -> Bool {
        guard await ask("memory.restore", ["id": item.id]) != nil else { return false }
        await loadMemory()
        return true
    }

    /// The owner's own words for what FERB keeps (`memory.edit`): a new version, saved as his. True when FERB took it;
    /// a refusal (words that redaction would hide whole) is the problem line.
    @discardableResult
    func edit(_ item: MemoryRow, to content: String) async -> Bool {
        let words = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words != item.content else { return false }
        guard await ask("memory.edit", ["id": item.id, "content": words]) != nil else { return false }
        await loadMemory()
        return true
    }

    // MARK: The sites' icons (APP-1183)

    /// A site's own icon through FERB (`sites.icon`): the PNG it keeps, or nil (none, not reachable now, or no answer).
    /// FerbKit's SiteIcons asks it once per site while the app runs.
    nonisolated static func siteIcon(_ rpc: DaemonRPCTransport) -> (String) async -> Data? {
        { host in
            guard let reply = try? await rpc.call("sites.icon", params: ["host": host]),
                  let text = reply["icon"] as? String else { return nil }
            return Data(base64Encoded: text)
        }
    }

    // MARK: History's search (APP-1182)

    /// Rows per batch of History's search (the owner's 50).
    static let searchBatch = 50
    /// Characters before History searches (the owner's 2).
    static let searchFrom = 2

    /// The words History searches for: trimmed, nil under `searchFrom` characters.
    static func searchWords(_ typed: String) -> String? {
        let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.count >= searchFrom ? words : nil
    }

    /// History's search box changed (`historySearch`): the search before it is cancelled (its answer, if it still
    /// comes, is dropped); under two characters the results go at once; else FERB's `tasks.search` answers the first
    /// batch: the best matches and the first 50 newest first, shown when it answers. Until then the last results stay.
    /// A failed call leaves the problem line and no results (never "nothing found").
    func searchHistory(_ typed: String) async {
        searchGeneration += 1
        let mine = searchGeneration
        guard let words = Self.searchWords(typed) else {
            found = nil
            searching = false
            return
        }
        searching = true
        let reply = await ask("tasks.search", ["text": words, "limit": Self.searchBatch])
        guard mine == searchGeneration else { return }
        searching = false
        guard let reply else {
            found = nil
            return
        }
        found = HistoryFound(words: words, reply: reply)
        await searchOnWhileEmpty(mine)
    }

    /// The next batch of the search shown, from where the last one stopped (the list's last row came into view). One at
    /// a time; dropped when the words changed meanwhile.
    func searchMore() async {
        guard let shown = found, shown.more, let cursor = shown.cursor, !searching else { return }
        let mine = searchGeneration
        searching = true
        let reply = await ask("tasks.search", ["text": shown.words, "limit": Self.searchBatch, "cursor": cursor])
        guard mine == searchGeneration else { return }
        searching = false
        guard let reply else {
            found?.more = false
            return
        }
        found?.add(reply)
        await searchOnWhileEmpty(mine)
    }

    /// A batch the 0.3 s budget stopped before it found anything leaves no last row to scroll to: the next goes on at
    /// once.
    private func searchOnWhileEmpty(_ mine: Int) async {
        guard mine == searchGeneration, let shown = found, shown.isEmpty, shown.more else { return }
        await searchMore()
    }

    /// A request History or a search shows, by its id; else `tasks.list {task_id}` reads it, however old (a found
    /// request older than the loaded pages opens).
    func request(_ id: String) -> TaskHistoryRow? {
        tasks.first { $0.id == id } ?? opened[id] ?? found?.row(id)
    }

    func readRequest(_ id: String) async {
        // the per-id row with its trail (WN-G1, WN-G2; contract e1 §3) and its outcome's cards (e1 §7)
        guard let reply = await ask("tasks.list", ["task_id": id, "cards": true, "trail": true]),
              let row = (reply["tasks"] as? [[String: Any]] ?? []).compactMap(TaskHistoryRow.init).first(where: { $0.id == id })
        else { return }
        opened[id] = row
    }
}

/// What History's search has shown so far (`tasks.search`): the best matches by words and meaning, then every request
/// with the words, newest first by when it was asked, in the batches read so far.
struct HistoryFound: Equatable {
    let words: String
    var best: [TaskHistoryRow]
    var rows: [TaskHistoryRow]
    /// How many requests hold the words; nil when FERB's budget ended before it counted.
    var total: Int?
    var cursor: Int?
    var more: Bool

    init(words: String, reply: [String: Any]) {
        self.words = words
        best = (reply["best"] as? [[String: Any]] ?? []).compactMap(TaskHistoryRow.init)
        rows = []
        total = (reply["total"] as? NSNumber)?.intValue
        cursor = nil
        more = false
        add(reply)
    }

    /// A batch's rows after those shown (a row already shown once is not repeated), and where to go on from.
    mutating func add(_ reply: [String: Any]) {
        let shown = Set(rows.map(\.id))
        rows += (reply["rows"] as? [[String: Any]] ?? []).compactMap(TaskHistoryRow.init).filter { !shown.contains($0.id) }
        cursor = (reply["cursor"] as? NSNumber)?.intValue ?? cursor
        more = reply["more"] as? Bool ?? false
    }

    var isEmpty: Bool { best.isEmpty && rows.isEmpty }

    /// The count the heading says: FERB's total, else the rows read so far.
    var count: Int { total ?? rows.count }

    func row(_ id: String) -> TaskHistoryRow? {
        rows.first { $0.id == id } ?? best.first { $0.id == id }
    }
}
