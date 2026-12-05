import Foundation

/// What the owner gave with a message besides his files, as the things they are (the owner's redesign lab,
/// re.given.paste and re.given.sent, APP-1192): a link he pasted, a long text he pasted. Each went out inside the
/// message's text at its place, as a paste (APP-935); the bubble draws it as its tile and his words without it.
public enum GivenItem: Equatable, Hashable {
    case link(String)
    case paste(String)

    /// Exactly the text that went out in the message for it.
    public var text: String {
        switch self {
        case .link(let text), .paste(let text): return text
        }
    }
}

/// A pasted web address. A paste becomes a link only when the whole paste is one address: a structural fact about the
/// text (http or https, a host, no spaces), never about what it means (AGENTS.md rule 4). A sentence that holds an
/// address stays his sentence (re.given.paste, "Words stay words").
public enum GivenLink {
    public static func address(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return url
    }

    /// The site a link is on, as the tile writes it under the page's name: its host, lower case, without "www.".
    public static func site(_ text: String) -> String {
        guard let host = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else {
            return text
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The address as the box writes it under the site (GATE-645: FERB never opens it to read a title): without
    /// "https://" and "www.", and without a lone trailing slash.
    public static func shortAddress(_ text: String) -> String {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://"] where rest.lowercased().hasPrefix(scheme) { rest = String(rest.dropFirst(scheme.count)) }
        if rest.lowercased().hasPrefix("www.") { rest = String(rest.dropFirst(4)) }
        if rest.hasSuffix("/") { rest.removeLast() }
        return rest
    }
}

extension ConversationTurn {
    /// What the bubble draws: the things he gave that are still in the message's words (each taken out of them once),
    /// and the words left. A thing whose text the message no longer holds as it was (the daemon hid a secret in it) is
    /// not drawn as a thing: its words stay in the message, as they were before things.
    public var shownGiven: (things: [GivenItem], words: String) {
        guard let given, !given.isEmpty else { return ([], request) }
        var words = request
        var shown: [GivenItem] = []
        for item in given where !item.text.isEmpty {
            guard let range = words.range(of: item.text) else { continue }
            words.removeSubrange(range)
            shown.append(item)
        }
        return (shown, shown.isEmpty ? request : words.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

extension ConversationArchive {
    /// The links and long pastes the owner gave with the message `id` (memory only: what the engine keeps of a message
    /// is its words, so a message from History draws them as words).
    public mutating func give(id: UUID, _ items: [GivenItem]) {
        guard !items.isEmpty, let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].given = items
    }
}

extension GivenItem {
    /// The things a saved message holds besides its files, from its entry's `given` (e2's contract 2.1): each paste or
    /// link is a UTF-16 range of the entry's stored text. A pasted part that is one web address is the link he pasted
    /// (the composer holds a pasted link as a paste, so it goes out marked as one), the same structural rule as the
    /// composer's. Nil when the entry has none (a message saved before FERB kept them): its words are drawn as before.
    public static func saved(_ value: Any?, in text: String) -> [GivenItem]? {
        let whole = text as NSString
        let items: [GivenItem] = (value as? [[String: Any]] ?? []).compactMap { fact in
            guard let kind = fact["kind"] as? String, kind == "paste" || kind == "link",
                  let start = (fact["start"] as? NSNumber)?.intValue, let end = (fact["end"] as? NSNumber)?.intValue,
                  start >= 0, end > start, end <= whole.length else { return nil }
            let part = whole.substring(with: NSRange(location: start, length: end - start))
            return kind == "link" || GivenLink.address(part) != nil ? .link(part) : .paste(part)
        }
        return items.isEmpty ? nil : items
    }
}
