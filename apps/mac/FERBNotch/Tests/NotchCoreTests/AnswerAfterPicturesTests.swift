import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// The owner's chat of 2026-12-05: four pictures sent with no words, FERB's "What would you like me to do with the
/// attached images?", his "nothing", FERB's "No action.". FERB's reply after the pictures must fit its words like every
/// other reply, never stretched to the chat's width or clipped. Invented pictures only.
@MainActor
final class AnswerAfterPicturesTests: XCTestCase {
    static let question = "What would you like me to do with the attached images?"

    /// The notch chat's width he has set (wider than the standard 440).
    static let width: CGFloat = 537.421875

    private func model(_ name: String, width: CGFloat = AnswerAfterPicturesTests.width) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-answer-width-\(name)"))
        model.preferredPanelWidth = width
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        return model
    }

    private func pictures() throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-answer-width-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let colours: [(NSColor, NSColor)] = [(.systemTeal, .systemYellow), (.systemPurple, .systemOrange),
                                              (.systemBlue, .systemPink), (.systemGreen, .systemIndigo)]
        return try colours.enumerated().map { index, pair in
            let image = NSImage(size: CGSize(width: 900, height: 1200), flipped: false) { rect in
                NSGradient(starting: pair.0, ending: pair.1)?.draw(in: rect, angle: -90)
                return true
            }
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let url = dir.appendingPathComponent("Screenshot \(index + 1).png")
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
            return url
        }
    }

    /// The engine's entries as his database held them: a message with only pictures (or with `words`), its inline
    /// reply, "nothing", "No action.".
    private func archive(words: String, files: [URL]) -> ConversationArchive {
        var pos = 0
        // today's chat, whatever day the test runs (a fixed day left Today empty the day after)
        let day: String = {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            return f.string(from: Date())
        }()
        let noon: String = {
            let f = ISO8601DateFormatter()
            return f.string(from: Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date())
        }()
        func entry(_ kind: String, _ body: [String: Any], answers: String? = nil) -> [String: Any] {
            pos += 1
            var value: [String: Any] = ["id": "e\(pos)", "conversation_id": "c1", "pos": pos, "seq": pos, "rev": 1,
                                        "kind": kind, "state": "done", "request_id": "r\((pos + 1) / 2)",
                                        "created_at": noon, "day": day, "body": body]
            if let answers { value["answers"] = answers; value["placement"] = "inline" }
            return value
        }
        func reply(_ text: String) -> [String: Any] {
            ["from": "reply", "text": text, "status": "done", "verified": false, "artifacts": [] as [Any],
             "asks": false]
        }
        let entries: [[String: Any]] = [
            entry("message", ["text": words, "hidden": [] as [Any], "attachments": files.map(\.path)]),
            entry("answer", reply(Self.question), answers: "e1"),
            entry("message", ["text": "nothing", "hidden": [] as [Any], "attachments": [] as [Any]]),
            entry("answer", reply("No action."), answers: "e3"),
        ]
        return EntryFold.archive(json: entries)
    }

    /// The open notch drawn off screen, kept so a test can change the chat and draw it again.
    @MainActor private final class Stage {
        let host: NSHostingView<AnyView>
        let window: NSWindow

        init(_ model: NotchModel) {
            model.expand()
            let presentation = NotchPresentation()
            let size = CGSize(width: model.bodyWidth, height: max(434, model.cutoutHeight + model.bodyHeight))
            let canvas = CGSize(width: size.width + 16, height: size.height + 12)
            presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
            host = NSHostingView(rootView: AnyView(NotchView(model: model, presentation: presentation)
                .environment(\.colorScheme, .dark).background(Color.black)))
            host.appearance = NSAppearance(named: .darkAqua)
            host.sizingOptions = []
            host.frame = CGRect(origin: .zero, size: canvas)
            window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host                                     // never ordered front
            presentation.present(size: size, expanded: true, animate: false) {}
            settle()
        }

        func settle() {
            for _ in 0..<12 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            host.layoutSubtreeIfNeeded()
        }

        func shot(_ name: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["FERB_ANSWER_WIDTH_SHOTS"], !dir.isEmpty else { return }
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }

        /// Each chat text drawn, by its words: its frame in the notch.
        func texts() -> [String: CGRect] {
            var texts: [String: CGRect] = [:]
            func walk(_ view: NSView) {
                if let text = view as? NSTextView, !text.string.isEmpty, !text.isHiddenOrHasHiddenAncestor {
                    texts[text.string] = text.convert(text.bounds, to: host)
                }
                view.subviews.forEach(walk)
            }
            walk(host)
            return texts
        }
    }

    func testTheReplyAfterPicturesFitsItsWords() throws {
        let files = try pictures()
        let pictured = model("pictures")
        pictured.savedConversation = archive(words: "", files: files)
        let one = Stage(pictured)
        try one.shot("saved-reply-after-pictures")
        let afterPictures = one.texts()

        let worded = model("words")
        worded.savedConversation = archive(words: "Here are four screenshots.", files: [])
        let two = Stage(worded)
        try two.shot("saved-reply-after-words")
        let afterWords = two.texts()

        let a = try XCTUnwrap(afterPictures[Self.question], "\(afterPictures)")
        let b = try XCTUnwrap(afterWords[Self.question], "\(afterWords)")
        XCTAssertEqual(a.width, b.width, accuracy: 0.5, "the reply after pictures is drawn at another width: \(a) vs \(b)")
        XCTAssertEqual(a.minX, b.minX, accuracy: 0.5, "the reply after pictures starts elsewhere: \(a) vs \(b)")
    }

    /// The narrowest notch chat (360), where the pictures' grid was wider than the chat, and the standard one (440).
    // decision: APP-1192
    func testTheReplyAfterPicturesFitsItsWordsNarrow() throws {
        let files = try pictures()
        for width: CGFloat in [360, 440] {
            let pictured = model("pictures-\(Int(width))", width: width)
            pictured.savedConversation = archive(words: "", files: files)
            let one = Stage(pictured)
            try one.shot("\(Int(width))-reply-after-pictures")
            let worded = model("words-\(Int(width))", width: width)
            worded.savedConversation = archive(words: "Here are four screenshots.", files: [])
            let two = Stage(worded)
            try two.shot("\(Int(width))-reply-after-words")
            let a = try XCTUnwrap(one.texts()[Self.question])
            let b = try XCTUnwrap(two.texts()[Self.question])
            let next = try XCTUnwrap(one.texts()["No action."])
            XCTAssertEqual(a.width, b.width, accuracy: 0.5, "at \(width) the reply after pictures is drawn at another width: \(a) vs \(b)")
            XCTAssertEqual(a.minX, b.minX, accuracy: 0.5, "at \(width) the reply after pictures starts elsewhere: \(a) vs \(b)")
            XCTAssertEqual(a.minX, next.minX, accuracy: 0.5, "at \(width) the reply after pictures isn't where FERB's next reply starts")
        }
    }

    /// The same chat as it happened: the pictures sent from the composer, FERB's reply streamed in, then "nothing".
    func testTheReplyAfterPicturesFitsItsWordsLive() throws {
        let files = try pictures()
        func send(_ model: NotchModel, _ words: String, _ sources: [URL]) -> UUID {
            model.session = NotchSession()
            model.session.draft = words
            model.session.attach(sources)
            let id = model.session.beginWork()!
            model.session.draft = ""                       // sent: the composer is empty again
            model.conversation.begin(id: id, request: words, sources: sources)
            return id
        }
        func run(_ words: String, _ sources: [URL], _ name: String) throws -> [String: CGRect] {
            let model = model(name)
            let stage = Stage(model)
            let first = send(model, words, sources)
            stage.settle()
            var said = ""
            for word in Self.question.split(separator: " ", omittingEmptySubsequences: false) {
                let delta = (said.isEmpty ? "" : " ") + word
                said += delta
                model.receiveChatEvent(["type": "reply_delta", "text": delta], localID: first)
                stage.settle()
            }
            model.receiveChatEvent(["type": "reply", "text": Self.question], localID: first)
            stage.settle()
            let second = send(model, "nothing", [])
            stage.settle()
            model.receiveChatEvent(["type": "reply", "text": "No action."], localID: second)
            stage.settle()
            try stage.shot(name)
            return stage.texts()
        }
        let afterPictures = try run("", files, "live-reply-after-pictures")
        let afterWords = try run("Here are four screenshots.", [], "live-reply-after-words")
        let a = try XCTUnwrap(afterPictures[Self.question], "\(afterPictures)")
        let b = try XCTUnwrap(afterWords[Self.question], "\(afterWords)")
        XCTAssertEqual(a.width, b.width, accuracy: 0.5, "the reply after pictures is drawn at another width: \(a) vs \(b)")
        XCTAssertEqual(a.minX, b.minX, accuracy: 0.5, "the reply after pictures starts elsewhere: \(a) vs \(b)")
    }
}
