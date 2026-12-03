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
}
