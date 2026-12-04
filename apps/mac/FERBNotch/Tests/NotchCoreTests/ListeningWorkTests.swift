import AppKit
import Combine
import Darwin
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// Owner 2026-12-04: "in mac app the animation is lagggina a LOTTT". The listening shape (Silk, APP-1172) in the real
/// notch, on a long day's chat, fed by a stand-in microphone at the tap's own pace (one 20 ms frame about every 21 ms,
/// as AVAudioEngine's 1024-sample buffers bring them at 48 kHz) for two seconds of speech, with the recognizer's words
/// arriving every 300 ms. Counted: the main thread's own time (its CPU clock, so a loaded machine's waiting doesn't
/// count), announcements of the model every chat view observes, evaluations of the transcript and the composer, and how
/// often Silk was drawn again.
@MainActor
final class ListeningWorkTests: XCTestCase {
    struct Listening: CustomStringConvertible {
        var seconds = 0.0
        var mainCPU = 0.0
        var model = 0
        var transcript = 0
        var composer = 0
        var silk = 0
        /// Milliseconds of voice each drawing moves on (the voice runs at 1000 ms a second).
        var stepMs: Double { silk == 0 ? 0 : seconds * 1000 / Double(silk) }
        var description: String {
            String(format: "seconds=%.2f mainThread=%.1fms/s model=%d transcript=%d composer=%d silkDraws=%d (%.0f/s, %.0f ms of voice a drawing)",
                   seconds, mainCPU * 1000 / seconds, model, transcript, composer, silk, Double(silk) / seconds, stepMs)
        }
    }

    private func settle(_ window: NSWindow, _ seconds: TimeInterval = 0.4) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// Until no message has been typeset for 0.3 s (DragWorkTests.quiet), at most 5 s.
    private func quiet(_ window: NSWindow) {
        var last = ChatWork.textLayouts, still = Date()
        let end = Date().addingTimeInterval(5)
        while Date() < end {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            if ChatWork.textLayouts != last { last = ChatWork.textLayouts; still = Date() }
            else if Date().timeIntervalSince(still) >= 0.3 { return }
        }
    }

