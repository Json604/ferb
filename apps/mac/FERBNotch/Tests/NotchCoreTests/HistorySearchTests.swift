import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// History's search (the redesign's re.window.history): what it asks FERB for, what it finds in what the owner asked
/// and what came back, and that a failed read is never shown as "nothing found".
@MainActor
final class HistorySearchTests: XCTestCase {
    private let day = 86_400.0
    private var now: Date { Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())! }

    private func task(_ id: String, _ status: String, name: String, goal: String? = nil, answer: String = "",
                      endedDaysAgo: Double) -> [String: Any] {
        let ended = now.addingTimeInterval(-endedDaysAgo * day)
        var row = WindowPlacesPagesTests.task(id, status, name: name, answer: answer, asked: ended.addingTimeInterval(-60),
                                              ended: ended)
        if let goal { row["goal"] = goal }
        return row
    }

    /// A search reads every request once, a page of 200 at a time from the newest (`tasks.list` with `before`), and
    /// keeps it: typing more words asks nothing again.
    // decision: APP-1161
    func testASearchReadsEveryPageOnce() async {
        let rpc = ScriptedRPC()
        let first = [task("a", "done", name: "Send the lease to Maya", endedDaysAgo: 1)]
        let second = [task("b", "done", name: "Morning brief", endedDaysAgo: 9)]
        rpc.queue("tasks.list", [["tasks": first, "more": true], ["tasks": second, "more": false]])
        let store = FERBWindowStore(rpc: rpc)

        await store.readEverything()
        await store.readEverything()

        let asked = rpc.params(of: "tasks.list")
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(asked[0]["limit"] as? Int, FERBWindowStore.searchPage)
        XCTAssertNil(asked[0]["before"])
        XCTAssertEqual(asked[1]["before"] as? String, first[0]["created_at"] as? String)
        XCTAssertEqual(store.everything?.map(\.id), ["a", "b"])
        XCTAssertFalse(store.readingEverything)
    }

    /// When History already holds the whole list, the search uses it and asks FERB nothing more.
    // decision: APP-1161
    func testAWholeListIsSearchedWithoutAskingAgain() async {
        let rpc = ScriptedRPC()
        rpc.replies["tasks.list"] = ["tasks": [task("a", "done", name: "Renew the parking permit", endedDaysAgo: 1)], "more": false]
        let store = FERBWindowStore(rpc: rpc)
        await store.loadTasks()
        await store.readEverything()
        XCTAssertEqual(rpc.params(of: "tasks.list").count, 1)
        XCTAssertEqual(store.everything?.map(\.id), ["a"])
    }

    /// It finds his words in what he asked (the name, the whole request) and in what came back, in any case and with
    /// or without accents; only what ended, newest first by when it ended.
    // decision: APP-1161
    func testItFindsWhatWasAskedAndWhatCameBack() {
        let rows = WindowPlacesPagesTests.rows([
            task("named", "done", name: "Compare the two lease drafts", endedDaysAgo: 2),
            task("asked", "done", name: "A plumber for Saturday", goal: "Find a plumber, the LEASE says the landlord pays",
                 endedDaysAgo: 3),
            task("answered", "failed", name: "Morning brief", answer: "Decide today: sign the lease by 5", endedDaysAgo: 0.1),
            task("running", "running", name: "Read the lease again", endedDaysAgo: 0.05),
            task("other", "done", name: "Tidy the Downloads folder", endedDaysAgo: 1),
            task("accent", "done", name: "Book the café for Friday", endedDaysAgo: 4),
        ])
        XCTAssertEqual(HistorySearch.found(" Lease ", in: rows).map(\.id), ["answered", "named", "asked"])
        XCTAssertEqual(HistorySearch.found("cafe", in: rows).map(\.id), ["accent"])
        XCTAssertEqual(HistorySearch.found("passport", in: rows).map(\.id), [])
        XCTAssertEqual(HistorySearch.found("lease", in: WindowPlacesPagesTests.rows([
            task("please", "done", name: "Reply to Sam", goal: "Reply to Sam, please", endedDaysAgo: 1),
            task("leases", "done", name: "Compare the leases", endedDaysAgo: 2),
        ])).map(\.id), ["leases"], "a word's start, never inside another word")
        XCTAssertEqual(HistorySearch.found("   ", in: rows).map(\.id), [])
        XCTAssertEqual(HistorySearch.heading(4), "Four found, newest first")
        XCTAssertEqual(HistorySearch.heading(1), "One found, newest first")
        XCTAssertEqual(HistorySearch.heading(23), "23 found, newest first")
    }

    /// A read that failed leaves nothing read and says why on the page's problem line; it is never "nothing found",
    /// and the next search reads again.
    // decision: APP-1161
    func testAFailedReadIsNotNothingFound() async {
        let rpc = ScriptedRPC()
        rpc.failFirst["tasks.list"] = 1
        rpc.replies["tasks.list"] = ["tasks": [task("a", "done", name: "Renew the parking permit", endedDaysAgo: 1)], "more": false]
        let store = FERBWindowStore(rpc: rpc)
        store.moreTasks = true
        await store.readEverything()
        XCTAssertNil(store.everything)
        XCTAssertNotNil(store.problem)
        XCTAssertFalse(store.readingEverything)
        await store.readEverything()
        XCTAssertEqual(store.everything?.map(\.id), ["a"])
    }

    /// What a search read stays current: each fresh read of the list's first page replaces the rows it holds and adds
    /// the new ones, and keeps the older ones; a list with no more pages is everything.
    // decision: APP-1161
    func testAFreshListKeepsWhatWasReadCurrent() async {
        let rpc = ScriptedRPC()
        let older = task("old", "done", name: "Photos from the weekend to Maya", endedDaysAgo: 9)
        rpc.queue("tasks.list", [
            ["tasks": [task("a", "running", name: "Renew the parking permit", endedDaysAgo: 1)], "more": true],
            ["tasks": [older], "more": false],
            ["tasks": [task("new", "done", name: "Send the lease to Maya", endedDaysAgo: 0.01),
                       task("a", "done", name: "Renew the parking permit", endedDaysAgo: 1)], "more": true],
        ])
        let store = FERBWindowStore(rpc: rpc)
        await store.readEverything()
        XCTAssertEqual(store.everything?.map(\.id), ["a", "old"])
        await store.loadTasks()
        XCTAssertEqual(store.everything?.map(\.id), ["new", "a", "old"])
        XCTAssertEqual(store.everything?.first { $0.id == "a" }?.status, "done")
        XCTAssertEqual(rpc.params(of: "tasks.list").count, 3)

        let page = WindowPlacesPagesTests.rows([task("x", "done", name: "Morning brief", endedDaysAgo: 0)])
        XCTAssertEqual(FERBWindowStore.freshened(store.everything ?? [], by: page, more: false).map(\.id), ["x"])
    }

    /// A found row says its day: "Today", a weekday within the week, else the date.
    // decision: APP-1161
    func testAFoundRowSaysItsDay() {
        XCTAssertEqual(PlaceTime.short(now.addingTimeInterval(-3600), now: now), "Today")
        let twoDays = now.addingTimeInterval(-2 * day)
        XCTAssertEqual(PlaceTime.short(twoDays, now: now), twoDays.formatted(.dateTime.weekday(.abbreviated)))
        let earlier = now.addingTimeInterval(-20 * day)
        let expected = Calendar.current.isDate(earlier, equalTo: now, toGranularity: .year)
            ? earlier.formatted(.dateTime.day().month(.abbreviated))
            : earlier.formatted(.dateTime.day().month(.abbreviated).year())
        XCTAssertEqual(PlaceTime.short(earlier, now: now), expected)
    }
}
