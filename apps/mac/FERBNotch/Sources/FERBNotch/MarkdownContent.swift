import AppKit
import SwiftUI
import NotchCore
import FerbKit

private struct SelectableTextGenerationKey: EnvironmentKey {
    static let defaultValue = 0
}
extension EnvironmentValues {
    var selectableTextGeneration: Int {
        get { self[SelectableTextGenerationKey.self] }
        set { self[SelectableTextGenerationKey.self] = newValue }
    }
}

/// Text and native layout only: no web view, scripts, remote image loads, or automatic link visits.
struct MarkdownContent: View, Equatable {
    let source: String
    let baseSize: CGFloat
    let note: String?
    let lines: [String]
    /// The dim ink for the words (an answer's Details, notch.chat.ferb).
    let secondary: Bool
    init(_ source: String, size: CGFloat = Ink.body.size, note: String? = nil, lines: [String] = [],
         secondary: Bool = false) {
        self.source = source; self.baseSize = size; self.note = note; self.lines = lines; self.secondary = secondary
    }

    var body: some View {
        // code's "Not done:" lines (ORCH-651) come out of the words and are drawn small, as the note is (APP-978)
        let gapped = GapLines(source)
        NativeMessageText(MessageTextAttributes.joined([
            MarkdownTextAttributes.make(gapped.body, size: baseSize, secondary: secondary),
            MarkdownTextAttributes.annotations(note: note, lines: lines, gaps: gapped.reasons, size: baseSize)
        ]))
    }
}

/// Paragraphs, lists, code and tables share one text storage, so native selection
/// and Command-A/Command-C work across the entire message. Parsing stays inert.
enum MarkdownTextAttributes {
    /// Code's own lines under the words: each "Not done:" reason (APP-978), "Couldn't confirm:" and code's other lines,
    /// small (the kit's Caveat: 12, the labels bold amber, the words in the dim ink; the other lines 11).
    static func annotations(note: String?, lines: [String], gaps: [String] = [], size: CGFloat = Ink.body.size) -> NSAttributedString {
        var parts: [NSAttributedString] = []
        if !gaps.isEmpty {
            let small = Ink.note.size
            let block = NSMutableAttributedString(string: "")
            for (i, reason) in gaps.enumerated() {
                if i > 0 { block.append(plain("\n", size: small)) }
                let label = NSMutableAttributedString(attributedString: plain(GapLines.label, size: small, bold: true))
                label.addAttribute(.foregroundColor, value: NSColor(Palette.amber),
                                   range: NSRange(location: 0, length: label.length))
                block.append(label)
                block.append(plain(" " + reason, size: small, secondary: true))
            }
            parts.append(block)
        }
        if let note {
            let label = NSMutableAttributedString(attributedString: plain("Couldn't confirm: ", size: Ink.note.size, bold: true))
            label.addAttribute(.foregroundColor, value: NSColor(Palette.amber),
                               range: NSRange(location: 0, length: label.length))
            label.append(plain(note, size: Ink.note.size, secondary: true))
            parts.append(label)
        }
        // what didn't happen after the turn, in FERB's words (ORCH-789): note size, the dim ink (notch.chat.ferb)
        parts += lines.map { plain($0, size: Ink.note.size, secondary: true) }
        return MessageTextAttributes.joined(parts)
    }

