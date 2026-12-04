import Contacts
import Foundation

/// The kinds a paste or a drop of words can be besides a link (the owner's redesign lab, re.given.kinds and
/// re.given.inuse, APP-1192): a place, a date and time, a person, a phone number, an email address, a colour. A text is
/// one of them only when the WHOLE of it is that one thing, read from its form by the system's own detectors
/// (NSDataDetector for dates, addresses, phone numbers and email links; Contacts for a vCard) or as a colour value
/// (`#2F6F5E`, `rgb(47, 111, 94)`): a fact about the text's form, never a keyword list or a guess about what it is
/// for (AGENTS.md rule 4). Anything else stays words. The kind is only how FERB.app shows the thing: what goes to
/// FERB is the text itself, as pasted.
public enum GivenKind: Equatable, Hashable {
    /// An address: its street line, and the rest of it (city, postcode, country) as written.
    case place(street: String, rest: String)
    /// A date, with or without a time of day (`timed`: the text names one).
    case when(date: Date, timed: Bool)
    /// A contact card: its name, and how to reach them (an email address, a phone's label).
    case person(name: String, reach: String)
    case phone(String)
    case email(String)
    /// A colour as 0xRRGGBB.
    case colour(UInt32)

    /// The kind `text` wholly is, or nil when it is words (or a link, which `GivenLink` reads).
    public static func of(_ text: String) -> GivenKind? {
        lock.lock()
        if let known = cache[text] { lock.unlock(); return known.kind }
        lock.unlock()
        let kind = read(text)
        lock.lock()
        if cache.count > 400 { cache.removeAll() }
        cache[text] = Known(kind: kind)
        lock.unlock()
        return kind
    }

    private struct Known { let kind: GivenKind? }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Known] = [:]

    static func read(_ text: String) -> GivenKind? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, (trimmed as NSString).length <= 20_000 else { return nil }
        if let person = person(vCard: trimmed) { return person }
        guard (trimmed as NSString).length <= 300 else { return nil }
        if let colour = colour(trimmed) { return .colour(colour) }
        return detected(trimmed)
    }

    // MARK: Colour

    /// `#RRGGBB` or `rgb(r, g, b)` (each 0…255), the whole text.
    public static func colour(_ text: String) -> UInt32? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            let hex = value.dropFirst()
            guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
            return UInt32(hex, radix: 16)
        }
        let lower = value.lowercased()
        guard lower.hasPrefix("rgb("), lower.hasSuffix(")") else { return nil }
        let parts = lower.dropFirst(4).dropLast().split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3 else { return nil }
        var rgb: UInt32 = 0
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isASCII), let channel = UInt32(part),
                  channel <= 255 else { return nil }
            rgb = rgb << 8 | channel
        }
        return rgb
    }

    /// The colour's value as the tile writes it: `#2F6F5E`.
    public static func hex(_ rgb: UInt32) -> String { String(format: "#%06X", rgb & 0xFFFFFF) }

    // MARK: Person

    /// A vCard (BEGIN:VCARD … END:VCARD) holding exactly one contact with a name.
    public static func person(vCard text: String) -> GivenKind? {
        let upper = text.uppercased()
        guard upper.hasPrefix("BEGIN:VCARD"), upper.hasSuffix("END:VCARD") else { return nil }
        return person(vCard: Data(text.utf8))
    }

    /// The same for a vCard's bytes (a dragged contact, a .vcf file).
    public static func person(vCard data: Data) -> GivenKind? {
        guard let contacts = try? CNContactVCardSerialization.contacts(with: data), contacts.count == 1,
              let contact = contacts.first else { return nil }
        let name = CNContactFormatter.string(from: contact, style: .fullName)
            ?? [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let shown = name.isEmpty ? contact.organizationName : name
        guard !shown.isEmpty else { return nil }
        var reach: [String] = []
        if let email = contact.emailAddresses.first?.value as String?, !email.isEmpty { reach.append(email) }
        if let phone = contact.phoneNumbers.first {
            let label = phone.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel: $0) } ?? ""
            reach.append(label.isEmpty ? phone.value.stringValue : label)
        }
        return .person(name: shown, reach: reach.joined(separator: " · "))
    }

    // MARK: The system's detectors

    private static let detector: NSDataDetector? = {
        let types: NSTextCheckingResult.CheckingType = [.date, .address, .phoneNumber, .link]
        return try? NSDataDetector(types: types.rawValue)
    }()

    /// One detector match covering the whole text: its kind.
    static func detected(_ text: String) -> GivenKind? {
        guard let detector else { return nil }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        let matches = detector.matches(in: text, options: [], range: whole)
        guard matches.count == 1, let match = matches.first, match.range == whole else { return nil }
        switch match.resultType {
        case .date:
            guard let date = match.date else { return nil }
            return .when(date: date, timed: timed(text, date))
        case .address:
            let parts = match.addressComponents ?? [:]
            let street = parts[.street].flatMap { $0.isEmpty ? nil : $0 }
            let rest = [parts[.city], parts[.state], parts[.zip], parts[.country]].compactMap { $0 }.filter { !$0.isEmpty }
            guard let street else {
                let lines = text.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }
                return .place(street: lines.first ?? text, rest: lines.dropFirst().joined(separator: ", "))
            }
            return .place(street: street, rest: rest.joined(separator: " "))
        case .phoneNumber:
            return .phone(match.phoneNumber ?? text)
        case .link:
            guard let url = match.url, url.scheme?.lowercased() == "mailto" else { return nil }
            let address = String(url.absoluteString.dropFirst("mailto:".count))
            return .email(address.removingPercentEncoding ?? address)
        default:
            return nil
        }
    }

    /// Whether the text names a time of day: a date alone comes back at noon, so another time is one; at noon the
    /// text must hold a clock time ("12:00", "12 pm") for it to count.
    static func timed(_ text: String, _ date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        if parts.hour != 12 || parts.minute != 0 { return true }
        return text.range(of: #"\d{1,2}\s*[:.]\s*\d{2}|\d{1,2}\s*(a\.?m\.?|p\.?m\.?)(?![a-z])"#,
                          options: [.regularExpression, .caseInsensitive]) != nil
    }
}
