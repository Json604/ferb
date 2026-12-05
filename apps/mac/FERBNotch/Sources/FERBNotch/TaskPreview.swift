import AppKit
import SwiftUI
import FerbKit
import NotchCore

/// Whether previews may be asked for now, shared by every preview loop (kb area app): nobody can see one while the
/// displays sleep, the screen is locked or another user's session is in front; and once the daemon refuses
/// `tasks.preview` (not FERB.app, or a daemon from before previews) nobody asks again until it connects anew.
@MainActor
final class PreviewAccess: ObservableObject {
    @Published private(set) var gate = PreviewGate()
    @Published private(set) var refusal: PreviewRefusal?
    private var observers: [NSObjectProtocol] = []

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        func watch(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping (inout PreviewGate) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { change(&self.gate) } }
            })
        }
        watch(workspace, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true }
        watch(workspace, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false }
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        watch(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }
        let distributed = DistributedNotificationCenter.default()
        watch(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        watch(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }
    }

    func refused(_ refusal: PreviewRefusal) { self.refusal = refusal }
    /// The daemon connected again (it may have been updated): previews are asked for again.
    func reconnected() { if refusal != nil { refusal = nil } }
}

/// One backpressured capture loop shared by the thumbnail, popover and detached player, for a task or one step of it
/// (`worker`: a card row's step task id).
@MainActor
final class TaskPreview: ObservableObject {
    /// The frame shown. Set only by the loop below (and by the shot tests, which draw with no loop running).
    @Published internal(set) var image: NSImage?
    /// The latest answer: what FERB is doing now, drawn over the frozen frame.
    @Published private(set) var answer: PreviewAnswer?
    @Published private(set) var status = "Waiting for a visual task…"
    /// The daemon's number for the frame shown (DMN-407, APP-799), sent back as `have`: an unchanged frame isn't sent again.
    private var shownSeq: Int?
    private var readers = 0
    private var job: Task<Void, Never>?
    private let rpc: any DaemonRPCTransport
    let taskID: String
    let worker: String?
    let access: PreviewAccess

    init(rpc: any DaemonRPCTransport, taskID: String, worker: String? = nil, access: PreviewAccess) {
        self.rpc = rpc
        self.taskID = taskID
        self.worker = worker
        self.access = access
    }

    /// The line over the frame (APP-404), or why there is no live picture.
    var overlay: String? {
        if let refusal = access.refusal { return refusal.text }
        return answer?.overlay
    }

    func acquire() {
        readers += 1
        guard job == nil else { return }
        job = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // Nobody could see it: ask for nothing (no capture) until they can.
                guard self.access.refusal == nil, self.access.gate.mayCapture else {
                    if let refusal = self.access.refusal { self.status = refusal.text }
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    continue
                }
                var params: [String: Any] = ["task_id": self.taskID]
                if let worker = self.worker { params["worker"] = worker }
                if self.image != nil, let shown = self.shownSeq { params["have"] = shown }
                do {
                    let frame = try await self.rpc.call("tasks.preview", params: params)
                    guard !Task.isCancelled else { return }
                    let answer = PreviewAnswer(frame)
                    // decoded whole off the main thread; only a frame the app doesn't have yet comes with its image
                    if let encoded = frame["image"] as? String,
                       let decoded = await Task.detached(priority: .userInitiated, operation: {
                           PreviewFrame.decode(base64: encoded)
                       }).value {
                        guard !Task.isCancelled else { return }
                        self.image = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
                        self.shownSeq = answer.seq
                    } else if answer.dropsLastFrame {
                        self.image = nil
                        self.shownSeq = nil
                    }                           // otherwise the last frame stays, frozen, with the line over it
                    // published only when what it shows changed: a busy retry every 200 ms redraws nothing (APP-799)
                    if self.answer?.overlay != answer.overlay || self.answer?.state != answer.state
                        || self.answer?.emptyText != answer.emptyText { self.answer = answer }
                    let status = self.image == nil ? answer.emptyText : (answer.overlay ?? "Live")
                    if self.status != status { self.status = status }
                    let delay = answer.nextRequestDelay
                    if delay == .zero { await Task.yield() } else { try await Task.sleep(for: delay) }
                } catch {
                    guard !Task.isCancelled else { return }
                    if let code = (error as? DaemonRPCError)?.code, let refusal = PreviewRefusal(code: code) {
                        self.access.refused(refusal)
                        self.status = refusal.text
                        continue
                    }
                    // A brief failure keeps the last frame.
                    self.status = "Live preview unavailable"
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    func release() {
        readers = max(0, readers - 1)
        if readers == 0 { stop() }
    }

    /// One frame, never a stream (TaskStillFrame): the frame the live loop shows now, else one `tasks.preview` asked
    /// for once. Nothing while nobody could see it (APP-407) or the daemon refuses previews.
    func stillFrame() async -> NSImage? {
        if let image { return image }
        guard access.refusal == nil, access.gate.mayCapture else { return nil }
        var params: [String: Any] = ["task_id": taskID]
        if let worker { params["worker"] = worker }
        do {
            let frame = try await rpc.call("tasks.preview", params: params)
            guard let encoded = frame["image"] as? String,
                  let decoded = await Task.detached(priority: .userInitiated, operation: {
                      PreviewFrame.decode(base64: encoded)
                  }).value else { return nil }
            return NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
        } catch {
            if let code = (error as? DaemonRPCError)?.code, let refusal = PreviewRefusal(code: code) { access.refused(refusal) }
            return nil
        }
    }

    func stop() {
        job?.cancel()
        job = nil
        image = nil
        shownSeq = nil
        answer = nil
    }
}

struct TaskVideoView: View {
    @ObservedObject var preview: TaskPreview
    @ObservedObject private var access: PreviewAccess
    var compact = false
    var active = true
    @State private var subscribed = false
    /// The window showing it isn't covered (kb area app: capture only while someone can see it).
    @State private var windowVisible = true

    init(preview: TaskPreview, compact: Bool = false, active: Bool = true) {
        self.preview = preview
        self.access = preview.access
        self.compact = compact
        self.active = active
    }

    var body: some View {
        // The frame lies over the black, so the view is never larger than the place it is given. In a ZStack beside
        // the black, a frame filling a round picture made the view as wide as the frame: that spill, invisible past the
        // circle, took the clicks meant for the round picture beside it and opened nothing.
        Color.black
        .overlay {
            if let image = preview.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: compact ? .fill : .fit)
                // a picture that stopped moving keeps its last frame, dimmed, under its line (re.notch.watch, "Frozen")
                if !compact, preview.overlay != nil { Color.black.opacity(0.45) }
            } else if compact {
                Spinner(size: 11, color: Tone.textDim)          // the kit's spinner before the first frame
            } else {
                Text(preview.status).ink(.note, .dim)             // FERB's words on the picture's black, never an error
                    .multilineTextAlignment(.center).padding(Space.m)
            }
        }
        .overlay(alignment: .bottom) {
            // What FERB is doing now, over its last frame of this window (APP-404).
            if !compact, preview.image != nil, let line = preview.overlay {
                Text(line)
                    .font(.system(size: 11, weight: .medium)).lineLimit(2)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.black.opacity(0.72), in: Capsule())
                    .padding(8)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .background(WindowVisibilityReader { visible in
            windowVisible = visible
            subscribe(active && visible)
        })
        .onAppear { subscribe(active && windowVisible) }
        .onChange(of: active) { _, value in subscribe(value && windowVisible) }
        .onDisappear { subscribe(false) }
        .accessibilityLabel(preview.overlay ?? preview.status)
    }

    private func subscribe(_ value: Bool) {
        guard subscribed != value else { return }
        subscribed = value
        if value { preview.acquire() } else { preview.release() }
    }
}

/// A running task's picture in FERB's window (Today's rows, a request's page): one still frame, never live video
/// (owner, 2026-12-05). APP-406 keeps the live pictures out of screen sharing and recordings only in the popovers and
/// the floating player; the window is shared and recorded like any window, so it shows the frame there was when it
/// appeared and asks for no more. With no frame yet it asks again every few seconds while its window shows, until one
/// comes. The notch's circles, the popovers and the floating player stay live (TaskVideoView, APP-403).
struct TaskStillFrame: View {
    let preview: TaskPreview
    /// Whether it may ask at all (Today's rows: not while FERB doesn't answer).
    var active = true
    @State private var image: NSImage?
    @State private var windowVisible = true

