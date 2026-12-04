import AppKit
import QuickLookThumbnailing
import SwiftUI
import NotchCore
import FerbKit

// The thing a request came to, small (the redesign's Thing and ThingGlyph, ExhibitsRWindow/Kit+RWindow.swift, APP-1183):
// Today's finished tiles, History's rows and a request's page draw it.

/// What came back, as a small picture of the thing it is. A booking is a date, a payment its amount, a letter an
/// envelope, a document its page, a brief its lines, a reminder its hour.
enum Thing: Equatable {
    case booking(day: String, date: String)
    case letter
    case receipt(String)
    case document(String)
    case brief
    case reminder(String, String)
    /// A picture: what was found, shown as itself.
    case picture(Int)
    /// A picture file FERB made or found, shown as itself (its Quick Look thumbnail; the lab's stand-in until then).
    case photo(String)

    /// FERB's `thing` of a request as the glyph draws it: a booking's weekday and date, a reminder's hour and half of
    /// the day, in the Mac's own calendar.
    init(_ thing: TaskThing, calendar: Calendar = .current, locale: Locale = .current) {
        switch thing {
        case .booking(let at):
            guard let at else { self = .brief; return }
            var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            style = style.weekday(.abbreviated)
            self = .booking(day: at.formatted(style).uppercased(),
                            date: String(calendar.component(.day, from: at)))
        case .letter: self = .letter
        case .receipt(let amount): self = amount.isEmpty ? .brief : .receipt(amount)
        case .document(let kind): self = .document(kind.isEmpty ? "FILE" : kind)
        case .brief: self = .brief
        case .reminder(let at):
            guard let at else { self = .brief; return }
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            let hour = at.formatted(style.hour(.defaultDigits(amPM: .omitted)).minute())
            let half = at.formatted(style.hour(.defaultDigits(amPM: .abbreviated)))
                .components(separatedBy: CharacterSet.decimalDigits.union(.whitespaces)).joined()
            self = .reminder(hour, half)
        case .picture(let path): self = path.isEmpty ? .picture(0) : .photo(path)
        }
    }
}

struct ThingGlyph: View {
    var thing: Thing
    var size: CGFloat = 40

    init(_ thing: Thing, size: CGFloat = 40) {
        self.thing = thing
        self.size = size
    }

    var body: some View {
        ZStack { face }
            .frame(width: size, height: size)
            .background(Tone.fill2, in: Radius.shape(size >= 40 ? Radius.inner : Radius.chip + 1))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var face: some View {
        switch thing {
        case .booking(let day, let date):
            VStack(spacing: -1) {
                Text(day).font(.system(size: size * 0.2, weight: .semibold)).foregroundStyle(Lamp.red)
                Text(date).font(.system(size: size * 0.42, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Tone.text)
            }
        case .letter:
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Tone.text.opacity(0.9))
                Path { p in
                    let w = size * 0.6, h = size * 0.42
                    p.move(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: w / 2, y: h * 0.58))
                    p.addLine(to: CGPoint(x: w, y: 0))
                }
                .stroke(Tone.ink0.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
            }
            .frame(width: size * 0.6, height: size * 0.42)
        case .receipt(let amount):
            Text(amount).font(.system(size: size * (amount.count > 3 ? 0.27 : 0.32), weight: .semibold)).monospacedDigit()
                .foregroundStyle(Tone.text).minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, 3)
        case .document(let kind):
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Tone.text)
                .frame(width: size * 0.56, height: size * 0.72)
                .overlay(alignment: .top) {
                    VStack(spacing: size * 0.06) {
                        ForEach(0..<3, id: \.self) { _ in Capsule().fill(.black.opacity(0.18)).frame(height: 1.5) }
                    }
                    .padding(.horizontal, size * 0.1).padding(.top, size * 0.12)
                }
                .overlay(alignment: .bottom) {
                    Text(kind.uppercased().prefix(4)).font(.system(size: max(6, size * 0.15), weight: .heavy))
                        .foregroundStyle(.black.opacity(0.7)).padding(.bottom, size * 0.08)
                }
        case .brief:
            VStack(alignment: .leading, spacing: size * 0.09) {
                ForEach([0.62, 0.5, 0.36], id: \.self) { width in
                    Capsule().fill(Tone.textDim).frame(width: size * width, height: max(2, size * 0.06))
                }
            }
        case .reminder(let hour, let half):
            VStack(spacing: -2) {
                Text(hour).font(.system(size: size * 0.38, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Tone.text)
                Text(half).font(.system(size: size * 0.18, weight: .semibold)).foregroundStyle(Tone.textDim)
            }
        case .picture(let seed):
            StandInPicture(seed).frame(width: size, height: size).clipShape(Radius.shape(size >= 40 ? Radius.inner : Radius.chip + 1))
        case .photo(let path):
            FileThumbnail(path: path, size: size)
                .frame(width: size, height: size).clipShape(Radius.shape(size >= 40 ? Radius.inner : Radius.chip + 1))
        }
    }
}

/// A picture file as itself: Quick Look's thumbnail, made once per path and size while the app runs; the lab's
/// stand-in picture until it comes or when the file is gone.
private struct FileThumbnail: View {
    let path: String
    let size: CGFloat
    @State private var image: NSImage?

    @MainActor private static var made: [String: NSImage] = [:]

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { StandInPicture(abs(path.hashValue) % 5) }
        }
        .task(id: path) {
            let key = "\(path)#\(Int(size))"
            if let kept = Self.made[key] { image = kept; return }
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                                       scale: scale, representationTypes: .thumbnail)
            guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return }
            Self.made[key] = made.nsImage
            image = made.nsImage
        }
    }
}
