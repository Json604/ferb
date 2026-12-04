import AppKit
import NotchCore
import FerbKit
import SwiftUI

/// Own Return handling so AppKit never treats submission as an unhandled command.
struct ChatInput: NSViewRepresentable {
    @ObservedObject var model: NotchModel

    func makeNSView(context: Context) -> NSScrollView {
        let view = ChatTextView()
        Self.configure(view, model: model, coordinator: context.coordinator)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true           // past four lines it scrolls, with the native scroller (APP-1175)
        scroll.autohidesScrollers = true
        scroll.documentView = view
        return scroll
    }

    static func configure(_ view: ChatTextView, model: NotchModel, coordinator: Coordinator) {
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 13)        // the kit's body (Ink.body)
        view.textColor = NSColor(Tone.text)
        view.insertionPointColor = .controlAccentColor
        view.textContainerInset = NSSize(width: 0, height: 6)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainer?.containerSize.height = .greatestFiniteMagnitude
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.delegate = coordinator
        // Return answers the question on the composer when its field is empty and the question is routine
        // (QuestionDock); otherwise it sends the draft
        view.submit = { [weak model] in model?.composerReturn() }
        view.digit = { [weak model] digit in model?.composerDigit(digit) ?? false }
        view.drops = model.drops
        // Where pasted text sits is recorded before it is inserted, independent of the edit report below.
        view.didPaste = { [weak model, weak view] text, selection in
            guard let model, let view else { return }
            model.pasteProvenance.paste(text, over: selection, in: view.string)
        }
        // Files and pictures on the clipboard attach as a drop does; a long text is held as a chip (APP-933, APP-935).
        view.pasteFiles = { [weak model] urls in model?.dropFiles(urls) ?? false }
        view.pasteImage = { [weak model] png in model?.pasteImage(png) ?? false }
        view.holdPaste = { [weak model] text, location in model?.holdPaste(text, at: location) }
        // A paste that is one web address lands as words, then lifts into the row as the link; Command-Z straight
        // after puts the words back (re.given.paste)
        view.liftLink = { [weak model] text, range in model?.liftLink(text, at: range) }
        view.unliftLink = { [weak model] in model?.unliftLink() ?? false }
        view.setAccessibilityLabel("Your message")
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        ChatWork.composer += 1
        guard let view = scroll.documentView as? ChatTextView else { return }
        if view.string != model.session.draft {
            Self.take(model.session.draft, into: view)
        }
        view.isEditable = model.canCompose
        if context.coordinator.focusRequest != model.focusRequest {
            context.coordinator.focusRequest = model.focusRequest
            // The question field the owner chose to answer keeps focus over the composer, as an open pasted text's
            // editor does (APP-1144).
            if model.bodyVisible, model.canCompose, model.questionFocus == nil,
               model.shownPaste.map(model.heldLinks.contains) ?? true {
                // APP-784: a window opened just now (the sticky window's first open by shortcut) isn't key yet, or
                // the field isn't in it yet: the request waits for that window to become key instead of being lost
                view.focusWhenKey()
            } else {
                view.pendingFocus = false
            }
        }
    }

    /// A draft the field didn't type itself (dictation's words, a restored draft). Words added after what the field
    /// held (dictation fills the field the composer gave up while listening, so a new field starts empty) put the
    /// insertion point after the last word, as typing them would have; any other change keeps the selection where it
    /// was, as far as the new text reaches. Owner 2026-12-04: "after dictation the cursor comes to the front".
    static func take(_ draft: String, into view: NSTextView) {
        let before = view.string, previous = view.selectedRange()
        view.string = draft
        let end = draft.utf16.count
        if draft.hasPrefix(before) {
            view.setSelectedRange(NSRange(location: end, length: 0))
        } else {
            let location = min(previous.location, end)
            view.setSelectedRange(NSRange(location: location, length: min(previous.length, end - location)))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }
    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: NotchModel
        var focusRequest: UUID?
        init(_ model: NotchModel) { self.model = model }
        /// Every edit, as AppKit is about to apply it, so the paste provenance knows exactly which words were typed.
        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard let replacementString, let view = textView as? ChatTextView, !view.isPasting else { return true }
            // Text from another app (drag, Services) and text put back by undo or redo has no known typed origin.
            let undoing = textView.undoManager.map { $0.isUndoing || $0.isRedoing } ?? false
            model.pasteProvenance.edit(range, with: replacementString, in: textView.string,
                                       pasted: view.isReadingPasteboard || undoing)
            return true
        }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let before = model.session.draft
            model.liftedLink = nil                  // Command-Z after typing is the field's own undo
            model.session.draft = view.string
            model.ownerTyped(from: before)
            model.onInteraction?()
            model.composerChanged()
        }
    }
}

/// A text view that handles Return itself, so the panels' Return-to-send monitor (PanelCoordinator) leaves it alone:
/// the composer, where Return sends (APP-554), and a pasted text's editor, where Return is a new line (APP-1144).
protocol HandlesOwnReturn: NSTextView {}

/// A text view that takes keyboard focus when asked, waiting for its window to become key if it isn't yet (APP-784).
class KeyFocusTextView: NSTextView {
    /// APP-784: a focus request that came before its window was key: taken when the window becomes key.
    var pendingFocus = false
    private var keyObserver: NSObjectProtocol?