    private static func threadCPU() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
    }

    /// Two seconds of the spoken sample through the stand-in microphone, the run loop turning as the app's does. The
    /// frames come as AVAudioEngine's tap brings them on macOS: its buffers are 100 to 400 ms whatever is asked
    /// (AVAudioNode.h), so five 20 ms frames each 100 ms.
    private func speak(_ model: NotchModel, _ microphone: ProbeVoice, _ window: NSWindow) -> Listening {
        var bag: [AnyCancellable] = []
        var out = Listening()
        model.objectWillChange.sink { _ in out.model += 1 }.store(in: &bag)
        let start = (ChatWork.transcript, ChatWork.composer, VoiceSilk.draws)
        let said = "remind me to call Sam about the launch notes on Friday morning please".split(separator: " ")
        let began = Date(), cpu = Self.threadCPU()
        var sent = 0, heard = 0
        while true {
            let now = Date().timeIntervalSince(began)
            if now >= 2 { break }
            let due = Int(now / Self.buffer) * Self.perBuffer
            if due > sent {
                let frames = (sent..<due).map { SpokenSample.frame(at: 1.2 + Double($0) * VoiceSignal.step) }
                microphone.frames?(frames)
                sent = due
            }
            let count = Int(now / 0.3)
            if count > heard, count <= said.count {
                microphone.update?(said.prefix(count).joined(separator: " "))
                heard = count
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        }
        out.seconds = Date().timeIntervalSince(began)
        out.mainCPU = Self.threadCPU() - cpu
        out.transcript = ChatWork.transcript - start.0
        out.composer = ChatWork.composer - start.1
        out.silk = VoiceSilk.draws - start.2
        withExtendedLifetime(bag) {}
        withExtendedLifetime(window) {}
        return out
    }

    /// Before (build ad3204c8): Silk moved ten times a second, by 105 ms of voice each time, as the tap's batches came.
    private func check(_ work: Listening, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(work.model, 7, "only the recognizer's words reach the model", file: file, line: line)
        XCTAssertEqual(work.composer, 0, "the composer is never evaluated again", file: file, line: line)
        XCTAssertGreaterThan(Double(work.silk) / work.seconds, 30, "Silk moves on the display's frames", file: file, line: line)
        XCTAssertLessThan(work.stepMs, 34, "by at most two frames of voice at a time", file: file, line: line)
    }

    private static let buffer = 0.1
    private static let perBuffer = 5

    private func notch(_ microphone: ProbeVoice) throws -> (PanelCoordinator, NSWindow) {
        _ = NSApplication.shared
        guard NSScreen.screens.first != nil else { throw XCTSkip("Needs a display") }
        let defaults = scratchDefaults("ListeningWork")
        NotchDocking.save(false, in: defaults)
        defaults.set("top", forKey: "notch.indicatorEdge")
        let model = NotchModel(rpc: ScriptedRPC(), preferences: defaults, microphone: microphone)
        model.conversation = try TranscriptScrollProbeTests.archive(day: Date(), entries: 60)
        let coordinator = PanelCoordinator(model: model, defaults: defaults, windows: { [] })
        coordinator.hoverWait = { _ in }
        addTeardownBlock { coordinator.tearDown() }
        coordinator.updateScreen()
        coordinator.model.expand(focus: false)
        let window = try XCTUnwrap(coordinator.indicatorControl?.window)
        settle(window)
        quiet(window)
        return (coordinator, window)
    }

    // decision: APP-1172, APP-1176
    func testListeningInTheComposerDrawsSilkAndNothingElse() throws {
        let microphone = ProbeVoice()
        let (coordinator, window) = try notch(microphone)
        coordinator.model.startDictation()
        XCTAssertEqual(coordinator.model.listeningPlace, .composer)
        settle(window)
        let work = speak(coordinator.model, microphone, window)
        print("LISTEN composer: \(work)")
        check(work)
        coordinator.model.finishVoice()
        microphone.completion?(.success("remind me"))
    }

    // decision: APP-1172, APP-1176
    func testListeningInThePanelDrawsSilkAndNothingElse() throws {
        let microphone = ProbeVoice()
        let (coordinator, window) = try notch(microphone)
        coordinator.model.collapse()
        coordinator.model.hasHardwareNotch = false
        settle(window)
        coordinator.model.beginHeldVoice()
        XCTAssertEqual(coordinator.model.listeningPlace, .panel)
        settle(window)
        let work = speak(coordinator.model, microphone, window)
        print("LISTEN panel: \(work)")
        check(work)
        coordinator.model.finishHeldVoice()
        microphone.completion?(.success("remind me"))
    }
    /// Owner 2026-12-04: "after dictation the cursor comes to the front, fix it to be where the last word is". The words
    /// go into a new field (the composer gives way to the dictating field while he speaks); the insertion point sits
    /// after the last word, and stays there when the field takes the keyboard.
    // decision: APP-568, APP-1177
    func testAfterDictationTheInsertionPointIsAfterTheLastWord() throws {
        let microphone = ProbeVoice()
        let (coordinator, window) = try notch(microphone)
        let model = coordinator.model
        for (before, said) in [("", "Hello there, remind me to call Sam"), ("Book a table", "for four tonight")] {
            model.session.draft = before
            settle(window, 0.2)
            model.startDictation()
            settle(window, 0.2)
            XCTAssertTrue(views(ChatTextView.self, in: try XCTUnwrap(window.contentView)).isEmpty,
                          "the dictating field holds the words while he speaks")
            microphone.update?(said)
            model.finishVoice()
            microphone.completion?(.success(said))
            settle(window, 0.3)
            let field = try XCTUnwrap(views(ChatTextView.self, in: try XCTUnwrap(window.contentView)).first)
            let words = before.isEmpty ? said : before + " " + said
            XCTAssertEqual(field.string, words)
            XCTAssertEqual(field.selectedRange(), NSRange(location: words.utf16.count, length: 0), "after the last word")
            window.makeFirstResponder(field)
            settle(window, 0.1)
            XCTAssertEqual(field.selectedRange(), NSRange(location: words.utf16.count, length: 0), "and it stays there")
        }
    }

    /// A draft put back from outside that isn't words added at the end keeps the owner's place, as before.
    // decision: APP-568, APP-1177
    func testADraftChangedElsewhereKeepsTheSelectionWithinIt() {
        let field = ChatTextView()
        field.string = "Book a table for four"
        field.setSelectedRange(NSRange(location: 5, length: 1))
        ChatInput.take("Book two tables", into: field)
        XCTAssertEqual(field.selectedRange(), NSRange(location: 5, length: 1))
        ChatInput.take("", into: field)
        XCTAssertEqual(field.selectedRange(), NSRange(location: 0, length: 0))
        ChatInput.take("Hello", into: field)
        XCTAssertEqual(field.selectedRange(), NSRange(location: 5, length: 0), "words added after: the end")
    }

    /// Owner 2026-12-04: "on keypress of dictation the notch isnt coming for the listen". The voice chord with the notch
    /// closed in the hardware notch shows the drop below the housing (VOICE.md, APP-1172); the window's shape was the
    /// housing's outline alone, so the drop was drawn outside it and never seen. The window takes it in now, and the
    /// previous app keeps the keyboard (APP-552).
    // decision: APP-1172, APP-552, APP-971
    func testTheChordFromAClosedNotchShowsTheDrop() throws {
        _ = NSApplication.shared
        guard NSScreen.screens.first != nil else { throw XCTSkip("Needs a display") }
        let defaults = scratchDefaults("ListeningChord")
        NotchDocking.save(true, in: defaults)
        let microphone = ProbeVoice()
        let model = NotchModel(rpc: ScriptedRPC(), preferences: defaults, microphone: microphone)
        let coordinator = PanelCoordinator(model: model, defaults: defaults, windows: { [] })
        coordinator.hoverWait = { _ in }
        addTeardownBlock { coordinator.tearDown() }
        coordinator.updateScreen()
        guard model.isNotchDocked, model.hasHardwareNotch else { throw XCTSkip("Needs a display with a camera housing") }
        let backdrop = coordinator.presentation.backdrop
        XCTAssertFalse(model.expanded)
        model.beginHeldVoice()                          // what the held right Command + Option call (PanelCoordinator)
        let window = try XCTUnwrap(backdrop.window)
        settle(window, 0.6)
        XCTAssertTrue(model.voiceDropShows)
        XCTAssertTrue(window.isVisible, "the notch comes for the listening")
        XCTAssertEqual(window.frame.width, NotchModel.dropPanelSize.width, accuracy: 1)
        XCTAssertEqual(window.frame.height, NotchModel.dropPanelSize.height, accuracy: 1)
        // the window's shape (the backdrop's mask image, when there is one) takes in the drop's middle, below the housing
        let middle = CGPoint(x: backdrop.bounds.midX, y: model.cutoutHeight + 40)
        if let mask = backdrop.maskImage, let image = mask.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let bitmap = NSBitmapImageRep(cgImage: image)
            let alpha = bitmap.colorAt(x: Int(middle.x * CGFloat(bitmap.pixelsWide) / mask.size.width),
                                       y: Int(middle.y * CGFloat(bitmap.pixelsHigh) / mask.size.height))?.alphaComponent ?? 0
            XCTAssertGreaterThan(alpha, 0.5, "the drop is inside the window's shape")
        }
        XCTAssertFalse(window.isKeyWindow, "the previous app keeps the keyboard")
        model.finishHeldVoice()
        microphone.completion?(.success("remind me"))
        settle(window, 0.6)
        XCTAssertTrue(model.expanded, "letting go opens the chat with the words")
        XCTAssertNotNil(backdrop.maskImage, "the chat has its outline as the window's shape again")
    }

    private func views<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { views(type, in: $0) }
    }
}

/// The microphone, stood in: what the model hands it, kept for the test to drive.
final class ProbeVoice: VoiceCapturing {
    var update: ((String) -> Void)?
    var frames: (([VoiceFrame]) -> Void)?
    var completion: ((Result<String, Error>) -> Void)?

    func start(update: @escaping (String) -> Void, level: @escaping ([VoiceFrame]) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) {
        self.update = update
        self.frames = level
        self.completion = completion
    }

    func finish() {}
    func cancel() { completion = nil }
}
