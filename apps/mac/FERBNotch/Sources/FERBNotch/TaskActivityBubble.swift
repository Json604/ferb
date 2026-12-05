import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// The running tasks by "N active tasks" (APP-900, superseding APP-899's ring: the owner kept the earlier circles, "i
/// wnat previous with your approached + adn exapn list"): at most two round live pictures with their amber outline and
/// dot, then "+N" as a third round bubble in the same stack (APP-1229) that opens the others as a plain list. A click on a picture shows its short view (the larger
/// picture, its line, Detach activity). Like a stack of faces in other apps (owner, 2026-12-05: "on hover its displays
/// and taeks the clik to open it too"): the picture under the pointer comes to the front, lit as an open one is, with
/// its task's name at once in a small label above it, and a click anywhere on any picture opens that task.
struct TaskActivityBubble: View {
    @ObservedObject var model: NotchModel
    /// The task whose short view is open.
    @State private var openedTaskID: String?
    @State private var listOpen = false
    /// The pointer is on "+N".
    @State private var moreHovered = false
    /// The pictures the pointer is over (two at once where they overlap): the one in front is the one pointed at.
    @State private var pointerOver: Set<String>

    /// `pointing`, `opened`: a task's picture drawn as under the pointer, or with its short view open (the shot tests).
    init(model: NotchModel, pointing: String? = nil, opened: String? = nil) {
        self.model = model
        _pointerOver = State(initialValue: pointing.map { [$0] } ?? [])
        _openedTaskID = State(initialValue: opened)
    }

    /// The round picture's size.
    static let size: CGFloat = 27

    /// A task waits for the owner while a question or a Yes of its own is open (`needs_user`, TaskItem).
    static func waits(_ item: TaskItem) -> Bool { item.status == "needs_user" }

    /// "Amazon order, waiting for you" / "Amazon order, paused" / "Amazon order, working".
    static func label(_ item: TaskItem) -> String {
        item.title + (waits(item) ? ", waiting for you" : item.isPaused ? ", paused" : ", working")
    }

    /// APP-891: a preview is shown once: a task whose card rows show their own live pictures on screen now has no
    /// picture here (the work row's count and time still count it); a request with one ask keeps its picture here only
    /// (APP-1180). A paused task keeps its picture as it was (APP-901).
    private var activeTasks: [TaskItem] {
        model.taskItems.filter { $0.isUnderway && !model.rowsShowPreview(of: $0.backendID ?? $0.id) }
    }
    private var featured: [TaskItem] { Array(activeTasks.prefix(2)) }
    private var remaining: [TaskItem] { Array(activeTasks.dropFirst(2)) }
    /// Live only while someone can see it (APP-403, APP-407): the notch open and not stepped aside.
    private var live: Bool { model.expanded && !model.isYielded }
    /// The picture pointed at: of those under the pointer, the one in front (the later one).
    private var pointed: String? { featured.last { pointerOver.contains($0.id) }?.id }

