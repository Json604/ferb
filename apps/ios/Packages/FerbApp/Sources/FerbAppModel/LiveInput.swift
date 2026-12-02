import Foundation

/// Live typing into a terminal with the keyboard's own suggestions (PHN-857): the hidden text field's prefix diff,
/// ported from the owner's tested experiment (remote-session LiveTerminalInputView.kt). The field always holds four
/// zero-width spaces (the sentinel, which the keyboard takes as a word boundary) and then what was typed since the
/// last reset. Every change of it is compared with what was sent: the common prefix stays, the rest of the old text
/// is deleted with DEL (0x7F) and the new text typed, so each key reaches the terminal at once and an autocorrection
/// ("phoen" → "phone ") fixes the word in the terminal's own line. A Backspace into the sentinel is one DEL into the
/// terminal (Backspace works on an empty field forever); Enter is CR; a paste of several lines goes as one paste.
///
/// Counted in Unicode scalars, which is what a terminal's line editor deletes one DEL at a time (Kotlin counted UTF-16
/// units, the same for every character but emoji and other characters outside the BMP).
///
/// Two deliberate differences from the Kotlin (each named in LiveInputTests):
/// - an astral character (an emoji) is one DEL, not two;
/// - when the keyboard replaced the sentinel itself with text (not a Backspace into it), no DEL is sent for its
///   zero-width spaces (they were never in the terminal), and the field is set back to the whole sentinel and what is
///   synced, so the next key doesn't count the missing sentinel again (Kotlin left the field short of its sentinel and
///   deleted that many characters more on every later key).
public struct LiveInput: Equatable, Sendable {
    public static let sentinel = "\u{200B}\u{200B}\u{200B}\u{200B}"
    static let zwsp: Unicode.Scalar = "\u{200B}"
    static let del = "\u{7F}"
    /// The experiment's bound: past this many characters the field starts again at the next space.
    static let longLine = 240

    /// What one change sends, in order: keys as typed, or text of several lines as one paste.
    public enum Send: Equatable, Sendable {
        case keys(String)
        case paste(String)
    }

    /// What a change of the field asks for: what to send, and the field's new text when it must be set (nil: leave it).
    public struct Change: Equatable, Sendable {
        public var sends: [Send]
        public var field: String?
    }

    /// The text after the sentinel as the terminal has it.
    public private(set) var synced = ""

    public init() {}

    /// The field is back to the sentinel alone (a control key, Enter, the long-line bound): nothing is sent. Returns the
    /// field's text.
    @discardableResult
    public mutating func reset() -> String {
        synced = ""
        return Self.sentinel
    }

    /// The field's whole text is now `full` (the keyboard typed, corrected, deleted or pasted).
    public mutating func changed(_ full: String) -> Change {
        var out = Sends()
        let s = Array(full.unicodeScalars)
        let sentinel = Array(Self.sentinel.unicodeScalars)
        if !s.starts(with: sentinel) {
            // Backspace reached into the sentinel (or the keyboard replaced it)
            let remaining = s.prefix { $0 == Self.zwsp }.count
            let deleted = max(sentinel.count - remaining, 0)
            let leftover = Self.string(s.drop { $0 == Self.zwsp })
            let fromSentinel = leftover.isEmpty ? max(deleted, 1) : 0
            out.keys(String(repeating: Self.del, count: Self.count(synced) + fromSentinel))
            if leftover.isEmpty {
                return Change(sends: out.list, field: reset())
            }
            synced = ""
            let reset = submitOrDiff(prev: "", current: leftover, into: &out)
            return Change(sends: out.list, field: reset ? Self.sentinel : Self.sentinel + synced)
        }
        let current = Self.string(s.dropFirst(sentinel.count))
        let reset = submitOrDiff(prev: synced, current: current, into: &out)
        return Change(sends: out.list, field: reset ? Self.sentinel : nil)
    }

    /// Enter or a paste of several lines in `current`, else the diff. True when the field must go back to the sentinel.
    private mutating func submitOrDiff(prev: String, current: String, into out: inout Sends) -> Bool {
        let c = Array(current.unicodeScalars)
        let p = Array(prev.unicodeScalars)
        if let newline = c.firstIndex(of: "\n") {
            let delta = c.count - p.count
            var trimmed = c[...]
            while trimmed.last == "\n" { trimmed = trimmed.dropLast() }
            if delta > 2 && trimmed.contains("\n") {
                // a paste of several lines: what was typed goes, the paste goes as one (no Enter)
                if !p.isEmpty { out.keys(String(repeating: Self.del, count: p.count)) }
                out.paste(current)
                reset()
                return true
            }
            // Enter: what was typed before it, then CR
            Self.diff(p, Array(c[..<newline]), into: &out)
            out.keys("\r")
            reset()
            return true
        }
        Self.diff(p, c, into: &out)
        synced = current
        if c.count > Self.longLine && c.last == " " {
            reset()
            return true
        }
        return false
    }

    /// DEL for what of `prev` is past the common prefix, then what of `next` is.
    private static func diff(_ prev: [Unicode.Scalar], _ next: [Unicode.Scalar], into out: inout Sends) {
        if prev == next { return }
        var common = 0
        while common < prev.count && common < next.count && prev[common] == next[common] { common += 1 }
        if prev.count > common { out.keys(String(repeating: del, count: prev.count - common)) }
        if next.count > common { out.keys(string(next[common...])) }
    }

    static func count(_ s: String) -> Int { s.unicodeScalars.count }

    static func string<S: Sequence>(_ scalars: S) -> String where S.Element == Unicode.Scalar {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: scalars)
        return String(v)
    }

    /// Sends in order, keys that follow each other joined (the terminal gets the same bytes in the same order).
    private struct Sends {
        var list: [Send] = []
        mutating func keys(_ k: String) {
            guard !k.isEmpty else { return }
            if case .keys(let before)? = list.last {
                list[list.count - 1] = .keys(before + k)
            } else {
                list.append(.keys(k))
            }
        }
        mutating func paste(_ p: String) { list.append(.paste(p)) }
    }
}
