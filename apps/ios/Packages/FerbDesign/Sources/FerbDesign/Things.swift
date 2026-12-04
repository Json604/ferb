import SwiftUI
import UIKit

// Something that came back, as the thing it is (the redesign's re.phone.home "Came back" shelf, `ThingRow` and
// `ThingFaceView`; kb APP-1192, PH-G1): a booking's day, a reminder's hour, a receipt's amount, a letter, a page with its
// kind, or a brief. The face's values come from the Mac (e3 contract §2, `TaskRow.thing`); when a date or an hour can't
// be read the brief face is drawn, never a made-up day.

/// A thing's face at row size.
public enum ThingFace: Equatable, Sendable {
    case booking(day: String, date: String)
    case reminder(time: String)
    case receipt(amount: String)
    case letter
    case page(String)
    case brief

    /// The face for the Mac's thing (`kind`, its `at` as ISO 8601, `amount`, `docType`), in the phone's zone.
    public static func of(kind: String, at: String?, amount: String?, docType: String?, zone: TimeZone = .current) -> ThingFace {
        let date = at.flatMap { a -> Date? in
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            if let d = f.date(from: a) { return d }
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f.date(from: a)
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        switch kind {
        case "receipt":
            if let amount, !amount.isEmpty { return .receipt(amount: Self.short(amount)) }
            return .brief
        case "booking":
            guard let date else { return .brief }
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.timeZone = zone
            day.dateFormat = "EEE"
            return .booking(day: day.string(from: date).uppercased(), date: String(cal.component(.day, from: date)))
        case "reminder":
            guard let date else { return .brief }
            let h = cal.component(.hour, from: date), m = cal.component(.minute, from: date)
            return .reminder(time: String(format: "%d:%02d", h % 12 == 0 ? 12 : h % 12, m))
        case "letter": return .letter
        case "document": return .page(docType ?? "")
        case "picture": return .page("JPG")
        default: return .brief
        }
    }

    /// "$84.00" as "$84": whole amounts lose their cents on the small face.
    static func short(_ amount: String) -> String {
        amount.hasSuffix(".00") ? String(amount.dropLast(3)) : amount
    }
}

/// A day as a calendar page shows it (the redesign's `DayTile`).
public struct DayTile: View {
    let day: String
    let date: String
    var size: CGFloat
    public init(day: String, date: String, size: CGFloat = 52) { self.day = day; self.date = date; self.size = size }
    public var body: some View {
        VStack(spacing: 0) {
            Text(day).font(.system(size: size * 0.21, weight: .semibold)).foregroundStyle(Lamp.red)
            Text(date).font(.system(size: size * 0.45, weight: .semibold, design: .rounded)).foregroundStyle(.white).monospacedDigit()
        }
        .frame(width: size, height: size)
        .background(PhoneTone.ferbFill, in: PhoneRadius.shape(PhoneRadius.chip))
    }
}

/// A document's page with its kind at the foot (the redesign's `PageGlyph`).
public struct PageGlyph: View {
    let kind: String
    var paper: Color
    var width: CGFloat
    public init(kind: String, paper: Color = PhoneTone.paperFill, width: CGFloat = 32) { self.kind = kind; self.paper = paper; self.width = width }
    public var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(paper)
            .frame(width: width, height: width * 1.3)
            .overlay(alignment: .top) {
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in Capsule().fill(.black.opacity(0.18)).frame(height: 2) }
                }
                .padding(.horizontal, width * 0.2).padding(.top, width * 0.24)
            }
            .overlay(alignment: .bottom) {
                Text(kind.uppercased().prefix(4)).font(.system(size: width * 0.24, weight: .heavy)).foregroundStyle(.black.opacity(0.7))
                    .padding(.bottom, width * 0.14)
            }
    }
}

/// The face of a thing at row size: the picture that says what kind of thing it is.
public struct ThingFaceView: View {
    let face: ThingFace
    public init(_ face: ThingFace) { self.face = face }
    public var body: some View {
        switch face {
        case let .booking(day, date): DayTile(day: day, date: date, size: 44)
        case let .reminder(time):
            Text(time).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                .frame(width: 44, height: 44).background(PhoneTone.ferbFill, in: PhoneRadius.shape(PhoneRadius.chip))
        case let .receipt(amount):
            Text(amount).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 2)
                .frame(width: 44, height: 44).background(PhoneTone.ferbFill, in: PhoneRadius.shape(PhoneRadius.chip))
        case .letter:
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(.black.opacity(0.7)).frame(width: 16, height: 3)
                Capsule().fill(.black.opacity(0.2)).frame(width: 24, height: 2)
                Capsule().fill(.black.opacity(0.2)).frame(width: 20, height: 2)
            }
            .padding(7)
            .frame(width: 44, height: 44, alignment: .topLeading)
            .background(.white, in: PhoneRadius.shape(PhoneRadius.chip))
        case let .page(kind): PageGlyph(kind: kind, paper: .white, width: 34).frame(width: 44, height: 44)
        case .brief:
            VStack(alignment: .leading, spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule().fill(.white.opacity(index == 0 ? 0.9 : 0.45)).frame(width: index == 0 ? 26 : 22, height: 3)
                }
            }
            .frame(width: 44, height: 44)
            .background(PhoneTone.ferbFill, in: PhoneRadius.shape(PhoneRadius.chip))
        }
    }
}

