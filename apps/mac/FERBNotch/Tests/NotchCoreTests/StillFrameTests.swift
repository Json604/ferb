import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore

/// FERB's window shows a running task's picture as one still frame, never live video (owner, 2026-12-05): APP-406 hides
/// the live pictures from screen sharing and recordings only in the popovers and the floating player, and the window
/// is recorded like any other. Drawn off screen; the daemon is scripted.
@MainActor
final class StillFrameTests: XCTestCase {
    private func show(_ view: some View, for seconds: Double) {
        let host = NSHostingView(rootView: view.frame(width: 27, height: 27))
        host.frame = CGRect(x: 0, y: 0, width: 27, height: 27)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        window.contentView = nil
    }

    private func previewCalls(_ rpc: ScriptedRPC) -> Int { rpc.calls.filter { $0.0 == "tasks.preview" }.count }

    // decision: APP-1208, APP-406
    func testTheWindowsPictureAsksForOneFrameAndNoMore() {
        let rpc = ScriptedRPC()
        // a daemon that would send a new frame at once, every time it is asked
        rpc.replies["tasks.preview"] = ["image": TaskCirclesShotsTests.inventedFrame(tint: .systemBlue), "seq": 1,
                                        "state": "working", "fresh": true, "age_ms": 0]
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("StillFrame"))
        model.runningTasks = ["t-1": "Compare three boiler quotes"]
        let preview = model.preview(task: "t-1")
        show(TaskStillFrame(preview: preview), for: 1.0)
        XCTAssertEqual(previewCalls(rpc), 1, "one frame as it appears, then nothing more")
        XCTAssertNil(preview.image, "the still frame starts no live loop")
    }

    // decision: APP-1208, APP-406
    func testOneAskBringsOneFrame() async {
        let rpc = ScriptedRPC()
        rpc.replies["tasks.preview"] = ["image": TaskCirclesShotsTests.inventedFrame(tint: .systemBlue), "seq": 1]
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("StillFrameOne"))
        let frame = await model.preview(task: "t-1").stillFrame()
        XCTAssertEqual(frame?.size, CGSize(width: 320, height: 200))
    }

    // decision: APP-1208, APP-406
    func testItTakesTheFrameTheNotchAlreadyHasWithoutAsking() {
        let rpc = ScriptedRPC()
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("StillFrameShown"))
        model.runningTasks = ["t-1": "Compare three boiler quotes"]
        let preview = model.preview(task: "t-1")
        preview.image = NSImage(data: Data(base64Encoded: TaskCirclesShotsTests.inventedFrame(tint: .systemGreen))!)
        show(TaskStillFrame(preview: preview), for: 0.5)
        XCTAssertEqual(previewCalls(rpc), 0)
    }

    // decision: APP-1208, APP-406
    func testTodaysRowAsksNothingWhileFerbDoesNotAnswer() {
        let rpc = ScriptedRPC()
        rpc.replies["tasks.preview"] = ["image": TaskCirclesShotsTests.inventedFrame(tint: .systemBlue), "seq": 1]
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("StillFrameSilent"))
        model.runningTasks = ["t-1": "Compare three boiler quotes"]
        show(TaskStillFrame(preview: model.preview(task: "t-1"), active: false), for: 0.5)
        XCTAssertEqual(previewCalls(rpc), 0)
    }
}
