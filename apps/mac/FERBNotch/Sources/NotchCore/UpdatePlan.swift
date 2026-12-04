import Foundation

/// FERB's automatic updates (L34 Phase G): what the app reads from its own Info.plist and the daemon. Sparkle checks
/// the public feed and accepts an update whose EdDSA signature matches FERB's key (Sparkle 2 accepts either the same
/// EdDSA key or the same code-signing identity, so the Developer ID switch passes on the key alone; plan §1); the
/// daemon says whether a restart would cut work.
public enum UpdatePlan {
    /// REL-431, REL-432: where a build may ask for FERB's feed, in order. The first is a path on the owner's own domain
    /// (it redirects to wherever the releases live, so they can move without touching an installed copy); the second
    /// is the releases' own address, tried when the first can't be reached. Nothing outside this list is ever asked,
    /// and an update is trusted for its EdDSA signature, never for where it came from.
    public static let feedPrefixes = ["https://ferb.kartikey.xyz/updates/appcast-",
                                      "https://github.com/Json604/ferb-update/releases/latest/download/appcast-"]

    /// An update Sparkle marks as a major upgrade (the appcast's minimumAutoupdateVersion is newer than this build:
    /// the switch to the Developer ID, REL-423) never installs in the background: FERB asks first (APP-903).
    public static func askLine(version: String) -> String {
        "FERB \(version) is ready. Update now? You'll grant FERB's permissions once more."
    }

    /// The feed a release build checks: FERB's own, with FERB's public key beside it; nil for any other build.
    public static func feedURL(_ info: [String: Any]) -> String? {
        guard let feed = info["SUFeedURL"] as? String, feed.hasSuffix(".xml"),
              feedPrefixes.contains(where: { feed.hasPrefix($0) }),
              let key = info["SUPublicEDKey"] as? String, !key.isEmpty else { return nil }
        return feed
    }

    /// Every address this build may ask, the build's own first, then the others of the list for the same file
    /// (`appcast-<arch>.xml`), in the list's order.
    public static func feeds(_ info: [String: Any]) -> [String] {
        guard let own = feedURL(info), let prefix = feedPrefixes.first(where: { own.hasPrefix($0) }) else { return [] }
        let file = String(own.dropFirst(prefix.count))
        return [own] + feedPrefixes.filter { $0 != prefix }.map { $0 + file }
    }

    public enum Prepared: Equatable {
        case ready
        case waiting([String])
    }

    /// `update.prepare`'s reply: FERB stopped for the update, or the work it waits for, as the owner reads it.
    public static func prepared(_ reply: [String: Any]) -> Prepared {
        if reply["ready"] as? Bool == true { return .ready }
        let work = (reply["running"] as? [[String: Any]] ?? []).map { row -> String in
            if let goal = row["goal"] as? String, !goal.isEmpty { return goal }
            return row["task_id"] as? String ?? "a task"
        }
        return .waiting(work.isEmpty ? ["a task"] : work)
    }

    public static func waitingLine(version: String, work: [String]) -> String {
        "FERB \(version) installs when this finishes: " + work.joined(separator: "; ")
    }

    /// Settings' line after the owner's Check for Updates… couldn't reach FERB's release list (APP-946): plain and
    /// calm; the reason stays in the small last-result line beneath it.
    public static let checkFailedLine = "FERB couldn't check for updates just now. It will try again later."
    /// Settings' line, and one chat message, when an update the owner chose to install didn't install (APP-947).
    public static let installFailedLine = "FERB couldn't install the update just now. It will try again later."
    /// The chat's alert for it (`update-failed-<time>`), which offers Try Again (APP-1165).
    public static let installFailedID = "update-failed-"
    public static let checkingLine = "Checking for updates…"

    /// Sparkle's reason, as the small last-result line keeps it: the underlying error when Sparkle wrapped one (its own
    /// "An error occurred while downloading the update. Please try again later." says less than the 404 inside).
    public static func reason(_ error: NSError) -> String {
        if let inner = error.userInfo[NSUnderlyingErrorKey] as? NSError, !inner.localizedDescription.isEmpty {
            return inner.localizedDescription
        }
        return error.localizedDescription
    }

