import SwiftUI

/// A file of a message he sent, still going to the Mac (the owner, 2026-12-05: "Progress on the file only"): a thin ring
/// on the file's own tile says how far it is, with a small stop square in its middle; a tap stops the message (`stop`,
/// `stopLabel` for VoiceOver, which reads `label` and the progress). Nothing is drawn under the message.
/// On a picture (`onPicture`; laid over the whole tile) the picture is shaded under a white ring; on a document's grey
/// tile (laid at its end) the ring is black on a disc of the tile's grey. Android: UploadRing.kt, the same.
public struct UploadRing: View {
    let fraction: Double
    let label: String
    let stopLabel: String
    let stop: (() -> Void)?
    var onPicture = true

    public init(_ fraction: Double, label: String, stopLabel: String, onPicture: Bool = true, stop: (() -> Void)?) {
        self.fraction = fraction
        self.label = label
        self.stopLabel = stopLabel
        self.onPicture = onPicture
        self.stop = stop
    }

    public var body: some View {
        let ink: Color = onPicture ? .white : .black
        let v = min(max(fraction, 0), 1)
        let ring = ZStack {
            Circle().stroke(ink.opacity(onPicture ? 0.35 : 0.14), lineWidth: 2)
            Circle().trim(from: 0, to: v)
                .stroke(ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(KitMotion.progress, value: v)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(ink).frame(width: 8, height: 8)
        }
        .padding(1)
        .frame(width: onPicture ? 30 : 26, height: onPicture ? 30 : 26)
        Group {
            if onPicture {
                ring.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.opacity(0.32), in: PhoneRadius.shape(PhoneRadius.chip))
            } else {
                ring.frame(width: 40, height: 40).background(PhoneTone.paperFill, in: Circle())
            }
        }
        .contentShape(Rectangle())
        .pressable(stop, label: stopLabel)
        .accessibilityValue(label)
        .accessibilityIdentifier("upload-ring")
    }
}

/// His message still on its way says so to VoiceOver only (`going`, "Sending…"); nothing is drawn for it. Without
/// words it leaves the message's own values as they are.
public struct GoingValue: ViewModifier {
    let going: String?
    public init(going: String?) { self.going = going }
    public func body(content: Content) -> some View {
        if let going { content.accessibilityValue(going) } else { content }
    }
}
