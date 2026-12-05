import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// The running tasks' round pictures by "N active tasks" each take a click anywhere on them (owner, 2026-12-05: "the
/// other box is not clickbale"). A frame filling a round picture spilled past it, invisibly, and the spill took the
/// clicks meant for the picture beside it (and just past it), opening nothing. Clicks go through AppKit's own event
/// dispatch (posted to the app's queue and sent by NSApp, as a real click is), never through the owner's input.
@MainActor
final class TaskCirclesClickTests: XCTestCase {
    private func click(_ window: NSWindow, at point: NSPoint) throws {
        for (type, number) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 2)] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.windowNumber, context: nil,
                                                         eventNumber: number, clickCount: 1,
                                                         pressure: type == .leftMouseDown ? 1 : 0))
            NSApp.postEvent(event, atStart: false)
        }
        let end = Date().addingTimeInterval(0.5)
        while Date() < end, let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02),
                                                         inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }

    /// The popovers shown, by where each stands.
    private func popovers() -> [Int] {
        NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
            .map { Int($0.frame.minX) }
    }

    private func row(_ tasks: [(String, String)]) throws -> (NotchModel, NSPanel) {
        _ = NSApplication.shared
        guard NSScreen.screens.first != nil else { throw XCTSkip("Needs a display") }
        if (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true {
            throw XCTSkip("The screen is locked")
        }
        let rpc = PerTaskPreviewRPC()
        let tints: [NSColor] = [.systemBlue, .systemGreen, .systemOrange]
        for (index, task) in tasks.enumerated() { rpc.frames[task.0] = TaskCirclesShotsTests.inventedFrame(tint: tints[index]) }
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("CirclesClick"))
        model.runningTasks = Dictionary(uniqueKeysWithValues: tasks)
        model.expand()
        let host = NSHostingView(rootView: TaskActivityBubble(model: model).frame(width: 200, height: 40, alignment: .leading))
        host.frame = CGRect(x: 0, y: 0, width: 200, height: 40)
        final class Key: NSPanel { override var canBecomeKey: Bool { true } }
        let panel = Key(contentRect: CGRect(x: 300, y: 300, width: 200, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.orderFrontRegardless()
        panel.makeKey()
        addTeardownBlock {
            model.dismissPreviewPopovers()
            panel.orderOut(nil)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        // each picture with its frame (wider than the circle, as a window's is), as the live loop shows it
        TaskCirclesShotsTests.showFrames(model)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (model, panel)
    }

    // decision: APP-900
    // decision: APP-1216
    func testEveryPartOfEachRoundPictureOpensItsOwnTask() throws {
        let (model, panel) = try row([("t-a", "Compare three boiler quotes"), ("t-b", "A gift for Maya under $40")])
        // the pictures are 27 points, the second 6 points over the first (21...48); the row is 40 high
        var opened: [Double: [Int]] = [:]
        for x in [3.0, 8, 13, 18, 24, 30, 36, 42, 46, 52] {
            try click(panel, at: NSPoint(x: x, y: 20))
            opened[x] = popovers()
            model.dismissPreviewPopovers()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        let first = try XCTUnwrap(opened[3]?.first, "the first picture opens its task")
        let second = try XCTUnwrap(opened[46]?.first, "the second picture opens its task")
        XCTAssertNotEqual(first, second)
        for x in [3.0, 8, 13, 18] { XCTAssertEqual(opened[x], [first], "x \(x): the first picture") }
        for x in [24.0, 30, 36, 42, 46] { XCTAssertEqual(opened[x], [second], "x \(x): the second picture") }
        XCTAssertEqual(opened[52], [], "past the pictures nothing opens")
    }

    /// A window's whole drawing (its frame view: a popover's chrome and arrow too), as an image.
    private func image(of window: NSWindow) -> NSImage? {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    /// The work row with the second task's short view open, as it stands on screen: the row's panel and the popover
    /// drawn where each is (FERB_CIRCLES_SHOTS names the folder).
    // decision: APP-900
    // decision: APP-1216
    func testAShortViewOpenOnItsPicture() throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_CIRCLES_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_CIRCLES_SHOTS")
        }
        _ = NSApplication.shared
        guard NSScreen.screens.first != nil else { throw XCTSkip("Needs a display") }
        let rpc = PerTaskPreviewRPC()
        let tasks = [("t-a", "Compare three boiler quotes"), ("t-b", "A gift for Maya under $40")]
        for (index, task) in tasks.enumerated() {
            rpc.frames[task.0] = TaskCirclesShotsTests.inventedFrame(tint: [NSColor.systemBlue, .systemGreen][index])
        }
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("CirclesShortView"))
        model.runningTasks = Dictionary(uniqueKeysWithValues: tasks)
        model.taskActivities["t-b"] = [TaskActivity(title: "Looking through giftly.example")]
        model.expand()
        let second = model.taskItems.filter(\.isUnderway)[1].id
        let size = CGSize(width: ChatSide.width, height: 44)
        let row = WorkRowView(model: model, opened: second)
            .padding(.horizontal, Metric.chatSide)
            .frame(width: size.width + 2 * Metric.chatSide, height: size.height)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: row)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(x: 0, y: 0, width: size.width + 2 * Metric.chatSide, height: size.height)
        let panel = NSPanel(contentRect: CGRect(x: 300, y: 500, width: host.frame.width, height: host.frame.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .black
        panel.contentView = host
        panel.orderFrontRegardless()
        addTeardownBlock {
            model.dismissPreviewPopovers()
            panel.orderOut(nil)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        TaskCirclesShotsTests.showFrames(model)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let popover = try XCTUnwrap(NSApp.windows.first {
            $0.isVisible && String(describing: type(of: $0)).contains("Popover")
        }, "the short view opened")
        // one picture: the union of both windows, over the notch's black, each where it stands
        let union = panel.frame.union(popover.frame).insetBy(dx: -16, dy: -16)
        let canvas = NSImage(size: union.size)
        canvas.lockFocus()
        NSColor.black.setFill()
        CGRect(origin: .zero, size: union.size).fill()
        for window in [panel, popover] {
            guard let picture = image(of: window) else { continue }
            picture.draw(in: CGRect(origin: CGPoint(x: window.frame.minX - union.minX, y: window.frame.minY - union.minY),
                                    size: window.frame.size))
        }
        canvas.unlockFocus()
        let tiff = try XCTUnwrap(canvas.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("task-circles--second-short-view-open.png"))
    }

    /// "+N" is a third round bubble in the pictures' stack (owner, 2026-12-05: "no +x, i want a bubble to show +x - not
    /// another number box"): 27 points, 6 over the second picture (42...69), and all of it opens the other tasks' list.
    // decision: APP-900
    // decision: APP-1229
    func testPlusNOpensTheOtherTasks() throws {
        let (model, panel) = try row([("t-a", "Compare three boiler quotes"), ("t-b", "A gift for Maya under $40"),
                                      ("t-c", "Renew the parking permit")])
        // where it lies over the second picture, its middle, and near its far edge
        for x in [45.0, 55, 66] {
            try click(panel, at: NSPoint(x: x, y: 20))
            XCTAssertEqual(popovers().count, 1, "x \(x): +1 opens the other running tasks")
            model.dismissPreviewPopovers()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        // past the round bubble nothing opens: it is a circle the pictures' size, not a wider box
        try click(panel, at: NSPoint(x: 74, y: 20))
        XCTAssertEqual(popovers(), [], "past +1 nothing opens")
    }
}