    static func make(_ source: String, size: CGFloat, secondary: Bool = false) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "")
        for block in MarkdownDocument(source).blocks {
            if result.length > 0 {
                // The smaller blank line keeps the previous nine-point block rhythm.
                result.append(plain("\n", size: size))
                result.append(plain("\n", size: 7))
            }
            result.append(render(block, size: size, secondary: secondary))
        }
        return result
    }

    private static func plain(_ source: String, size: CGFloat, secondary: Bool = false,
                              markdown: Bool = false, bold: Bool = false, mono: Bool = false) -> NSAttributedString {
        MessageTextAttributes.make(source, size: size, secondary: secondary, markdown: markdown,
                                   bold: bold, monospaced: mono, alignment: .left)
    }

    private static func render(_ block: MarkdownDocument.Block, size: CGFloat, secondary: Bool) -> NSAttributedString {
        switch block {
        case .paragraph(let text): return plain(text, size: size, secondary: secondary, markdown: true)
        case .heading(let text, let level):
            return plain(text, size: level == 1 ? 17 : (level == 2 ? 15 : 13), markdown: true, bold: true)
        case .listItem(let text, let marker, let level):
            let result = NSMutableAttributedString(attributedString: plain(marker + "\t", size: size, secondary: true))
            result.append(plain(text, size: size, secondary: secondary, markdown: true))
            let paragraph = NSMutableParagraphStyle()
            paragraph.firstLineHeadIndent = CGFloat(level * 12)
            paragraph.headIndent = paragraph.firstLineHeadIndent + 20
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
            result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: result.length))
            return result
        case .quote(let text):
            // the kit's quote (notch.chat.ferb, Formatting): note size, the dim ink, italic, a 2 pt faint bar before it
            let quote = NSMutableAttributedString(attributedString: plain(text, size: Ink.note.size, secondary: true, markdown: true))
            quote.enumerateAttribute(.font, in: NSRange(location: 0, length: quote.length)) { font, range, _ in
                guard let font = font as? NSFont else { return }
                quote.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask), range: range)
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.firstLineHeadIndent = Space.s
            paragraph.headIndent = Space.s
            quote.addAttributes([.paragraphStyle: paragraph, .messageBlockBar: NSColor(Tone.textFaint)],
                                range: NSRange(location: 0, length: quote.length))
            return quote
        case .code(let text, let language):
            let result = NSMutableAttributedString(string: "")
            if !language.isEmpty { result.append(plain(language + "\n", size: 9, secondary: true)) }
            result.append(plain(text, size: 11, mono: true))
            return inset(result, fill: .black.withAlphaComponent(0.25))
        case .table(let headers, let rows, let alignments):
            return table(headers: headers, rows: rows, alignments: alignments, size: size)
        case .divider:
            return plain("────────────────────────", size: 9, secondary: true)
        }
    }

    private static func inset(_ text: NSAttributedString, fill: NSColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = 6
        paragraph.headIndent = 6
        paragraph.tailIndent = -6
        let result = NSMutableAttributedString(attributedString: text)
        result.addAttributes([.paragraphStyle: paragraph, .messageBlockFill: fill], range: NSRange(location: 0, length: result.length))
        return result
    }

    /// The kit's table (notch.chat.ferb, Formatting): note size, the header semibold in the ink, the rows in the dim ink
    /// with even digits, a hairline between rows, on black at 18 % with the inner corner.
    private static func table(headers: [String], rows: [[String]], alignments: [MarkdownDocument.Alignment],
                              size: CGFloat) -> NSAttributedString {
        let table = NSTextTable()
        table.numberOfColumns = headers.count
        table.setContentWidth(100, type: .percentageValueType)
        table.layoutAlgorithm = .fixedLayoutAlgorithm
        table.collapsesBorders = true
        let all = [headers] + rows
        let result = NSMutableAttributedString(string: "")
        for (rowIndex, row) in all.enumerated() {
            for column in headers.indices {
                let block = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setContentWidth(100 / CGFloat(headers.count), type: .percentageValueType)
                block.setWidth(Space.s, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(Space.s, type: .absoluteValueType, for: .padding, edge: .maxX)
                block.setWidth(5, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(5, type: .absoluteValueType, for: .padding, edge: .maxY)
                if rowIndex < all.count - 1 {                       // the kit's Hairline between rows
                    block.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY)
                    block.setBorderColor(NSColor(Tone.hairline), for: .maxY)
                }
                let paragraph = NSMutableParagraphStyle()
                paragraph.textBlocks = [block]
                paragraph.alignment = alignments[column] == .trailing ? .right : (alignments[column] == .center ? .center : .left)
                let value = column < row.count ? row[column] : ""
                let cell = NSMutableAttributedString(attributedString: plain(value + "\n", size: Ink.note.size,
                                                                             secondary: rowIndex > 0, markdown: true,
                                                                             bold: rowIndex == 0))
                cell.enumerateAttribute(.font, in: NSRange(location: 0, length: cell.length)) { font, range, _ in
                    guard let font = font as? NSFont, !font.fontDescriptor.symbolicTraits.contains(.monoSpace) else { return }
                    let weight: NSFont.Weight = rowIndex == 0 ? .semibold : .regular
                    cell.addAttribute(.font, value: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: weight), range: range)
                }
                cell.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: cell.length))
                result.append(cell)
            }
        }
        result.addAttribute(.messageBlockFill, value: NSColor.black.withAlphaComponent(0.18),
                            range: NSRange(location: 0, length: result.length))
        result.addAttribute(.messageBlockRadius, value: Radius.inner, range: NSRange(location: 0, length: result.length))
        return result
    }
}