    /// How long it waits before asking again while it has no frame.
    static let retry: Duration = .seconds(3)

    var body: some View {
        Color.black
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Spinner(size: 11, color: Tone.textDim)      // the kit's spinner before the first frame
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .background(WindowVisibilityReader { windowVisible = $0 })
            .task(id: "\(preview.taskID) \(preview.worker ?? "") \(active)") {
                guard active, image == nil else { return }
                // the first ask as it appears; again only while it has none and its window shows
                var first = true
                while image == nil, !Task.isCancelled {
                    if first || windowVisible { image = await preview.stillFrame() }
                    first = false
                    if image != nil { return }
                    do { try await Task.sleep(for: Self.retry) } catch { return }
                }
            }
            .accessibilityLabel(image == nil ? "Waiting for a visual task…" : "A still picture of FERB’s work")
    }
}

/// APP-891: reports whether this view is on screen now: in a window that is visible, and inside what its scroll view
/// shows (a transcript row scrolled out of view, or taken out of the list, is not). Reported on change only, after the
/// layout pass that changed it.
struct OnScreenReader: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.changed = changed
        return view
    }
    func updateNSView(_ nsView: Reader, context: Context) { nsView.changed = changed }
    static func dismantleNSView(_ nsView: Reader, coordinator: ()) { nsView.gone() }

    final class Reader: NSView {
        var changed: ((Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private var last: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers = []
            if let window {
                let center = NotificationCenter.default
                observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window,
                                                    queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
                if let clip = enclosingScrollView?.contentView {
                    clip.postsBoundsChangedNotifications = true
                    observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip,
                                                        queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.report() }
                    })
                }
            }
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        /// On screen now: a visible window, not hidden, and some of it inside every clip view around it.
        var onScreen: Bool {
            guard let window, window.isVisible, window.occlusionState.contains(.visible),
                  !isHiddenOrHasHiddenAncestor else { return false }
            return !visibleRect.isEmpty
        }

        func report() { tell(onScreen) }

        /// Taken out of its window for good.
        func gone() { tell(false) }

        private func tell(_ visible: Bool) {
            guard visible != last else { return }
            last = visible
            let changed = changed
            DispatchQueue.main.async { changed?(visible) }
        }

        deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
    }
}

/// Reports whether the window holding this view is visible on screen (not covered by other windows, not ordered out).
struct WindowVisibilityReader: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.changed = changed
        return view
    }
    func updateNSView(_ nsView: Reader, context: Context) { nsView.changed = changed }

    final class Reader: NSView {
        var changed: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?
        private var last: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                              object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        private func report() {
            guard let window else { return }
            let visible = window.occlusionState.contains(.visible)
            guard visible != last else { return }
            last = visible
            let changed = changed
            DispatchQueue.main.async { changed?(visible) }
        }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}