    /// Whether Sparkle's abort is a failure the owner should see: not "no update found" (SUNoUpdateError, reported as
    /// an abort too) nor an install the owner cancelled (SUInstallationCancelledError).
    public static func abortIsFailure(domain: String, code: Int) -> Bool {
        !(domain == "SUSparkleErrorDomain" && (code == 1001 || code == 4007))
    }

    /// REL-432: the feed itself couldn't be had (Sparkle's appcast errors: not fetched, or not readable), the one kind
    /// of failure where the next address of the list is worth asking. A download or install that failed is not.
    public static func feedFailed(domain: String, code: Int) -> Bool {
        domain == "SUSparkleErrorDomain" && (code == 1000 || code == 1002)
    }

    /// REL-432: which address to ask after `asked` failed: the next of the list, or nil when it was the last (the
    /// failure is then told, and the next check starts from the first again).
    public static func nextFeed(after asked: Int, of feeds: [String]) -> Int? {
        asked + 1 < feeds.count ? asked + 1 : nil
    }

    /// The line the notch shows once after the first launch of a new version (APP-749); nil on a first launch, a
    /// relaunch, or a reinstall or rebuild of the same version (each build has its own CFBundleVersion). A FERB that
    /// recorded only its build (before APP-749) gives no version: the line shows unless the chat already has it
    /// (`alreadySaid`).
    public static func updatedNote(previousVersion: String?, previousBuild: String?, build: String, version: String,
                                   alreadySaid: Bool) -> String? {
        guard !version.isEmpty else { return nil }
        if let previousVersion, !previousVersion.isEmpty {
            return previousVersion == version ? nil : "Updated to \(version)"
        }
        guard let previousBuild, !previousBuild.isEmpty, previousBuild != build, !alreadySaid else { return nil }
        return "Updated to \(version)"
    }
}

/// The last update check, download or install Sparkle finished, kept in FERB.app's defaults (`FERBUpdateLastResult`)
/// until the next one, so a failure is seen in Settings → General → Updates instead of leaving no trace (APP-658).
public struct UpdateResult: Equatable {
    public static let key = "FERBUpdateLastResult"
    public let at: Date
    public let failed: Bool
    public let text: String

    public init(at: Date, failed: Bool, text: String) {
        self.at = at
        self.failed = failed
        self.text = text
    }

    public init?(_ value: Any?) {
        guard let row = value as? [String: Any], let at = row["at"] as? Date, let text = row["text"] as? String else {
            return nil
        }
        self.init(at: at, failed: row["failed"] as? Bool ?? false, text: text)
    }

    public var stored: [String: Any] { ["at": at, "failed": failed, "text": text] }
}

// MARK: - What changed (cards.update, AV-G7)

public extension UpdatePlan {
    /// The preference that keeps each found version's lines until FERB runs that version.
    static let changesKey = "FERBUpdateChanges"

    /// The plain lines of an appcast item's description (Sparkle's `itemDescription`): an HTML list's items, or else
    /// its non-empty lines with a leading "-", "*" or "•" taken off; tags and entities removed. None when it has no
    /// words.
    static func changes(_ description: String?) -> [String] {
        guard let description, !description.isEmpty else { return [] }
        func plain(_ text: String) -> String {
            var words = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "’"),
                                   ("&apos;", "’"), ("&nbsp;", " ")] {
                words = words.replacingOccurrences(of: entity, with: char)
            }
            return words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let items = description.components(separatedBy: "<li")
        if items.count > 1 {
            return items.dropFirst().compactMap { item in
                guard let start = item.firstIndex(of: ">") else { return nil }
                let body = item[item.index(after: start)...]
                let end = body.range(of: "</li>")?.lowerBound ?? body.endIndex
                let line = plain(String(body[..<end]))
                return line.isEmpty ? nil : line
            }
        }
        let text = description.replacingOccurrences(of: "<br\\s*/?>|</p>", with: "\n", options: .regularExpression)
        return text.components(separatedBy: .newlines).compactMap { raw in
            var line = plain(raw)
            while let first = line.first, "-*•".contains(first) { line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
            return line.isEmpty ? nil : line
        }
    }
}