    var body: some View {
        // the kit's WorkRow: up to two round pictures laid over each other, then "+N" as one more round bubble of the
        // same size at the stack's end (APP-900; APP-1229: "no +x, i want a bubble to show +x - not another number box")
        HStack(spacing: -6) {
            ForEach(featured) { item in
                let lifted = pointed == item.id || openedTaskID == item.id
                taskButton(item, lifted: lifted).zIndex(lifted ? 1 : 0)
            }
            if !remaining.isEmpty { moreBubble }
        }
        .animation(Motion.hover, value: pointed)
        .animation(Motion.hover, value: openedTaskID)
        .onChange(of: activeTasks.map(\.id)) { _, ids in
            model.discardFinishedPreviews()
            if let openedTaskID, !ids.contains(openedTaskID) { self.openedTaskID = nil }
            pointerOver.formIntersection(ids)
            if remaining.isEmpty { listOpen = false }
        }
        .onChange(of: model.previewDismissalRevision) { _, _ in
            openedTaskID = nil
            listOpen = false
        }
        .onChange(of: model.expanded) { _, expanded in
            if !expanded { openedTaskID = nil; listOpen = false; pointerOver = []; moreHovered = false }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Task activity")
    }

    /// `lifted`: pointed at, or its short view open (the lab's lit circle, re.notch.watch): in front, a little larger.
    private func taskButton(_ item: TaskItem, lifted: Bool) -> some View {
        Button { openedTaskID = item.id } label: {
            // Live while visible (APP-403): not while the notch is closed or stepped aside for another window.
            RoundTaskPicture(preview: model.preview(for: item), active: live)
                // the whole round picture takes the click, and nothing outside it
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .scaleEffect(lifted ? 1.08 : 1)
        .ferbHover(pointing: true, label: "task picture") { inside in
            if inside { pointerOver.insert(item.id) } else { pointerOver.remove(item.id) }
        }
        // its name at once, above it and running leftwards from it (the pictures stand at the row's right, by View tasks),
        // while the pointer is on it (not while its short view, which says it, is open)
        .overlay(alignment: .topTrailing) {
            if pointed == item.id, openedTaskID != item.id {
                NameTag(text: item.title)
                    .offset(y: -(NameTag.height + NameTag.tail + 3))
                    .transition(.opacity)
            }
        }
        .popover(isPresented: Binding(get: { openedTaskID == item.id },
                                     set: { if !$0, openedTaskID == item.id { openedTaskID = nil } }), arrowEdge: .bottom) {
            TaskShortView(model: model, subject: PreviewSubject(taskID: item.id)) { openedTaskID = nil }
                .background(TaskPreviewWindow(model: model, hidesFromCapture: true))
        }
        .accessibilityLabel(Self.label(item))
    }

    /// "+N" (APP-1229): the other running tasks as one more round bubble in the stack, the pictures' size, solid so the
    /// picture under it never shows through, ringed in the notch's black as each face in a stack is; lit while the
    /// pointer is on it or its list is open. A click opens the others as a plain list (APP-900).
    // decision: APP-1229
    private var moreBubble: some View {
        let lit = listOpen || moreHovered
        return Button { withAnimation(Motion.quick) { listOpen.toggle() } } label: {
            Text("+\(remaining.count)").ink(.caption, weight: .medium, lit ? .primary : .dim).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: Metric.previewCircle, height: Metric.previewCircle)
                .background(Circle().fill(lit ? Tone.fill3 : Tone.fill1))
                .background(Circle().fill(Tone.floating))
                .overlay(Circle().strokeBorder(Color.black, lineWidth: 1.5))
                // the whole round bubble takes the click, and nothing outside it
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .scaleEffect(lit ? 1.08 : 1)
        .animation(Motion.hover, value: lit)
        .ferbHover(pointing: true, label: "more running tasks") { moreHovered = $0 }
        .help("Show the other running tasks")
        .accessibilityLabel("\(remaining.count) more running \(remaining.count == 1 ? "task" : "tasks")")
        .popover(isPresented: $listOpen, arrowEdge: .bottom) {
            otherTasks
                .background(TaskPreviewWindow(model: model, hidesFromCapture: true))   // APP-406
        }
    }

    /// A running task's name over its round picture: one line in a small floating pill whose tail points down at the
    /// middle of the picture it names (owner, 2026-12-05: "wheres the pointer that conected their bubble to their
    /// circle"), ignored by the pointer.
    private struct NameTag: View {
        static let height: CGFloat = 22
        /// The tail's height and width.
        static let tail: CGFloat = 5
        static let tailWidth: CGFloat = 10
        let text: String
        var body: some View {
            VStack(alignment: .trailing, spacing: 0) {
                Text(text).ink(.caption).lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, Space.s).frame(height: Self.height)
                    .background(Tone.floating, in: Capsule())
                // the tag stands right-aligned with its picture, so the tail sits over the picture's middle
                Tail().fill(Tone.floating)
                    .frame(width: Self.tailWidth, height: Self.tail)
                    .padding(.top, -0.5)                              // no seam between the pill and its tail
                    .padding(.trailing, TaskActivityBubble.size / 2 - Self.tailWidth / 2)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
            .frame(width: 240, alignment: .trailing)
            .fixedSize()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The name tag's tail: a small triangle pointing down.
    private struct Tail: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }

    /// The tasks past the first two (re.notch.watch, "The others"): a solid panel of rows divided by hairlines, each its
    /// round picture, its name, what it does now as a live line (amber while it waits for the owner) and its own window.
    var otherTasks: some View {
        Divided {
            ForEach(remaining) { item in
                let waiting = Self.waits(item)
                HStack(spacing: Space.s) {
                    // APP-890: a click shows it larger, closed as every enlarged picture is (APP-889)
                    EnlargeablePicture(model: model, label: "Live preview of " + item.title) {
                        RoundTaskPicture(preview: model.preview(for: item), active: live)
                    } large: {
                        TaskVideoView(preview: model.preview(for: item))
                            .frame(width: EnlargedPreview.size.width, height: EnlargedPreview.size.height)
                            .clipShape(Radius.shape(Radius.control))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).ink(.label).lineLimit(1)
                        if waiting {
                            Text(item.currentLine).ink(.caption, color: Lamp.amber).lineLimit(1)
                        } else {
                            LiveLine(item.currentLine)
                        }
                    }
                    Spacer(minLength: 0)
                    DetachActivityButton(model: model, subject: PreviewSubject(taskID: item.id), title: item.title) {
                        openedTaskID = nil
                        listOpen = false
                    }
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Self.label(item))
            }
        }
        .risingPanel(width: 300)
    }
}

/// What a live picture stands for (APP-912): a running task, or one step of it, as a card row or a checklist line shows
/// it (APP-888, `step`: the step task id it watches, `label`: the row's words). The short view, its Detach activity and
/// the detached window take it, so a row's picture and the round picture by "N active tasks" open the same views.
struct PreviewSubject: Equatable {
    let taskID: String
    var step: String? = nil
    var label: String? = nil

    private static let separator: Character = "\u{1F}"

    /// One activity window per subject (APP-898): the task's id, or the task's and its step's.
    var key: String {
        guard let step else { return taskID }
        return taskID + String(Self.separator) + step + String(Self.separator) + (label ?? "")
    }

    init(taskID: String, step: String? = nil, label: String? = nil) {
        self.taskID = taskID
        self.step = step
        self.label = label
    }

    init(key: String) {
        let parts = key.split(separator: Self.separator, maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        taskID = parts[0]
        step = parts.count > 1 ? parts[1] : nil
        label = parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil
    }

    /// Its task among the app's tasks, by the task's own id or the daemon's.
    @MainActor func task(in model: NotchModel) -> TaskItem? {
        model.taskItems.first { $0.id == taskID || $0.backendID == taskID }
    }

    /// The live picture it shows: the task's (the step that acted last), or its step's.
    @MainActor func preview(in model: NotchModel, task: TaskItem) -> TaskPreview {
        guard let step else { return model.preview(for: task) }
        return model.preview(task: task.backendID ?? task.id, worker: step)
    }

    @MainActor func title(_ task: TaskItem) -> String { label ?? task.title }

    /// What FERB is doing now: the step's own live line, else the task's (APP-890's one line).
    @MainActor func currentLine(in model: NotchModel, task: TaskItem) -> String {
        if let step, let live = model.stepLive[step], !live.text.isEmpty { return RowDisplay.sentence(live.text) }
        return task.currentLine
    }
}

/// A live picture's short view (APP-890): the larger picture (enlarges on a click, APP-889), what FERB is doing now and
/// Detach activity. One view for the round picture by "N active tasks" and for a card row's or checklist line's picture
/// (APP-912).
struct TaskShortView: View {
    @ObservedObject var model: NotchModel
    let subject: PreviewSubject
    /// Closes the popover showing it (Detach activity opens the window instead).
    let dismiss: () -> Void

    var body: some View {
        if let task = subject.task(in: model) {
            let title = subject.title(task), preview = subject.preview(in: model, task: task)
            // re.notch.watch, "A task’s short view": a solid panel, the picture at 300 by 170, the spinner, its name and
            // line, and the window glyph
            VStack(alignment: .leading, spacing: Space.s) {
                // APP-890: a click shows it larger, closed as every enlarged picture is (APP-889)
                EnlargeablePicture(model: model, label: "Live preview of " + title) {
                    TaskVideoView(preview: preview)
                        .frame(width: 300, height: 170)
                        .clipShape(Radius.shape(Radius.inner))
                } large: {
                    TaskVideoView(preview: preview)
                        .frame(width: EnlargedPreview.size.width, height: EnlargedPreview.size.height)
                        .clipShape(Radius.shape(Radius.inner))
                }
                HStack(alignment: .top, spacing: Space.s) {
                    Group {
                        if task.isPaused { PausedGlyph(size: 11) } else { Spinner(size: 10, color: Tone.textDim) }
                    }
                    .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).ink(.label).lineLimit(1)
                        Text(subject.currentLine(in: model, task: task))
                            .ink(.caption, color: TaskActivityBubble.waits(task) ? Lamp.amber : Tone.textDim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    DetachActivityButton(model: model, subject: subject, title: title, then: dismiss)
                }
                .padding(.horizontal, Space.xxs)
            }
            .risingPanel(width: 316)
        }
    }
}

/// Detach activity (APP-898): the live picture in a window of its own that stays open.
struct DetachActivityButton: View {
    @ObservedObject var model: NotchModel
    let subject: PreviewSubject
    let title: String
    var then: () -> Void = {}

    var body: some View {
        IconButton("macwindow.on.rectangle", label: "Open in its own window", size: 20) {
            then()
            model.onDetachTaskActivity?(subject.key)
        }
        .accessibilityLabel("Open \(title) in its own window")
    }
}

/// The detached task activity windows (APP-898, owner 2026-11-12: "i shdoul be able to of all the tasks running"): one
/// per running task. Detaching another task's activity opens its own window beside the ones open; detaching a task
/// whose window is open brings that window forward. Each closes on its own: its ✕, or its task ending
/// (DetachedTaskActivityView). Each is a TaskActivityPanel, so each is hidden from screen sharing and recordings
/// (APP-406) and lives in FERB's overlay space on the Space the owner is on (APP-796).
@MainActor
final class TaskActivityWindows {
    /// How far each further window opens from the last one, so none hides another exactly.
    static let cascade: CGFloat = 28

    private(set) var windows: [(taskID: String, window: NSWindow)] = []
    private let make: (_ taskID: String, _ close: @escaping () -> Void) -> NSWindow
    private let bringForward: (NSWindow) -> Void
    private let release: (NSWindow) -> Void

    /// `make` builds a task's window (its `close` closes it here); `bringForward` orders one in; `release` orders one
    /// out for good.
    init(make: @escaping (_ taskID: String, _ close: @escaping () -> Void) -> NSWindow,
         bringForward: @escaping (NSWindow) -> Void, release: @escaping (NSWindow) -> Void) {
        self.make = make
        self.bringForward = bringForward
        self.release = release
    }

    func window(for taskID: String) -> NSWindow? { windows.first { $0.taskID == taskID }?.window }

    func open(_ taskID: String) {
        if let window = window(for: taskID) {
            bringForward(window)
            return
        }
        let window = make(taskID) { [weak self] in self?.close(taskID) }
        if let last = windows.last?.window {
            window.setFrameOrigin(CGPoint(x: last.frame.minX + Self.cascade, y: last.frame.minY - Self.cascade))
        }
        windows.append((taskID, window))
        bringForward(window)
    }

    func close(_ taskID: String) {
        guard let index = windows.firstIndex(where: { $0.taskID == taskID }) else { return }
        let window = windows.remove(at: index).window
        release(window)
    }

    func closeAll() {
        for taskID in windows.map(\.taskID) { close(taskID) }
    }
}

final class TaskActivityPanel: NSPanel {
    init(model: NotchModel, taskID: String, onClose: @escaping () -> Void) {
        let size = CGSize(width: DetachedTaskActivityView.width, height: DetachedTaskActivityView.height)
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 100, y: 100, width: 1200, height: 800)
        let origin = CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        super.init(contentRect: CGRect(origin: origin, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "FERB Task Activity"
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        // APP-782: it lives in FERB's overlay space, where the window server moves nothing (APP-759): its card drags it
        // itself (WindowDragArea), as the chat window's header does
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        sharingType = .none             // hidden from screen sharing and recordings (APP-406)
        let view = DetachedTaskActivityView(model: model, taskID: taskID, onClose: onClose)
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        contentView = hosting
    }
}

struct DetachedTaskActivityView: View {
    @ObservedObject var model: NotchModel
    /// Its window's key (PreviewSubject.key): a task's id, or a task's and one of its steps' (APP-912).
    let taskID: String
    let onClose: () -> Void
    /// The box's size: its title, the picture and the one line (APP-890), no list under them.
    static let width: CGFloat = 350
    static let height: CGFloat = 300

    private var subject: PreviewSubject { PreviewSubject(key: taskID) }
    private var task: TaskItem? { subject.task(in: model) }

    var body: some View {
        Group {
            if let task {
                let title = subject.title(task), preview = subject.preview(in: model, task: task)
                // re.notch.watch, "Its own window": ✕ at the left and what it is doing centred, the picture edge to edge,
                // its line at the foot; frosted, the window's corners, no outline
                VStack(spacing: 0) {
                    HStack {
                        IconButton("xmark", label: "Close", size: 18, action: onClose)
                        Spacer()
                        Text(task.isPaused ? "Paused" : "FERB is working").ink(.label, .dim)
                        Spacer()
                        Color.clear.frame(width: 18, height: 18)
                    }
                    .padding(.horizontal, Space.s)
                    .frame(height: 30)
                    // APP-890: a click shows it larger, closed as every enlarged picture is (APP-889)
                    EnlargeablePicture(model: model, label: "Live preview of " + title) {
                        TaskVideoView(preview: preview)
                            .frame(width: Self.width, height: 228)
                            .clipped()
                    } large: {
                        TaskVideoView(preview: preview)
                            .frame(width: EnlargedPreview.size.width, height: EnlargedPreview.size.height)
                            .clipShape(Radius.shape(Radius.control))
                    }
                    // APP-890: the one line of what FERB is doing now, as the short view says it
                    HStack(spacing: Space.s) {
                        if task.isPaused { PausedGlyph(size: 11) } else { Spinner(size: 10, color: Tone.textDim) }
                        Text(subject.currentLine(in: model, task: task)).ink(.caption, .dim).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.m)
                    .frame(height: 42)
                }
                .frame(width: Self.width, height: Self.height)
                .background(WindowDragArea())                    // APP-782: any empty part of the card moves it
                .background { Frost() }
                .clipShape(Radius.shape(Radius.window))
            }
        }
        .onChange(of: model.taskItems) { _, _ in
            if !(task?.isUnderway ?? false) { onClose() }
        }
    }
}

/// A running task's round picture by the work row (APP-900, re.notch.watch): 27 points, the amber outline and dot,
/// and the kit's spinner before its first frame (the kit's PreviewCircle).
struct RoundTaskPicture: View {
    @ObservedObject var preview: TaskPreview
    var active = true

    var body: some View {
        // one picture view the whole time (its reads start and stop with it); before its first frame it draws the
        // kit's spinner on the black disc
        TaskVideoView(preview: preview, compact: true, active: active)
            .frame(width: Metric.previewCircle, height: Metric.previewCircle)
            .background(.black)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Lamp.amber, lineWidth: 1.5))
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(Lamp.amber).frame(width: 6, height: 6)
                    .overlay(Circle().stroke(.black, lineWidth: 1.5))
            }
    }
}

extension View {
    /// A small panel that rises from the work row (re.notch.watch's RisingPanel): solid, so nothing under it shows
    /// through, shadowed.
    func risingPanel(width: CGFloat) -> some View {
        padding(Space.s)
            .frame(width: width, alignment: .leading)
            .background(Tone.floating, in: Radius.shape(Radius.surface))
            .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
    }
}