/// Something that came back, at row size: its face, what it is, one line, and its one verb.
public struct ThingRow: View {
    let face: ThingFace
    let title: String
    let detail: String
    var verb: String?
    var onVerb: (() -> Void)?
    public init(face: ThingFace, title: String, detail: String, verb: String? = nil, onVerb: (() -> Void)? = nil) {
        self.face = face
        self.title = title
        self.detail = detail
        self.verb = verb
        self.onVerb = onVerb
    }
    public var body: some View {
        HStack(spacing: 14) {
            ThingFaceView(face)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).phone(.strong, .white).lineLimit(1)
                Text(detail).phone(.note, PhoneTone.onFerbDim).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let verb { VerbPill(verb, look: .quiet, action: onVerb) }
        }
        .frame(minHeight: 56)
    }
}

// MARK: Sites

/// A site's icon (the redesign's `Favicon`): its own icon once the Mac sends it (e3 contract §1, `siteIcon`), till then
/// the site's first letter on a colour of its own, as the redesign draws it.
public struct Favicon: View {
    let site: String
    var size: CGFloat
    var image: UIImage?
    public init(_ site: String, size: CGFloat = 16, image: UIImage? = nil) { self.site = site; self.size = size; self.image = image }

    private static let inks: [UInt32] = [0xE5484D, 0xF76B15, 0xE2A336, 0x46A758, 0x12A594, 0x3B82F6, 0x6E56CF, 0xD6409F, 0x0E9FB8]

    static func name(_ site: String) -> String {
        var host = site.lowercased()
        for prefix in ["https://", "http://", "www."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
        return host
    }

    public var body: some View {
        let name = Self.name(site)
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 }
        let image = self.image ?? SiteIconStore.shared.image(name)
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color(hex: Self.inks[sum % Self.inks.count])
                    .overlay {
                        Text(String(name.prefix(1)).uppercased())
                            .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The sites' own icons as the Mac gives them (e3 contract §1, `Mobile.siteIcon`): asked once per host per app run, again
/// after 10 minutes when the answer was none or an error, kept in memory only. Until an icon is here (and for good when
/// the Mac has none, on the public relay, locked or offline) a favicon draws the lettered stand-in. The app sets
/// `loader`; without one (tests, the gallery) nothing is asked.
@MainActor @Observable
public final class SiteIconStore {
    public static let shared = SiteIconStore()
    /// Asks the Mac for a host's icon (PNG bytes), nil when it has none or the call failed.
    @ObservationIgnored public var loader: (@MainActor (String) async -> Data?)?
    private var icons: [String: UIImage] = [:]
    @ObservationIgnored private var asked: [String: Date] = [:]

    public init() {}

    /// The host's icon when the Mac gave one; otherwise asks for it (once, or again after 10 minutes) and draws when it comes.
    public func image(_ host: String) -> UIImage? {
        if let i = icons[host] { return i }
        guard let loader, !host.isEmpty else { return nil }
        if let at = asked[host], Date().timeIntervalSince(at) < 600 { return nil }
        asked[host] = Date()
        Task { @MainActor in
            if let data = await loader(host), let image = UIImage(data: data) { self.icons[host] = image }
        }
        return nil
    }

    /// Forget every icon (the Mac was forgotten).
    public func clear() { icons = [:]; asked = [:] }
}

/// The sites FERB used, as their icons over one another, then how many more (the redesign's `SiteIcons`). The ring is
/// the surface's colour.
public struct SiteIcons: View {
    let sites: [String]
    var size: CGFloat
    var shown: Int
    var ring: Color
    var ink: Color
    public init(_ sites: [String], size: CGFloat = 20, shown: Int = 4, ring: Color, ink: Color = PhoneTone.onFerbDim) {
        self.sites = sites; self.size = size; self.shown = shown; self.ring = ring; self.ink = ink
    }
    public var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: -size * 0.28) {
                ForEach(Array(sites.prefix(shown).enumerated()), id: \.offset) { index, site in
                    Favicon(site, size: size)
                        .padding(2)
                        .background(ring, in: RoundedRectangle(cornerRadius: size * 0.36, style: .continuous))
                        .zIndex(Double(shown - index))
                }
            }
            if sites.count > shown {
                Text("+\(sites.count - shown)").phone(.caption, ink).monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sites.count) sites visited")
    }
}