    /// Takes keyboard focus now when its window is key; otherwise as soon as it is.
    func focusWhenKey() {
        if let window, window.isKeyWindow {
            pendingFocus = false
            window.makeFirstResponder(self)
        } else {
            pendingFocus = true
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        guard let window else { return }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window,
                                                             queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.pendingFocus else { return }
                self.focusWhenKey()
            }
        }
        if pendingFocus { focusWhenKey() }
    }

    deinit { if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) } }

    override func resignFirstResponder() -> Bool {
        pendingFocus = false
        return super.resignFirstResponder()
    }
}

final class ChatTextView: KeyFocusTextView, HandlesOwnReturn {
    var pasteboard: NSPasteboard = .general
    var submit: (() -> Void)?
    /// A digit typed into the empty field: true when it picked one of the docked question's answers (QuestionDock).
    var digit: ((Int) -> Bool)?
    var didPaste: ((String, NSRange) -> Void)?
    /// A Command-V insertion already recorded through `didPaste`.
    private(set) var isPasting = false
    /// Text arriving from a pasteboard other than Command-V: a drop or a Services insertion.
    private(set) var isReadingPasteboard = false
    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76), !hasMarkedText() {
            if event.modifierFlags.contains(.shift) { insertNewlineIgnoringFieldEditor(nil) }
            else { submit?() }
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad])
        if string.isEmpty, flags.isEmpty, !hasMarkedText(), let typed = event.charactersIgnoringModifiers,
           typed.count == 1, let number = Int(typed), number >= 1, digit?(number) == true { return }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad])
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "v", isEditable {
            paste(nil)
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "z", isEditable, unliftLink?() == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    /// Files copied in Finder: attached as dropped files (false: FERB can't take files now, and the text pastes).
    var pasteFiles: (([URL]) -> Bool)?
    /// A copied picture with no file, as PNG data: attached as a file FERB writes (false: as `pasteFiles`).
    var pasteImage: ((Data) -> Bool)?
    /// A long text (LongPaste) held as a chip at this place of the field instead of filling it.
    var holdPaste: ((String, Int) -> Void)?
    /// A paste that is one web address, put in the field at this range: it lifts into the row as the link.
    var liftLink: ((String, NSRange) -> Void)?
    var unliftLink: (() -> Bool)?
    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        // Files win over the names Finder puts beside them; a picture with no file is attached (APP-933).
        switch ComposerPaste.content(pasteboard) {
        case .files:
            let urls = ComposerPaste.files(pasteboard)
            if !urls.isEmpty, pasteFiles?(urls) == true { return }
        case .image:
            if let png = ComposerPaste.png(pasteboard), pasteImage?(png) == true { return }
        case .text, .nothing:
            break
        }
        // Bracketed-paste markers copied out of a terminal never enter the draft (APP-713): clean-up only.
        guard let copied = pasteboard.string(forType: .string) else { return }
        let text = PasteMarkers.removed(from: copied)
        guard !text.isEmpty else { return }
        let selection = selectedRange()
        if LongPaste.isLong(text), let holdPaste {
            // As a paste in the field would, it replaces the selection; the removal is the owner's own edit.
            if selection.length > 0 { insertText("", replacementRange: selection) }
            holdPaste(text, selection.location)
            return
        }
        didPaste?(text, selection)
        isPasting = true
        defer { isPasting = false }
        insertText(text, replacementRange: selection)
        // the whole paste one link, place, time, person, number, address or colour: it lifts into the row as that thing
        if GivenLink.address(text) != nil || GivenKind.of(text) != nil, let liftLink {
            liftLink(text, NSRange(location: selection.location, length: (text as NSString).length))
        }
    }
    // A drag over the composer gives FERB its things like a drop anywhere on FERB (FileDropSession), never as path
    // text: words and links from another app become things, as the drop place takes them (re.given.drop). Words moved
    // within the field itself are still moved as AppKit moves them, and words dragged from FERB's own chat still
    // go in as words.
    weak var drops: FileDropSession?
    private func fileDrag(_ sender: NSDraggingInfo) -> FileDropSession? {
        let board = sender.draggingPasteboard
        guard FileDropSession.takes(board) else { return nil }
        if sender.draggingSource != nil, FileDropSession.onlyWords(board) { return nil }
        return drops
    }
    /// A promised file, a picture, a link or words dragged over the field reach it too (APP-931).
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        var types = super.acceptableDragTypes
        for type in FileDropSession.dragTypes where !types.contains(type) { types.append(type) }
        return types
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let drops = fileDrag(sender) { return drops.entered(.composer, sender.draggingPasteboard) }
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let drops = fileDrag(sender) { return drops.updated(.composer, sender.draggingPasteboard) }
        return super.draggingUpdated(sender)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        drops?.exited(.composer)
        super.draggingExited(sender)
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        drops?.exited(.composer)
        super.draggingEnded(sender)
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        fileDrag(sender) != nil ? true : super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let drops = fileDrag(sender) { return drops.drop(sender.draggingPasteboard) }
        return super.performDragOperation(sender)
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender, fileDrag(sender) != nil { return }
        super.concludeDragOperation(sender)
    }
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        isReadingPasteboard = true
        defer { isReadingPasteboard = false }
        return super.readSelection(from: pboard, type: type)
    }
}
