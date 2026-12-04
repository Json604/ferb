import AppKit
import FerbKit
import NotchCore
import SwiftUI

/// A long written answer as a document (APP-1192, re.thing.answers "A long answer" and "Reading it", the lab's way A in
/// re.thing.ways): in a request's slip, an answer taller than the chat area (APP-725's own measure, by the height the
/// owner set, APP-587) arrives as its first page, its name, its length, its first lines fading, and Read; Read opens it
/// in the notch as a page, with Chat, Copy and Save as a file. A plain answer out of a slip keeps its fold.
struct LongAnswer: Equatable {
    let title: String
    let words: String
    /// "From Lease agreement.pdf": what he gave it, when one file.
    let from: String?

    /// The answer's parts: each heading with the words under it (the words before the first heading are a part with
    /// no heading).
    var parts: [(title: String?, words: String)] {
        var out: [(String?, String)] = []
        var heading: String?
        var lines: [String] = []
        func close() {
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if heading != nil || !body.isEmpty { out.append((heading, body)) }
            lines = []
        }
        for line in words.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let text = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { close(); heading = text; continue }
            }
            lines.append(line)
        }
        close()
        return out.map { (title: $0.0, words: $0.1) }
    }

    /// How many words (as a person counts them).
    var wordCount: Int {
        words.split { $0.isWhitespace || $0.isNewline }.filter { $0.contains { $0.isLetter || $0.isNumber } }.count
    }

    /// "1,400 words · 6 parts" (parts only when it has headings).
    var length: String {
        let count = wordCount
        let rounded = count >= 1000 ? (count + 50) / 100 * 100 : count
        let words = rounded.formatted(.number) + " words"
        let headed = parts.filter { $0.title != nil }.count
        return headed > 1 ? words + " · \(headed) parts" : words
    }

    var caption: String { [from.map { "From " + $0 }, length].compactMap { $0 }.joined(separator: " · ") }

    /// The first words, as plain text, for the fading lines under the thing.
    var firstLines: String {
        let first = parts.first { !$0.words.isEmpty }?.words ?? words
        return Self.plain(first)
    }

    /// The words with their bold, italics and links kept, safe links only (APP-589).
    static func inline(_ markdown: String) -> AttributedString { AnswerReaderView.inline(markdown) }

    static func plain(_ markdown: String) -> String {
        let attributed = try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return attributed.map { String($0.characters) } ?? markdown
    }

    /// Taller than the chat area at this width: the same measure APP-725 folds by, worked out before layout from the
    /// words' lines at the body's size (a line per paragraph's wrapped length, a blank between blocks).
    static func isLong(_ text: String, width: CGFloat, viewport: CGFloat) -> Bool {
        let font = NSFont.systemFont(ofSize: Ink.body.size)
        let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))
        let average = ("abcdefghijklmnopqrstuvwxyz ABCDE" as NSString).size(withAttributes: [.font: font]).width / 32
        let perLine = max(20, Int(width / average))
        var lines = 0
        for paragraph in text.components(separatedBy: "\n") {
            let count = paragraph.trimmingCharacters(in: .whitespaces).count
            lines += count == 0 ? 1 : (count + perLine - 1) / perLine
        }
        return CGFloat(lines) * lineHeight > viewport
    }
}

/// Which long answer the notch is reading, if any: one at a time, gone when the owner goes back to the chat.
@MainActor
final class AnswerReader: ObservableObject {
    static let shared = AnswerReader()
    @Published var reading: LongAnswer?
}

/// The document in the slip: its page, its name, its length, where it came from, Read, and its first lines fading.
struct LongAnswerThing: View {
    let answer: LongAnswer
    @ObservedObject private var reader = AnswerReader.shared
    @Environment(\.cardsLive) private var live

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ThingRow(answer.title, line: answer.length, foot: answer.from.map { "From " + $0 }) {
                PageBlock()
            } verbs: {
                Verb("Read") { withAnimation(Motion.move) { reader.reading = answer } }
            }
            FirstLines(text: answer.firstLines)
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(Motion.move) { reader.reading = answer } }
    }
}

/// The long answer opened: the notch becomes a page to read, and the chat is one click away.
struct AnswerReaderView: View {
    let answer: LongAnswer
    @ObservedObject var model: NotchModel
    @ObservedObject private var reader = AnswerReader.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Button {
                    withAnimation(Motion.move) { reader.reading = nil }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold))
                        Text("Chat")
                    }
                }
                .buttonStyle(.ferb(.quiet, compact: true))
                .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                Verb("Copy", .quiet) { model.copyText(answer.words) }
                Verb("Save as a file") { save() }
            }
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(answer.title).ink(.title)
                        Text(answer.caption).ink(.caption, .faint)
                    }
                    ForEach(Array(answer.parts.enumerated()), id: \.offset) { _, part in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            if let title = part.title { Text(title).ink(.strong) }
                            if !part.words.isEmpty {
                                Text(LongAnswer.inline(part.words)).ink(.body, .dim).lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, Space.l)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.85), .init(color: .black.opacity(0.15), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
    }

    /// The words with their bold, italics and links kept, safe links only (APP-589).
    static func inline(_ markdown: String) -> AttributedString {
        var text = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(markdown)
        for run in text.runs where run.link != nil {
            if let scheme = run.link?.scheme?.lowercased(), !["https", "http", "mailto"].contains(scheme) {
                text[run.range].link = nil
            }
        }
        return text
    }

    /// Save as a file: where he chooses, as Markdown under the answer's name.
    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = answer.title.replacingOccurrences(of: "/", with: "-") + ".md"
        guard AppWindowPresentation.runModal(panel) == .OK, let target = panel.url else { return }   // on this Space (APP-796)
        do {
            try ("# " + answer.title + "\n\n" + answer.words).write(to: target, atomically: true, encoding: .utf8)
        } catch {
            model.showProblem(error, otherwise: "FERB couldn’t save the answer.")
        }
    }
}
