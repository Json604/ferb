import AppKit
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// History's search through FERB (APP-1182): what it asks for and when, that an answer to an earlier search is never
/// shown, that the results stay while the next batch comes and go at once when the box empties, that a failed call is
/// never "nothing found", and that a found request older than the loaded pages opens. The finished rows' things and
/// sites (APP-1183) as FERB sends them.
@MainActor
final class HistorySearchTests: XCTestCase {
    private var now: Date { Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())! }

    private func task(_ id: String, name: String, answer: String = "", hoursAgo: Double = 1) -> [String: Any] {
        let ended = now.addingTimeInterval(-hoursAgo * 3600)
        return WindowPlacesPagesTests.task(id, "done", name: name, answer: answer, asked: ended.addingTimeInterval(-60),
                                           ended: ended)
    }

    private func batch(_ rows: [[String: Any]], best: [[String: Any]]? = nil, total: Int? = nil, cursor: Int = 7,
                       more: Bool = false) -> [String: Any] {
        var reply: [String: Any] = ["rows": rows, "cursor": cursor, "more": more, "stopped": false]
        if let best { reply["best"] = best; reply["total"] = total ?? rows.count }
        return reply
    }

    /// Under two characters nothing is asked and the results go at once; from two, FERB's `tasks.search` with the
    /// trimmed words and 50 a batch; the best matches and the newest rows are kept with the count FERB gave.
    // decision: APP-1182
    func testItSearchesFromTwoCharactersFiftyAtATime() async {
        let rpc = ScriptedRPC()
        rpc.replies["tasks.search"] = batch([task("a", name: "Send the lease to Maya")],
                                            best: [task("b", name: "The lease, in short")], total: 23, more: true)
        let store = FERBWindowStore(rpc: rpc)

        await store.searchHistory(" l ")
        XCTAssertTrue(rpc.params(of: "tasks.search").isEmpty)
        await store.searchHistory(" le ")
        let asked = rpc.params(of: "tasks.search")
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0]["text"] as? String, "le")
        XCTAssertEqual(asked[0]["limit"] as? Int, FERBWindowStore.searchBatch)
        XCTAssertNil(asked[0]["cursor"])
        XCTAssertEqual(store.found?.best.map(\.id), ["b"])
        XCTAssertEqual(store.found?.rows.map(\.id), ["a"])
        XCTAssertEqual(store.found?.count, 23)
        XCTAssertEqual(HistorySearch.heading(23), "23 found, newest first")
        XCTAssertEqual(HistorySearch.heading(1), "One found, newest first")

        await store.searchHistory("")
        XCTAssertNil(store.found, "an emptied box clears at once")
        XCTAssertFalse(store.searching)
    }

    /// Scrolling to the last row reads the next batch from the cursor FERB gave, after the rows shown, and keeps them
    /// shown meanwhile; with no more nothing is asked.
    // decision: APP-1182
    func testTheNextBatchGoesOnFromTheCursor() async {
        let rpc = ScriptedRPC()
        rpc.queue("tasks.search", [
            batch([task("a", name: "Lease one")], best: [], cursor: 900, more: true),
            batch([task("b", name: "Lease two", hoursAgo: 30)], cursor: 400, more: false),
        ])
        let store = FERBWindowStore(rpc: rpc)
        await store.searchHistory("lease")
        XCTAssertEqual(store.found?.rows.map(\.id), ["a"])
        await store.searchMore()
        let asked = rpc.params(of: "tasks.search")
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(asked[1]["cursor"] as? Int, 900)
        XCTAssertEqual(asked[1]["text"] as? String, "lease")
        XCTAssertEqual(store.found?.rows.map(\.id), ["a", "b"])
        await store.searchMore()
        XCTAssertEqual(rpc.params(of: "tasks.search").count, 2, "the end: nothing more asked")
    }

    /// A batch FERB's budget stopped before it found anything leaves no row to scroll to: the next is read at once.
    // decision: APP-1182
    func testAnEmptyStoppedBatchGoesOnByItself() async {
        let rpc = ScriptedRPC()
        rpc.queue("tasks.search", [
            batch([], best: [], cursor: 900, more: true),
            batch([task("a", name: "Lease one", hoursAgo: 900)], cursor: 10, more: false),
        ])
        let store = FERBWindowStore(rpc: rpc)
        await store.searchHistory("lease")
        XCTAssertEqual(store.found?.rows.map(\.id), ["a"])
        XCTAssertEqual(rpc.params(of: "tasks.search").count, 2)
    }

    /// Each keystroke starts a new search; an earlier one's answer that comes after is dropped, and the last results
    /// stay shown until the new ones come.
    // decision: APP-1182
    func testAnEarlierSearchsLateAnswerIsDropped() async {
        let rpc = HeldRPC()
        let store = FERBWindowStore(rpc: rpc)
        let first = Task { await store.searchHistory("le") }
        await rpc.arrived(1)
        let second = Task { await store.searchHistory("lea") }
        await rpc.arrived(2)
        rpc.answer(1, batch([task("old", name: "Leaves")], best: []))
        await first.value
        XCTAssertNil(store.found, "the answer to “le” came after “lea” was asked")
        XCTAssertTrue(store.searching)
        rpc.answer(2, batch([task("new", name: "The lease")], best: []))
        await second.value
        XCTAssertEqual(store.found?.rows.map(\.id), ["new"])
        XCTAssertFalse(store.searching)

        // the results stay while the next search is on its way
        let third = Task { await store.searchHistory("leas") }
        await rpc.arrived(3)
        XCTAssertEqual(store.found?.rows.map(\.id), ["new"])
        rpc.answer(3, batch([task("newer", name: "The lease")], best: []))
        await third.value
        XCTAssertEqual(store.found?.rows.map(\.id), ["newer"])
    }

    /// A failed search leaves the problem line and no results: never "nothing found".
    // decision: APP-1182
    func testAFailedSearchIsNotNothingFound() async {
        let rpc = ScriptedRPC()
        rpc.failFirst["tasks.search"] = 1
        let store = FERBWindowStore(rpc: rpc)
        await store.searchHistory("lease")
        XCTAssertNil(store.found)
        XCTAssertNotNil(store.problem)
        XCTAssertFalse(store.searching)
    }

    /// A found request older than the pages History loaded opens: `tasks.list {task_id}` reads it.
    // decision: APP-1182
    func testAFoundRequestOlderThanTheLoadedPagesOpens() async {
        let rpc = ScriptedRPC()
        rpc.replies["tasks.list"] = ["tasks": [task("old", name: "The lease from last year", hoursAgo: 9000)], "more": false]
        let store = FERBWindowStore(rpc: rpc)
        XCTAssertNil(store.request("old"))
        await store.readRequest("old")
        XCTAssertEqual(store.request("old")?.name, "The lease from last year")
        let asked = rpc.params(of: "tasks.list").last
        XCTAssertEqual(asked?["task_id"] as? String, "old")
        XCTAssertEqual(asked?["cards"] as? Bool, true)
    }

    /// History and Today ask for each row's sites and thing; a row reads them, and an older daemon's row without them
    /// reads as none.
    // decision: APP-1183
    func testRowsCarryTheirThingAndSites() async {
        let rpc = ScriptedRPC()
        var paid = task("paid", name: "The electricity bill")
        paid["sites"] = ["northgrid.example", "mail.example"]
        paid["thing"] = ["kind": "receipt", "amount": "$84"]
        rpc.replies["tasks.list"] = ["tasks": [paid, task("plain", name: "Morning brief")], "more": false]
        let store = FERBWindowStore(rpc: rpc)
        await store.loadTasks()
        XCTAssertEqual(rpc.params(of: "tasks.list").first?["cards"] as? Bool, true)
        XCTAssertEqual(store.tasks.first?.sites, ["northgrid.example", "mail.example"])
        XCTAssertEqual(store.tasks.first?.thing, .receipt("$84"))
        XCTAssertEqual(store.tasks.last?.sites, [])
        XCTAssertNil(store.tasks.last?.thing)
    }

    /// Each kind of thing FERB sends is drawn as the lab's: a booking its weekday and date, a reminder its hour.
    // decision: APP-1183
    func testThingsAreDrawnAsTheLabs() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_US")
        let at = WindowTime.parse("2026-12-10T20:00:00+00:00")
        XCTAssertEqual(Thing(.booking(at), calendar: calendar, locale: locale), .booking(day: "THU", date: "10"))
        XCTAssertEqual(Thing(.reminder(at), calendar: calendar, locale: locale), .reminder("8:00", "PM"))
        XCTAssertEqual(Thing(TaskThing(["kind": "document", "type": "PDF"])!), .document("PDF"))
        XCTAssertEqual(Thing(TaskThing(["kind": "letter"])!), .letter)
        XCTAssertEqual(Thing(TaskThing(["kind": "picture", "path": "/x/a.png"])!), .photo("/x/a.png"))
        XCTAssertEqual(Thing(TaskThing(["kind": "something new"])!), .brief)
        XCTAssertNil(TaskThing(nil))
    }

    /// A site's own icon is asked for once (FERB's `sites.icon`), kept while the app runs, and none comes for what
    /// isn't a site's name.
    // decision: APP-1183
    func testASitesIconIsAskedOnceAndKept() async {
        let rpc = ScriptedRPC()
        let png = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.orange.setFill()
            rect.fill()
            return true
        }
        let data = NSBitmapImageRep(data: png.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        rpc.replies["sites.icon"] = ["host": "github.com", "icon": data.base64EncodedString()]
        let icons = SiteIcons()
        let load = FERBWindowStore.siteIcon(rpc)
        var asked: [String] = []
        icons.loader = { host in asked.append(host); return await load(host) }
        icons.want("https://GitHub.com/x")
        icons.want("github.com")
        icons.want("not a site")
        let until = Date().addingTimeInterval(2)
        while icons.image("github.com") == nil && Date() < until { await Task.yield() }
        XCTAssertNotNil(icons.image("github.com"))
        XCTAssertEqual(asked, ["github.com"])
        XCTAssertEqual(rpc.params(of: "sites.icon").first?["host"] as? String, "github.com")
    }

    /// A found row says its day: "Today", a weekday within the week, else the date.
    // decision: APP-1161
    func testAFoundRowSaysItsDay() {
        let day = 86_400.0
        XCTAssertEqual(PlaceTime.short(now.addingTimeInterval(-3600), now: now), "Today")
        let twoDays = now.addingTimeInterval(-2 * day)
        XCTAssertEqual(PlaceTime.short(twoDays, now: now), twoDays.formatted(.dateTime.weekday(.abbreviated)))
        let earlier = now.addingTimeInterval(-20 * day)
        let expected = Calendar.current.isDate(earlier, equalTo: now, toGranularity: .year)
            ? earlier.formatted(.dateTime.day().month(.abbreviated))
            : earlier.formatted(.dateTime.day().month(.abbreviated).year())
        XCTAssertEqual(PlaceTime.short(earlier, now: now), expected)
    }

    /// Where his words stand in a row's text, to set in bold: at a word's start, in any case and accents.
    // decision: APP-1161
    func testTheWordsFoundAreAtAWordsStart() {
        XCTAssertNotNil(HistorySearch.range(of: "lease", in: "Compare the LEASES"))
        XCTAssertNil(HistorySearch.range(of: "lease", in: "Reply to Sam, please"))
        XCTAssertNotNil(HistorySearch.range(of: "cafe", in: "Book the café"))
    }
}

/// `tasks.search` calls held until the test answers each, in any order (the n-th call answered by `answer(n, …)`).
private final class HeldRPC: DaemonRPCTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var count = 0

    func call(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            count += 1
            waiting[count] = continuation
            lock.unlock()
        }
    }

    func call(_ method: String, params: [String: Any], wait seconds: Int) async throws -> [String: Any] {
        try await call(method, params: params)
    }

    func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { $0.finish() }
    }

    /// Waits (yielding, never sleeping) until `n` calls have arrived.
    func arrived(_ n: Int) async {
        while true {
            lock.lock()
            let seen = count
            lock.unlock()
            if seen >= n { return }
            await Task.yield()
        }
    }

    func answer(_ n: Int, _ reply: [String: Any]) {
        lock.lock()
        let continuation = waiting.removeValue(forKey: n)
        lock.unlock()
        continuation?.resume(returning: reply)
    }
}
