import AppKit
import XCTest
@testable import FERBNotch
import NotchCore
import FerbKit

/// Owner, 2026-11-05: "When doing drag n drop file/folder, FERB chat should open up", and the files stay in the chat
/// "until i send them manully or attach a message in text and send". D17: a drag over the notch or pill opens the chat
/// even with hover off and a drop-opened chat stays open like a press; D18: refused during the tour. Since the redesign
/// lab (APP-1192, APP-1199) the drop place takes the drop in the notch with nothing opening
/// on a held drag, and words and links dropped become things. Driven through the real FileDropSession, NotchModel and
/// PanelCoordinator with real pasteboards.
@MainActor
final class FileDropTests: XCTestCase {
    private var pointer = CGPoint.zero

    private func scratchFiles(_ names: [String], folder: String? = nil) throws -> [URL] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var urls = try names.map { name -> URL in
            let url = root.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            return url
        }
        if let folder {
            let url = root.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            urls.append(url)
        }
        return urls
    }

    private func pasteboard(_ write: (NSPasteboard) -> Void) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("ferb-drop-test-\(UUID().uuidString)"))
        board.clearContents()
        write(board)
        addTeardownBlock { board.releaseGlobally() }
        return board
    }

    private func files(_ urls: [URL]) -> NSPasteboard { pasteboard { $0.writeObjects(urls.map { $0 as NSURL }) } }

    // decision: APP-1199, APP-931
    func testFilesPromisedFilesPicturesWordsAndLinksAreADrop() {
        XCTAssertTrue(FileDrop.accepts([["public.file-url"], ["public.file-url", "public.utf8-plain-text"]]))
        XCTAssertFalse(FileDrop.accepts([]))
        XCTAssertFalse(FileDrop.accepts([["com.example.private-type"]]), "what FERB doesn't read is refused")
        XCTAssertFalse(FileDrop.accepts([["public.file-url"], ["com.example.private-type"]]), "refused whole")
        XCTAssertEqual(FileDrop.carried(["public.utf8-plain-text"]), .text)               // selected words
        XCTAssertEqual(FileDrop.carried(["public.rtf", "public.utf8-plain-text"]), .text)
        XCTAssertEqual(FileDrop.carried(["public.url", "public.utf8-plain-text"]), .link)  // a web link
        XCTAssertEqual(FileDrop.carried(["public.vcard", "public.utf8-plain-text"]), .contact)
        XCTAssertEqual(FileDrop.carried(["com.apple.cocoa.pasteboard.color"]), .colour)
        XCTAssertTrue(FileDrop.accepts([["public.file-url"], ["public.utf8-plain-text"]]))
        XCTAssertTrue(FileDrop.onlyWords([["public.url"], ["public.utf8-plain-text"]]))
        XCTAssertFalse(FileDrop.onlyWords([["public.file-url"], ["public.utf8-plain-text"]]))
        // The screenshot thumbnail, Mail and Photos: promised files, the promise winning over a file URL beside it
        XCTAssertEqual(FileDrop.carried(["com.apple.NSFilePromiseItemMetaData", "com.apple.pasteboard.promised-file-url"]),
                       .promise)
        XCTAssertEqual(FileDrop.carried(["public.file-url", "com.apple.pasteboard.promised-file-url"]), .promise)
        XCTAssertEqual(FileDrop.carried(["public.file-url", "x.promise"], promises: ["x.promise"]), .promise)
        // A picture with no file (Preview), and an image dragged out of a page with its address beside it
        XCTAssertEqual(FileDrop.carried(["public.png"]), .image)
        XCTAssertEqual(FileDrop.carried(["public.tiff", "public.url", "public.utf8-plain-text"]), .image)
        XCTAssertEqual(FileDrop.carried(["public.url", "com.apple.pasteboard.promised-file-url"]), .link,
                       "a link is the link, not its .webloc")
        XCTAssertEqual(FileDrop.carried(["public.file-url", "public.utf8-plain-text"]), .file)
        XCTAssertTrue(FileDrop.accepts([["public.file-url"], ["com.apple.pasteboard.promised-file-url"], ["public.png"]]))
    }

    // decision: APP-1199, APP-739, APP-577
    func testADropAttachesEveryFileAtOnceOpensTheChatAndNeverSends() throws {
        let rpc = ScriptedRPC()
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults())
        var presentations = 0
        model.onPresentationChange = { _ in presentations += 1 }
        let urls = try scratchFiles(["a.txt", "b.pdf"], folder: "Folder")
        XCTAssertFalse(model.expanded)
        XCTAssertTrue(model.drops.drop(files(urls + [urls[0]])))          // a repeat is kept once
        XCTAssertEqual(presentations, 1, "one presentation change for the whole drop")
        XCTAssertTrue(model.bodyVisible)
        XCTAssertTrue(model.staysOpenOnHoverOut, "a drop-opened chat stays open like a press")
        XCTAssertEqual(model.session.attachments, urls.map(\.standardizedFileURL))
        XCTAssertTrue(model.session.attachments.last!.hasDirectoryPath, "folders are kept")
        XCTAssertTrue(model.drops.drop(files([urls[1]])))
        XCTAssertEqual(model.session.attachments.count, 3, "already attached files aren't added twice")
        XCTAssertFalse(rpc.calls.contains { $0.0 == "chat.send" }, "a drop never sends")
        XCTAssertEqual(model.session.phase, .draft)
        XCTAssertTrue(model.canSend, "files alone can be sent")
    }

    // decision: APP-1199, APP-931
    func testWordsAndLinksBecomeThingsAndTheTourAndDictationAreRefused() async throws {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults(), microphone: HeldMicrophone())
        let urls = try scratchFiles(["a.txt"])
        let text = pasteboard { $0.setString("Tables of six or more need a card to hold the booking.", forType: .string) }
        XCTAssertEqual(model.drops.entered(.handle, text), .copy, "words are taken now")
        model.drops.exited(.handle)
        let promise = pasteboard { board in
            let item = NSPasteboardItem()
            item.setString("x", forType: NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"))
            board.writeObjects([item])
        }
        XCTAssertEqual(model.drops.entered(.handle, promise), .copy, "a promised file is taken now (APP-930)")
        model.drops.exited(.handle)
        let link = pasteboard { board in
            let item = NSPasteboardItem()
            item.setString("https://example.com/", forType: .URL)
            item.setString("https://example.com/", forType: .string)
            board.writeObjects([item])
        }
        XCTAssertEqual(model.drops.entered(.handle, link), .copy, "a link is taken now")
        model.drops.exited(.handle)
        XCTAssertEqual(model.drops.entered(.handle, files(urls)), .copy)
        model.drops.exited(.handle)

        model.onIntroAction = { _ in }                                    // the tour runs: nothing is taken
        XCTAssertEqual(model.drops.entered(.handle, files(urls)), [])
        XCTAssertFalse(model.drops.drop(files(urls)))
        XCTAssertEqual(model.drops.entered(.handle, text), [])
        XCTAssertFalse(model.drops.drop(text))
        XCTAssertFalse(model.drops.drop(link))
        XCTAssertTrue(model.heldPastes.isEmpty)
        model.onIntroAction = nil

        model.startDictation()                                            // dictation holds the composer
        XCTAssertEqual(model.session.phase, .listening)
        XCTAssertFalse(model.drops.drop(files(urls)))
        XCTAssertFalse(model.drops.drop(text))
        XCTAssertTrue(model.session.attachments.isEmpty)
        XCTAssertTrue(model.heldPastes.isEmpty)
        model.edit()                                                      // Type instead: dictation lets go

        // Words dropped are held as a thing, a link as the link; nothing is sent, the words stay the owner's.
        let rpc = model.rpc as? ScriptedRPC
        XCTAssertTrue(model.drops.drop(text))
        XCTAssertTrue(model.drops.drop(link))
        XCTAssertEqual(model.heldPastes.map(\.text),
                       ["Tables of six or more need a card to hold the booking.", "https://example.com/"])
        XCTAssertEqual(model.heldLinks, [model.heldPastes[1].id])
        XCTAssertEqual(model.session.draft, "")
        XCTAssertTrue(model.bodyVisible, "the drop opens the chat")
        XCTAssertFalse(rpc?.calls.contains { $0.0 == "chat.send" } ?? false, "a drop never sends")
    }

    // decision: APP-1199, APP-739, APP-577
    func testFilesWaitInTheComposerWhileATaskRunsAndSendWithoutWords() throws {
        let rpc = ScriptedRPC()
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults())
        model.expand()
        model.session.draft = "first task"
        model.startWork()
        XCTAssertEqual(model.session.phase, .working)
        let urls = try scratchFiles(["a.txt"])
        XCTAssertTrue(model.drops.drop(files(urls)))
        XCTAssertEqual(model.session.attachments, urls.map(\.standardizedFileURL))
        XCTAssertTrue(model.bodyVisible)
        let turns = model.conversation.turns.count
        model.startWork()                                                 // sent by the owner, no words
        XCTAssertEqual(model.conversation.turns.count, turns + 1)
        XCTAssertEqual(model.conversation.turns.last?.sources, urls.map(\.standardizedFileURL))
        XCTAssertTrue(model.session.attachments.isEmpty)
    }

    /// The sticky window's spring (in the notch nothing springs: the drop place takes the drop).
    // decision: APP-739, APP-1199, APP-1200
    func testTheSpringOpenedChatWaitsForThePointerToLeaveAndFoldsWhenTheDragEnds() async throws {
        let session = FileDropSession()
        var open = false, folds = 0, waits = 0
        session.accepts = { true }
        XCTAssertNil({ () -> Task<Void, Never>? in
            _ = session.entered(.handle, pasteboard { $0.setString("x", forType: .string) })
            defer { session.reset() }
            return session.springTask
        }(), "nothing springs unless the chat is in the sticky window")
        session.springs = { true }
        session.isOpen = { open }
        session.onSpring = { open = true }
        session.onFold = { open = false; folds += 1 }
        session.wait = { _ in waits += 1 }
        session.pointerOver = { waits < 4 }          // still over FERB for the first few looks (the chat opening)
        let urls = try scratchFiles(["a.txt"])
        _ = session.entered(.handle, files(urls))
        await session.springTask?.value
        XCTAssertTrue(open)
        session.exited(.handle)                       // the handle moved into the opening chat
        await session.leaveTask?.value
        XCTAssertEqual(folds, 1)
        XCTAssertGreaterThanOrEqual(waits, 4, "it folded while the pointer was still over FERB")

        // The button comes up over FERB with nothing dropped: the drag is over, the chat it opened folds.
        session.pointerOver = { true }
        _ = session.entered(.edgeRow, files(urls))
        await session.springTask?.value
        XCTAssertTrue(open)
        session.dragEnded()
        XCTAssertFalse(open)
        XCTAssertEqual(folds, 2)
    }

    // MARK: Through the coordinator

    private struct Harness {
        let model: NotchModel
        let coordinator: PanelCoordinator
    }

    private func harness(hover: Bool) throws -> Harness {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Needs a display") }
        let defaults = scratchDefaults()
        NotchDocking.save(true, in: defaults)
        let model = NotchModel(rpc: ScriptedRPC(), preferences: defaults)
        model.setHoverEnabled(hover)
        let coordinator = PanelCoordinator(model: model, defaults: defaults, windows: { [] })
        coordinator.updateScreen()
        coordinator.hoverWait = { _ in }
        pointer = CGPoint(x: screen.frame.midX, y: screen.frame.minY + 20)
        coordinator.pointerLocation = { [unowned self] in self.pointer }
        model.drops.wait = { _ in }
        return Harness(model: model, coordinator: coordinator)
    }

    // decision: APP-1199, APP-705
    func testWithHoverOffADropOnTheClosedHandleOpensAndAttaches() throws {
        let h = try harness(hover: false)
        defer { h.coordinator.tearDown() }
        let urls = try scratchFiles(["a.txt", "b.txt"])
        XCTAssertEqual(h.model.drops.entered(.handle, files(urls)), .copy)
        XCTAssertTrue(h.model.drops.drop(files(urls)))
        XCTAssertTrue(h.model.bodyVisible)
        XCTAssertEqual(h.model.session.attachments.count, 2)
        XCTAssertTrue(h.model.staysOpenOnHoverOut)
    }

    /// Owner, after APP-930: "istn that better??? a crop only box that opens on teh same height no matter wiht ferb
    /// chat thign??? it comes forward whenver im dragging???": in the notch a held drag opens nothing; the drop place
    /// takes the drop, and the drop opens the chat with the thing in the composer.
    // decision: APP-1199, APP-1200
    func testAHeldDragOpensNothingInTheNotchAndTheDropOpensTheChat() async throws {
        for hover in [false, true] {
            let h = try harness(hover: hover)
            defer { h.coordinator.tearDown() }
            let urls = try scratchFiles(["a.txt"])
            XCTAssertEqual(h.model.drops.entered(.edgeRow, files(urls)), .copy)
            XCTAssertNil(h.model.drops.springTask, "hover \(hover): a held drag would open the chat")
            XCTAssertFalse(h.model.expanded, "hover \(hover): the held drag opened the chat")
            XCTAssertTrue(h.model.isDropTarget, "the place says “Let go…”")
            h.model.drops.exited(.edgeRow)
            h.model.drops.dragEnded()
            XCTAssertFalse(h.model.expanded, "hover \(hover): a drag ending with nothing dropped opened FERB")
            _ = h.model.drops.entered(.chat, files(urls))                 // the drop place, in the notch's drop target
            XCTAssertTrue(h.model.drops.drop(files(urls)))
            XCTAssertTrue(h.model.bodyVisible)
            XCTAssertEqual(h.model.session.attachments, urls.map(\.standardizedFileURL))
        }
    }

    // decision: APP-1199, APP-739
    func testADropWhileFERBYieldsBringsItBack() throws {
        let h = try harness(hover: false)
        defer { h.coordinator.tearDown() }
        h.model.expand()
        h.model.beginYield(.foreignOverlay)
        XCTAssertTrue(h.model.isYielded)
        let urls = try scratchFiles(["a.txt"])
        XCTAssertTrue(h.model.drops.drop(files(urls)))
        XCTAssertFalse(h.model.isYielded, "the drop didn't bring FERB back")
        XCTAssertTrue(h.model.bodyVisible)
    }
}

