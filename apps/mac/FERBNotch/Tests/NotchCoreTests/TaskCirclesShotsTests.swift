import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// The running tasks' round pictures by "N active tasks" (APP-900), drawn off screen at the chat's width over the
/// notch's black, with an invented frame in each picture. Written only when FERB_CIRCLES_SHOTS names a folder.
@MainActor
final class TaskCirclesShotsTests: XCTestCase {
    /// An invented page, as a preview frame would show one: a site's bar, a heading, lines and a button.
    static func inventedFrame(tint: NSColor) -> String {
        let image = NSImage(size: CGSize(width: 320, height: 200), flipped: true) { rect in
            NSColor(white: 0.98, alpha: 1).setFill(); rect.fill()
            NSColor(white: 0.92, alpha: 1).setFill(); CGRect(x: 0, y: 0, width: 320, height: 30).fill()
            tint.setFill(); NSBezierPath(ovalIn: CGRect(x: 10, y: 8, width: 14, height: 14)).fill()
            NSColor(white: 0.2, alpha: 1).setFill(); CGRect(x: 20, y: 48, width: 150, height: 12).fill()
            NSColor(white: 0.75, alpha: 1).setFill()
            for (index, width) in [260, 230, 190].enumerated() { CGRect(x: 20, y: 72 + index * 16, width: width, height: 7).fill() }
            tint.setFill(); NSBezierPath(roundedRect: CGRect(x: 20, y: 130, width: 90, height: 26), xRadius: 5, yRadius: 5).fill()
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return "" }
        return png.base64EncodedString()
    }

    /// A model with these tasks running, each with its invented frame.
    func model(_ name: String, tasks: [(String, String)]) -> NotchModel {
        let rpc = PerTaskPreviewRPC()
        let tints: [NSColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPink]
        for (index, task) in tasks.enumerated() { rpc.frames[task.0] = Self.inventedFrame(tint: tints[index % tints.count]) }
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("Circles-" + name))
        model.runningTasks = Dictionary(uniqueKeysWithValues: tasks)
        model.expand()
        return model
    }

    static let three = [("t-boiler", "Compare three boiler quotes"), ("t-gift", "A gift for Maya under $40"),
                        ("t-permit", "Renew the parking permit")]

    /// The notch's live loop would have its frames by now; off screen nobody can see it (APP-407), so each picture is
    /// given its task's invented frame once the view is up.
    static func showFrames(_ model: NotchModel) {
        guard let rpc = model.rpc as? PerTaskPreviewRPC else { return }
        for item in model.taskItems {
            if let frame = rpc.frames[item.backendID ?? item.id], let data = Data(base64Encoded: frame) {
                model.preview(for: item).image = NSImage(data: data)
            }
        }
    }

    private func draw<V: View>(_ view: V, _ name: String, model: NotchModel) throws {
        let root = VStack(spacing: 0) { Color.clear.frame(height: 34); view }
            .frame(width: ChatSide.width).padding(Metric.chatSide)
            .environment(\.colorScheme, .dark).background(Color.black)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = host
        for step in 0..<2 {
            if step == 1 { Self.showFrames(model) }
            let until = Date().addingTimeInterval(0.5)
            while Date() < until {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            }
        }
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.bounds.height, 1, name)
        defer { window.contentView = nil }
        guard let dir = ProcessInfo.processInfo.environment["FERB_CIRCLES_SHOTS"], !dir.isEmpty else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    // decision: APP-900
    func testTheWorkRowsRoundPictures() throws {
        let two = model("two", tasks: Array(Self.three.prefix(2)))
        try draw(WorkRowView(model: two), "task-circles--two-running", model: two)
        let three = model("three", tasks: Self.three)
        try draw(WorkRowView(model: three), "task-circles--three-running", model: three)
        // the pointer on the second picture: in front, a little larger, its name above it
        let hoverTwo = model("hover-two", tasks: Array(Self.three.prefix(2)))
        let second = hoverTwo.taskItems.filter(\.isUnderway)[1].id
        try draw(WorkRowView(model: hoverTwo, pointing: second), "task-circles--two-running-second-hovered", model: hoverTwo)
        let hoverThree = model("hover-three", tasks: Self.three)
        try draw(WorkRowView(model: hoverThree, pointing: hoverThree.taskItems.filter(\.isUnderway)[1].id),
                 "task-circles--three-running-second-hovered", model: hoverThree)
        let hoverFirst = model("hover-first", tasks: Array(Self.three.prefix(2)))
        try draw(WorkRowView(model: hoverFirst, pointing: hoverFirst.taskItems.filter(\.isUnderway)[0].id),
                 "task-circles--two-running-first-hovered", model: hoverFirst)
    }
}

/// tasks.preview answers each task with its own invented frame.
final class PerTaskPreviewRPC: DaemonRPCTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _frames: [String: String] = [:]
    private var _calls: [String] = []
    var frames: [String: String] {
        get { lock.lock(); defer { lock.unlock() }; return _frames }
        set { lock.lock(); _frames = newValue; lock.unlock() }
    }
    /// The task ids tasks.preview was asked for, in order.
    var previewCalls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }

    func call(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        guard method == "tasks.preview", let task = params["task_id"] as? String else { return [:] }
        lock.lock(); _calls.append(task); let frame = _frames[task]; lock.unlock()
        guard let frame else { return ["state": "none"] }
        return ["image": frame, "seq": 1, "state": "working", "fresh": true, "age_ms": 0]
    }

    func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { _ in }
    }
}
