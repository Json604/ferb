import Foundation

/// What he pasted that the message box holds as a thing instead of words (APP-1192, the redesign's re.phone.given and
/// re.given.phone; FERB.app's held pastes, APP-934, APP-935): a paste that is wholly one web address becomes its page's
/// tile, a paste over the lab's limit its "Pasted text" tile. Each keeps its place in the words (UTF-16) through his later
/// edits; on Send it goes back in at that place exactly as pasted, so what reaches the Mac is the text he pasted.
public struct HeldThing: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case link(url: String)
        case paste(text: String)
    }
    public let id: Int
    public let kind: Kind
    /// Its place in the box's words, in UTF-16 units.
    public internal(set) var location: Int

    /// What its tile shows, as a sent message's paste or address shows it: an address and its site (its host without
    /// "www."), a paste's first words and its lines.
    public var shown: GivenPart.Kind {
        switch kind {
        case .link(let url):
            let host = URL(string: url)?.host?.lowercased() ?? url
            return .link(url: url, site: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
        case .paste(let text):
            return .paste(first: GivenPart.firstWords(text), lines: HeldThings.lines(text))
        }
    }

    /// What Remove names it by: an address's site, a paste's first words.
    public var name: String {
        switch shown {
        case .link(_, let site): return site
        case .paste(let first, _): return String(first.prefix(40))
        }
    }

    /// The words it stands for.
    public var text: String {
        switch kind {
        case .link(let url): return url
        case .paste(let text): return text
        }
    }
}

public struct HeldThings: Equatable, Sendable {
    public private(set) var things: [HeldThing] = []
    private var next = 0

    public init() {}

    /// The lab's limit (ExhibitsNotch Chat.swift, APP-934): a paste over 2,000 characters or 30 lines is held as one tile.
    public static let limit = (characters: 2_000, lines: 30)

    public static func isLong(_ text: String) -> Bool { text.count > limit.characters || lines(text) > limit.lines }

    /// Lines as the field shows them; a final line break doesn't start another (FERB.app's LongPaste.lines).
    public static func lines(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var n = 1
        var i = text.startIndex
        while i < text.endIndex {
            if text[i].isNewline, text.index(after: i) < text.endIndex { n += 1 }
            i = text.index(after: i)
        }
        return n
    }

    /// The paste is wholly one web address (FERB.app's GivenLink.address, a structural rule): http or https, a host with
    /// a dot, no white space. Its address as pasted, else nil.
    public static func address(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: { $0.isWhitespace || $0.isNewline }), let url = URL(string: t),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return t
    }

    /// The box's words went from `old` to `new` in one change. With `hold`, what that change put in at once (more than one
    /// keystroke can) is held when it is one thing: wholly a web address, or a paste over the limit; the words shown are
    /// then `new` without it. Every held thing's place follows the change. Returns the words the box shows.
    public mutating func edited(from old: String, to new: String, hold: Bool = true) -> String {
        let a = Array(old.utf16), b = Array(new.utf16)
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        // never half a character: the change starts and ends on whole ones
        while p > 0, UTF16.isLeadSurrogate(b[p - 1]) { p -= 1 }
        while s > 0, UTF16.isTrailSurrogate(b[b.count - s]) { s -= 1 }
        let removedEnd = a.count - s
        let delta = b.count - a.count
        let inserted = String(utf16CodeUnits: Array(b[p..<(b.count - s)]), count: b.count - s - p)
        // a held thing at the change's start stays before what is put there; inside what was removed it goes to its start
        for i in things.indices {
            let l = things[i].location
            if l > p { things[i].location = l >= removedEnd ? l + delta : p }
        }
        guard hold, (inserted as NSString).length > 1 else { return new }
        let kind: HeldThing.Kind
        if let url = Self.address(inserted) { kind = .link(url: url) } else if Self.isLong(inserted) { kind = .paste(text: inserted) } else { return new }
        let shown = String(utf16CodeUnits: Array(b[..<p]) + Array(b[(b.count - s)...]), count: p + s)
        // the words after it moved back by its length: every place past it comes back with them
        let length = (inserted as NSString).length
        for i in things.indices where things[i].location > p { things[i].location -= length }
        things.append(HeldThing(id: next, kind: kind, location: p))
        next += 1
        return shown
    }

    /// Its ×: the thing and its words are gone; the typed words stay as they are.
    public mutating func remove(_ id: Int) { things.removeAll { $0.id == id } }

    public mutating func clear() { things = [] }

    /// The box's words with every held thing back at its place, as pasted. An address that would touch a word gets a
    /// space on that side, so it stays an address in the message.
    public func expanded(_ words: String) -> String {
        guard !things.isEmpty else { return words }
        let out = NSMutableString(string: words)
        // from the last place to the first, so each insertion leaves the earlier places where they are; at one place,
        // in the order they were pasted
        for t in things.enumerated().sorted(by: { ($0.element.location, $0.offset) > ($1.element.location, $1.offset) }).map(\.element) {
            let at = min(max(t.location, 0), out.length)
            var piece = t.text
            if case .link = t.kind {
                let before = at > 0 ? out.substring(with: NSRange(location: at - 1, length: 1)) : " "
                let after = at < out.length ? out.substring(with: NSRange(location: at, length: 1)) : " "
                if before.rangeOfCharacter(from: .whitespacesAndNewlines) == nil { piece = " " + piece }
                if after.rangeOfCharacter(from: .whitespacesAndNewlines) == nil { piece += " " }
            }
            out.insert(piece, at: at)
        }
        return out as String
    }
}
