import Foundation

/// RQ-G5, T18 (re.sites "In an answer"): a link in FERB's answer is the site's icon and the page's name, never a raw
/// address. An address alone on its line (or a list item that is only one) leaves the words and becomes a chip under
/// them; an address inside a sentence becomes the page's name, linked. A link already named in Markdown keeps its words.
/// The page's name is the link card's `title` for a site FERB visited (e1 §1); a site it only mentioned shows its host.
public enum AnswerLinks {
    public struct Chip: Equatable {
        public let host: String
        public let title: String?
        public let url: String
    }

    /// The page names FERB has, by host (no "www."), from a turn's link cards.
    public static func titles(_ cards: [ResultCard]) -> [String: String] {
        var out: [String: String] = [:]
        for card in cards where card.type == "link" {
            guard let host = card.host, let title = card.title, !title.isEmpty else { continue }
            out[bare(host)] = out[bare(host)] ?? title
        }
        return out
    }

    public static func split(_ text: String, titles: [String: String]) -> (text: String, chips: [Chip]) {
        guard text.contains("http://") || text.contains("https://") else { return (text, []) }
        var chips: [Chip] = [], lines: [String] = [], fenced = false
        func chip(_ url: String) -> Chip? {
            guard let host = URL(string: url)?.host, !host.isEmpty else { return nil }
            return Chip(host: bare(host), title: titles[bare(host)], url: url)
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { fenced.toggle(); lines.append(line); continue }
            if fenced { lines.append(line); continue }
            if let url = alone(trimmed), let made = chip(url) {
                if !chips.contains(where: { $0.url == made.url }) { chips.append(made) }
                continue
            }
            lines.append(named(line, chip: chip))
        }
        // a list or paragraph that ended in the moved addresses leaves no blank tail
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return (lines.joined(separator: "\n"), chips)
    }

    private static let address = try! NSRegularExpression(pattern: #"https?://[^\s<>()\[\]"'`]+"#)

    /// The address when the line is only one ("https://…", "- https://…", "<https://…>").
    private static func alone(_ line: String) -> String? {
        var rest = Substring(line)
        for bullet in ["- ", "* ", "• "] where rest.hasPrefix(bullet) { rest = rest.dropFirst(bullet.count) }
        var candidate = String(rest).trimmingCharacters(in: .whitespaces)
        if candidate.hasPrefix("<"), candidate.hasSuffix(">") { candidate = String(candidate.dropFirst().dropLast()) }
        candidate = trimmedTail(candidate)
        let range = NSRange(candidate.startIndex..., in: candidate)
        guard let match = address.firstMatch(in: candidate, range: range), match.range == range else { return nil }
        return candidate
    }

    /// Bare addresses in a line as the page's name, linked; Markdown links, autolinks and code spans as they are.
    private static func named(_ line: String, chip: (String) -> Chip?) -> String {
        let ns = line as NSString
        var out = "", last = 0
        for match in address.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let start = match.range.location
            let before = start >= 2 ? ns.substring(with: NSRange(location: start - 2, length: 2)) : ""
            let openCode = ns.substring(to: start).filter { $0 == "`" }.count % 2 == 1
            if before.hasSuffix("](") || before.hasSuffix("<") || openCode { continue }
            let raw = ns.substring(with: match.range)
            let url = trimmedTail(raw)
            guard let made = chip(url) else { continue }
            out += ns.substring(with: NSRange(location: last, length: start - last))
            out += "[\(made.title ?? made.host)](\(url))"
            last = start + (url as NSString).length
        }
        return out + ns.substring(from: last)
    }

    private static func trimmedTail(_ url: String) -> String {
        var url = url
        while let end = url.last, ".,;:!?".contains(end) { url.removeLast() }
        return url
    }

    private static func bare(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }
}

/// RQ-G4 (re.sites "The trail, opened"): one site of a request's trail as `tasks.list {task_id, trail: true}` sends it
/// (`trail_sites`, e1 §3): the site, the page's name, what FERB took from it and whether it is the one FERB chose.
public struct TrailSite: Equatable {
    public let site: String
    public let title: String?
    public let took: String?
    public let chosen: Bool
    /// RS-G46, RS-G47: what FERB's own record of its calls on this site says, in code's words (e1 §3 `steps`); a failed
    /// one carries the site's own words in `line`, an approved one "You approved this".
    public let steps: [Step]

    public struct Step: Equatable {
        public let title: String
        public let state: String
        public let line: String?

        public init(title: String, state: String, line: String? = nil) {
            self.title = title; self.state = state; self.line = line
        }

        init?(_ value: Any) {
            guard let row = value as? [String: Any], let title = (row["title"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else { return nil }
            self.init(title: title, state: row["state"] as? String ?? "done",
                      line: (row["line"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
        }
    }

    public init(site: String, title: String? = nil, took: String? = nil, chosen: Bool = false, steps: [Step] = []) {
        self.site = site; self.title = title; self.took = took; self.chosen = chosen; self.steps = steps
    }

    /// RS-G47: a site where a call failed shows its steps without a click, ending on that one.
    public var stoppedHere: Bool { steps.contains { $0.state == "failed" } }

    public init?(_ value: Any) {
        guard let row = value as? [String: Any], let site = row["site"] as? String, !site.isEmpty else { return nil }
        func words(_ key: String) -> String? {
            (row[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        self.init(site: site, title: words("title"), took: words("took"), chosen: row["chosen"] as? Bool ?? false,
                  steps: (row["steps"] as? [Any] ?? []).compactMap(Step.init))
    }

    /// The trail of one request from `tasks.list`'s reply; nil when the reply has no row for it.
    public static func list(_ reply: [String: Any], taskID: String) -> [TrailSite]? {
        guard let row = (reply["tasks"] as? [[String: Any]] ?? []).first(where: { $0["task_id"] as? String == taskID })
        else { return nil }
        return (row["trail_sites"] as? [Any] ?? []).compactMap(TrailSite.init)
    }

    /// The line under the site: what FERB took from it, else the page's name.
    public var line: String { took ?? title ?? "" }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