@MainActor
final class FileDragRoutingTests: XCTestCase {
    /// macOS 27.2 never routes a drag to a window in FERB's overlay space (probed: no draggingEntered at any alpha or
    /// level), so during a file drag the drop windows leave it and nothing puts them back until the drag ends.
    // decision: APP-742, APP-731, APP-821
    func testHeldOutWindowsStayOutOfTheOverlaySpaceUntilTheDragEnds() throws {
        _ = NSApplication.shared
        guard NSScreen.screens.first != nil else { throw XCTSkip("Needs a display") }
        let window = NotchPanel(contentRect: CGRect(x: 0, y: 0, width: 2, height: 2),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        window.orderFrontRegardless()
        let space = NotchOverlaySpace()
        defer {
            space.stop()
            window.orderOut(nil)
        }
        space.attach([window])
        guard space.isAttached else { throw XCTSkip("No SkyLight overlay spaces here: FERB keeps ordinary windows (APP-563)") }
        space.holdOut([window])
        XCTAssertEqual(space.membership(of: window)?.member, false)
        window.orderOut(nil)                    // the closed chat or a folding handle, ordered in again mid-drag
        // (whether it lands on the ordinary Spaces needs a running app's window server placement: a live check)
        window.orderFrontRegardless()
        XCTAssertFalse(space.ensure(window), "a held-out window was put back during the drag")
        XCTAssertEqual(space.membership(of: window)?.member, false)
        space.endHoldOut()
        XCTAssertEqual(space.membership(of: window)?.member, true)
    }

    // decision: APP-742, APP-739
    func testANewFileDragOnTheDragPasteboardStartsDragModeUntilTheButtonIsUp() async throws {
        _ = NSApplication.shared
        guard NSScreen.screens.first != nil else { throw XCTSkip("Needs a display") }
        let defaults = scratchDefaults()
        NotchDocking.save(true, in: defaults)
        let model = NotchModel(rpc: ScriptedRPC(), preferences: defaults)
        model.setHoverEnabled(false)
        let coordinator = PanelCoordinator(model: model, defaults: defaults, windows: { [] })
        defer { coordinator.tearDown() }
        coordinator.updateScreen()
        let board = NSPasteboard(name: NSPasteboard.Name("ferb-drag-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        coordinator.dragPasteboard = { board }
        var buttonDown = true
        coordinator.leftButtonDown = { buttonDown }
        coordinator.fileDragWait = { _ in await Task.yield() }
        let away = CGPoint(x: NSScreen.screens[0].frame.midX, y: NSScreen.screens[0].frame.minY + 20)
        coordinator.pointerLocation = { away }
        model.drops.wait = { _ in }

        board.clearContents()
        board.setString("text", forType: .string)
        coordinator.noticeDragPasteboard(inFERB: true)
        XCTAssertFalse(coordinator.fileDragActive, "words dragged inside FERB itself are its own")
        board.clearContents()
        board.setString("text", forType: .string)
        coordinator.noticeDragPasteboard()
        XCTAssertTrue(coordinator.fileDragActive, "words dragged from another app are a drag FERB takes")
        XCTAssertTrue(model.showsDropWell, "the drop place came")
        buttonDown = false
        await coordinator.fileDragWatch?.value
        XCTAssertFalse(coordinator.fileDragActive)
        XCTAssertFalse(model.showsDropWell, "the drop place went with the drag")
        buttonDown = true

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-drag-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        board.clearContents()
        board.writeObjects([url as NSURL])
        coordinator.noticeDragPasteboard()
        XCTAssertTrue(coordinator.fileDragActive)
        XCTAssertTrue(model.showsDropWell)

        // Held over the handle, nothing opens (the place takes the drop); the button comes up with nothing dropped.
        _ = model.drops.entered(.handle, board)
        XCTAssertNil(model.drops.springTask)
        XCTAssertFalse(model.expanded)
        buttonDown = false
        await coordinator.fileDragWatch?.value
        XCTAssertFalse(coordinator.fileDragActive)
        XCTAssertFalse(model.expanded, "a drag ending with nothing dropped opened FERB")

        coordinator.noticeDragPasteboard()
        XCTAssertFalse(coordinator.fileDragActive, "the same drag pasteboard is no new drag")
    }

    // MARK: The pointer, read by FERB itself, opens the chat (APP-820)

    private var pointer = CGPoint.zero
    private var buttonDown = true

    @MainActor private struct DragHarness {
        let model: NotchModel
        let coordinator: PanelCoordinator
        let board: NSPasteboard
        let screen: NSScreen
        /// The handle's place at the screen's top edge, where the pointer stops: the housing's or the pill's centre.
        var top: CGPoint { CGPoint(x: coordinator.indicatorPanel.frame.midX, y: screen.frame.maxY) }
        var away: CGPoint { CGPoint(x: screen.frame.midX, y: screen.frame.minY + 20) }
    }

    /// FERB as it runs (overlay attached, monitors' callers driven by hand), hover off, closed, with a file on a scratch
    /// drag pasteboard. Nothing here calls a drop target's `entered`: only the pointer moves.
    private func dragHarness(notchless: Bool, host: ChatHost, hover: Bool = false) throws -> DragHarness {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Needs a display") }
        let defaults = scratchDefaults()
        NotchDocking.save(true, in: defaults)
        if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            defaults.set(id.intValue, forKey: "notch.indicatorDisplayID")
        }
        defaults.set(host.rawValue, forKey: ChatHost.defaultsKey)
        let model = NotchModel(rpc: ScriptedRPC(), preferences: defaults)
        model.setHoverEnabled(hover)
        model.drops.wait = { _ in }
        let coordinator = PanelCoordinator(model: model, defaults: defaults, overlaySpace: NotchOverlaySpace(),
                                           windows: { [] })
        if notchless { coordinator.cameraHousing = { _ in (0, nil, nil) } }   // the friend's M1: a virtual notch
        coordinator.fullScreenSpace = { _ in false }
        coordinator.missionControlShowing = { _ in false }
        coordinator.activeSpace = { 1 }
        coordinator.hoverWait = { _ in }
        coordinator.restWait = { _ in }
        pointer = CGPoint(x: screen.frame.midX, y: screen.frame.minY + 20)
        coordinator.pointerLocation = { [unowned self] in self.pointer }
        buttonDown = true
        coordinator.leftButtonDown = { [unowned self] in self.buttonDown }
        coordinator.fileDragWait = { _ in await Task.yield() }
        coordinator.updateScreen()
        coordinator.attachOverlay()
        coordinator.observeWorkspace()
        coordinator.indicatorControl?.pointerLocation = { [unowned self] in self.pointer }
        let board = NSPasteboard(name: NSPasteboard.Name("ferb-drag-test-\(UUID().uuidString)"))
        addTeardownBlock { board.releaseGlobally() }
        coordinator.dragPasteboard = { board }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-drag-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        board.clearContents()
        board.writeObjects([url as NSURL])
        return DragHarness(model: model, coordinator: coordinator, board: board, screen: screen)
    }

    /// The monitors' work for one drag event at `point`: the drag watch, hover, then FERB's own pointer reading.
    private func dragMove(_ h: DragHarness, to point: CGPoint) {
        pointer = point
        h.coordinator.noticeFileDrag()
        h.coordinator.updatePointer()
        h.coordinator.fileDragPointerMoved()
    }

    private func endDrag(_ h: DragHarness) async {
        buttonDown = false
        await h.coordinator.fileDragWatch?.value
        XCTAssertFalse(h.coordinator.fileDragActive)
    }

    /// Owner, 2026-12-05, on a recording of a drag onto the closed notch with hover on: "so i like this drop box, BUT
    /// when i dragged it to that, why tf did it open chat??? why not just take teh files and then open chat when tehy're
    /// dropped there????". The drag reaching the notch read as a hover and opened the chat; now only the drop place
    /// comes, and the drop opens the chat with the files in the composer.
    // decision: APP-1219, APP-1199
    func testWithHoverOnAFileDragOverTheClosedNotchOpensNothingUntilTheDrop() async throws {
        let h = try dragHarness(notchless: false, host: .notch, hover: true)
        defer { h.coordinator.tearDown() }
        h.coordinator.noticeDragPasteboard()
        XCTAssertTrue(h.coordinator.fileDragActive)
        dragMove(h, to: h.top)
        await h.coordinator.hoverTask?.value
        await h.model.drops.springTask?.value
        XCTAssertFalse(h.model.bodyVisible, "the drag over the notch opened the chat as a hover")
        XCTAssertTrue(h.model.showsDropWell, "the drop place didn't come")
        XCTAssertTrue(h.model.drops.drop(h.board))
        XCTAssertTrue(h.model.bodyVisible, "the drop didn't open the chat")
        XCTAssertEqual(h.model.session.attachments.count, 1)
        await endDrag(h)
    }

    /// Owner, 2026-11-09: "drag n drop not wrokign in his ferb - btw works fine in mine in both notch adn window" (a
    /// friend's M1 without a notch, hover off). On the owner's Mac hover opened the chat during each drag; the closed
    /// pill itself had to be reached by the window server, under the menu bar's strip. Now FERB's own pointer reading
    /// over the closed handle or pill springs the chat (or the sticky window) open whatever the hover setting, on a
    /// notchless display and in the notch alike; the sticky window stays out of the overlay space for the drop.
    /// Since APP-1199 this holds for the sticky window; in the notch the drop
    /// place shows and takes the drop, with nothing opening before it.
    // decision: APP-820, APP-1199, APP-739, APP-742
    func testOnANotchlessDisplayAFileDragHeldOverTheRestingPillOpensTheChatWithHoverOff() async throws {
        for notchless in [true, false] {
            for host in [ChatHost.notch, .window] {
                let label = "\(notchless ? "notchless" : "this display"), \(host.rawValue)"
                let h = try dragHarness(notchless: notchless, host: host)
                defer { h.coordinator.tearDown() }
                if notchless {
                    XCTAssertFalse(h.model.isNotchDocked, label)
                    await h.coordinator.indicatorRestTask?.value
                    XCTAssertTrue(h.coordinator.pillResting, "\(label): the pill didn't rest")
                }
                let top = h.top
                h.coordinator.noticeDragPasteboard()               // a drag elsewhere put the file on the drag pasteboard
                XCTAssertTrue(h.coordinator.fileDragActive, label)
                XCTAssertFalse(h.model.expanded, "\(label): opened before the drag reached FERB")
                dragMove(h, to: top)
                XCTAssertTrue(h.coordinator.dragPointerOverHandle, label)
                await h.model.drops.springTask?.value
                if host == .notch {
                    XCTAssertFalse(h.model.bodyVisible, "\(label): the held drag opened the chat")
                    XCTAssertTrue(h.model.showsDropWell, "\(label): the drop place didn't come")
                    XCTAssertTrue(h.model.isDropTarget, "\(label): the place didn't say “Let go…”")
                } else {
                    XCTAssertTrue(h.model.bodyVisible, "\(label): the held drag didn't open the window with hover off")
                }
                if host == .window {
                    let window = try XCTUnwrap(h.coordinator.chatWindow, label)
                    XCTAssertTrue(window.isShown, "\(label): the window didn't open")
                    if let place = h.coordinator.overlayMembership(of: window.panel) {
                        XCTAssertFalse(place.member, "\(label): the window opened into the overlay space, where no drag reaches")
                    }
                    // On its way to the window the drag crosses empty screen: the window waits for the drop.
                    dragMove(h, to: h.away)
                    await h.model.drops.leaveTask?.value
                    XCTAssertTrue(h.model.bodyVisible, "\(label): the window folded on the way to it")
                }
                XCTAssertTrue(h.model.drops.drop(h.board), label)  // the open chat's own drop target
                XCTAssertEqual(h.model.session.attachments.count, 1, label)
                await endDrag(h)
                XCTAssertTrue(h.model.bodyVisible, "\(label): the chat holding the dropped file closed")
                if host == .window, let window = h.coordinator.chatWindow,
                   let place = h.coordinator.overlayMembership(of: window.panel) {
                    XCTAssertTrue(place.member, "\(label): the window didn't go back into the overlay space")
                }
            }
        }
    }

    /// A drag that only passes over the closed pill, or ends without a drop, opens nothing for good: leaving before
    /// the spring opens nothing, and the chat a held drag opened folds when the drag ends with nothing dropped.
    // decision: APP-820, APP-739, APP-1199
    func testAFileDragPassingOverThePillOrEndingWithoutADropLeavesFERBClosed() async throws {
        for host in [ChatHost.notch, .window] {
            let h = try dragHarness(notchless: true, host: host)
            defer { h.coordinator.tearDown() }
            let top = h.top
            h.coordinator.noticeDragPasteboard()
            h.model.drops.wait = { _ in try await Task.sleep(for: .seconds(5)) }
            dragMove(h, to: top)
            let spring = h.model.drops.springTask
            dragMove(h, to: h.away)
            await spring?.value
            XCTAssertFalse(h.model.expanded, "\(host.rawValue): a drag passing over the pill opened FERB")
            h.model.drops.wait = { _ in }
            dragMove(h, to: top)
            await h.model.drops.springTask?.value
            XCTAssertEqual(h.model.bodyVisible, host == .window, "\(host.rawValue): only the sticky window springs open")
            await endDrag(h)
            await h.model.drops.leaveTask?.value
            XCTAssertFalse(h.model.expanded, "\(host.rawValue): the chat the drag opened stayed with nothing dropped")
            XCTAssertFalse(h.coordinator.dragPointerOverHandle)
        }
    }

    /// The sticky window was shown (in the overlay space) and closed before the drag: opened mid-drag it stays out of
    /// the space until the drag ends, so it takes the drop.
    // decision: APP-820, APP-742, APP-760
    func testTheStickyWindowOpenedMidDragStaysOutOfTheOverlaySpaceUntilTheDragEnds() async throws {
        let h = try dragHarness(notchless: true, host: .window)
        defer { h.coordinator.tearDown() }
        h.coordinator.toggleByShortcut()
        let window = try XCTUnwrap(h.coordinator.chatWindow)
        guard let before = h.coordinator.overlayMembership(of: window.panel) else {
            throw XCTSkip("FERB's overlay space isn't available here")
        }
        XCTAssertTrue(before.member, "the shown window isn't in the overlay space")
        h.model.collapse(keyboard: true)
        XCTAssertFalse(window.isShown)
        h.coordinator.noticeDragPasteboard()
        XCTAssertTrue(h.coordinator.fileDragActive)
        dragMove(h, to: h.top)
        await h.model.drops.springTask?.value
        XCTAssertTrue(window.isShown, "the held drag didn't open the window")
        XCTAssertEqual(h.coordinator.overlayMembership(of: window.panel)?.member, false,
                       "the window opened mid-drag went back into the overlay space")
        XCTAssertTrue(h.model.drops.drop(h.board))
        await endDrag(h)
        XCTAssertEqual(h.coordinator.overlayMembership(of: window.panel)?.member, true)
    }
}

/// A microphone that stays listening (dictation holds the composer) until cancelled.
@MainActor
private final class HeldMicrophone: VoiceCapturing {
    func start(update: @escaping (String) -> Void, level: @escaping ([VoiceFrame]) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) {}
    func finish() {}
    func cancel() {}
}
