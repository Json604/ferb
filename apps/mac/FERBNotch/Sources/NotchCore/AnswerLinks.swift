import Foundation

/// A link in FERB's answer stays in the answer's words where FERB wrote it (the owner, 2026-12-06, APP-1234: "ofc keep it
/// in text. the lab overcomplicated many things and this is one of it"; it replaced the lab's chips under the answer).
/// A bare address becomes the page's name, linked; a link already named in Markdown keeps its words. The page's name is
/// the link card's `title` for a site FERB visited (e1 §1); a site it only mentioned shows its host.
public enum AnswerLinks {
    /// The page names FERB has, by host (no "www."), from a turn's link cards.
    public static func titles(_ cards: [ResultCard]) -> [String: String] {
        var out: [String: String] = [:]
        for card in cards where card.type == "link" {
            guard let host = card.host, let title = card.title, !title.isEmpty else { continue }
            out[bare(host)] = out[bare(host)] ?? title
        }
        return out
    }

    /// A link card's page name is the name of one page of its site, and the card doesn't say which page. So it names a
    /// link only when the answer links one page of that site; several pages of one site (three patents on one patent
    /// site) are each their own short address. Giving each the site's one name drew the same page several times over,
    /// each opening a different page (owner, 2026-12-05: "what happened here???").
    public static func linked(_ text: String, titles: [String: String]) -> String {
        guard text.contains("http://") || text.contains("https://") else { return text }
        var lines: [String] = [], fenced = false
        var pages: [String: Set<String>] = [:]
        let ns = text as NSString
        for match in address.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let url = trimmedTail(ns.substring(with: match.range))
            if let host = URL(string: url)?.host, !host.isEmpty { pages[bare(host), default: []].insert(page(url)) }
        }
        func name(_ url: String) -> String? {
            guard let host = URL(string: url)?.host, !host.isEmpty else { return nil }
            let several = (pages[bare(host)]?.count ?? 0) > 1
            return (several ? GivenLink.shortAddress(url) : titles[bare(host)]) ?? bare(host)
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { fenced.toggle(); lines.append(line); continue }
            if fenced { lines.append(line); continue }
            lines.append(named(line, name: name))
        }
        return lines.joined(separator: "\n")
    }

    private static let address = try! NSRegularExpression(pattern: #"https?://[^\s<>()\[\]"'`]+"#)

    /// Bare addresses in a line as the page's name, linked; Markdown links, autolinks and code spans as they are.
    private static func named(_ line: String, name: (String) -> String?) -> String {
        let ns = line as NSString
        var out = "", last = 0
        for match in address.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let start = match.range.location
            let before = start >= 2 ? ns.substring(with: NSRange(location: start - 2, length: 2)) : ""
            let openCode = ns.substring(to: start).filter { $0 == "`" }.count % 2 == 1
            if before.hasSuffix("](") || before.hasSuffix("<") || openCode { continue }
            let raw = ns.substring(with: match.range)
            let url = trimmedTail(raw)
            guard let made = name(url) else { continue }
            out += ns.substring(with: NSRange(location: last, length: start - last))
            out += "[\(made)](\(url))"
            last = start + (url as NSString).length
        }
        return out + ns.substring(from: last)
    }

    /// The page an address names: no scheme, no "www.", no #part, no slash at the end, the host in lower case.
    private static func page(_ url: String) -> String {
        var rest = url.split(separator: "#", maxSplits: 1).first.map(String.init) ?? url
        for scheme in ["https://", "http://"] where rest.lowercased().hasPrefix(scheme) { rest = String(rest.dropFirst(scheme.count)) }
        while rest.hasSuffix("/") { rest.removeLast() }
        guard let slash = rest.firstIndex(of: "/") else { return bare(rest) }
        return bare(String(rest[..<slash])) + rest[slash...]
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
