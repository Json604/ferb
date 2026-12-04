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

    // MARK: History's search

    /// Rows per call while History's search reads every request (`tasks.list`'s most per call).
    static let searchPage = 200

    /// Every request FERB has, for History's search: the list already read when it is whole, else every page of
    /// `tasks.list` once, `searchPage` at a time, newest first. Kept in `everything` until the window closes; a failed
    /// call leaves it unread (the problem line says why) and the next search reads again.
    func readEverything() async {
        guard everything == nil, !readingEverything else { return }
        if !moreTasks && !tasks.isEmpty {
            everything = tasks
            return
        }
        readingEverything = true
        defer { readingEverything = false }
        var rows: [TaskHistoryRow] = []
        var params: [String: Any] = ["limit": Self.searchPage]
        while true {
            guard let reply = await ask("tasks.list", params) else { return }
            let page = (reply["tasks"] as? [[String: Any]] ?? []).compactMap(TaskHistoryRow.init)
            rows += page
            guard reply["more"] as? Bool == true, let last = page.last, !last.createdAtText.isEmpty else { break }
            params["before"] = last.createdAtText
        }
        everything = rows
    }

    /// Everything read before, brought up to date by a fresh first page of the list (newest first by when each was
    /// asked): the page's rows as they are now, then the older rows kept. With no more pages the page is everything.
    static func freshened(_ kept: [TaskHistoryRow], by page: [TaskHistoryRow], more: Bool) -> [TaskHistoryRow] {
        guard more, let last = page.last else { return page }
        let fresh = Set(page.map(\.id))
        return page + kept.filter { !fresh.contains($0.id) && $0.createdAtText < last.createdAtText }
    }
}
