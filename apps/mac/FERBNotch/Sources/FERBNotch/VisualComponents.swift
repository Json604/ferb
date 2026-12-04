import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// FERB.app's colours by job. Since the redesign (T-1369) every one is the design kit's (FerbKit's Tone and Lamp), so
/// the amber on the pill, in the menu bar and on a card is one amber (APP-564, APP-621, APP-763).
enum Palette {
    static let ink = Tone.text
    static let secondary = Tone.textDim
    static let green = Lamp.green
    static let amber = Lamp.amber
    static let red = Lamp.red
    /// Answers in steps (APP-300): a failed row's words, a paused row, an updated row.
    static let redSoft = Lamp.redSoft
    static let chatBlue = Lamp.blue
    /// The dark fill a control floating over the chat sits on: the alert toast's (APP-1109), the jump pill (APP-1148).
    static let darkFill = Tone.floating
    /// The same colours for chat text drawn by FERB's own text view (NativeMessageText, APP-788).
    static let inkText = NSColor(Tone.text)
    static let secondaryText = NSColor(Tone.textDim)
    static let faintText = NSColor(Tone.textFaint)
    static let redSoftText = NSColor(redSoft)
    static let amberText = NSColor(amber)
    static let greenText = NSColor(green)

    static func taskColor(_ phase: SessionPhase) -> Color {
        switch phase {
        case .working: return amber
        case .attention: return red
        case .result: return green
        default: return secondary
        }
    }
}

/// Concave shoulders join the screen edge; the lower corners echo the camera cutout.
struct NotchSurfaceShape: Shape {
    var expansion: CGFloat = 1
    var docked = false
    var joining: CGFloat? = nil
    var animatableData: CGFloat {
        get { expansion }
        set { expansion = newValue }
    }

    func path(in rect: CGRect) -> Path {
        if let joining, joining < 1 {
            let t = max(0, joining)
            // the card's corners are the window's 16 pt at every opening (notch.shell.edges)
            let radius = min(rect.height / 2, Radius.window)
            let shoulder = 10 * expansion * t
            let top = radius * (1-t)
            let bottom = radius * (1-t) + (12+7*expansion)*t
            var path = Path()
            path.move(to: CGPoint(x: rect.minX+top, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX-top, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX-shoulder, y: rect.minY+top+shoulder),
                              control: CGPoint(x: rect.maxX-shoulder, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX-shoulder, y: rect.maxY-bottom))
            path.addQuadCurve(to: CGPoint(x: rect.maxX-shoulder-bottom, y: rect.maxY), control: CGPoint(x: rect.maxX-shoulder, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX+shoulder+bottom, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX+shoulder, y: rect.maxY-bottom), control: CGPoint(x: rect.minX+shoulder, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX+shoulder, y: rect.minY+top+shoulder))
            path.addQuadCurve(to: CGPoint(x: rect.minX+top, y: rect.minY), control: CGPoint(x: rect.minX+shoulder, y: rect.minY))
            path.closeSubpath()
            return path
        }
        guard docked || joining == 1 else {
            let radius = min(rect.height / 2, 18 * (0.75 + 0.25 * expansion))
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        }
        // Original FERB notch silhouette: concave shoulders meet the screen edge.
        let shoulder: CGFloat = 10 * expansion
        let bottom: CGFloat = 12 + 7 * expansion
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - shoulder, y: rect.minY + shoulder),
                          control: CGPoint(x: rect.maxX - shoulder, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - shoulder, y: rect.maxY - bottom))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - shoulder - bottom, y: rect.maxY),
                          control: CGPoint(x: rect.maxX - shoulder, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + shoulder + bottom, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + shoulder, y: rect.maxY - bottom),
                          control: CGPoint(x: rect.minX + shoulder, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + shoulder, y: rect.minY + shoulder))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                          control: CGPoint(x: rect.minX + shoulder, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// FERB's buttons in the notch and the chat: the design kit's (FerbKit's FerbButtonStyle), so a press sinks, hover
/// brightens one clear step with the pointing hand (APP-779) through the AppKit hover source, and the primary answer is
/// the one solid ivory button on its surface.
struct FerbButtonStyle: ButtonStyle {
    var primary = false
    var quiet = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        FerbKit.FerbButtonStyle(primary ? .primary : (quiet ? .quiet : .regular), compact: compact)
            .makeBody(configuration: configuration)
    }
}

struct SeamShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius: CGFloat = min(12, rect.height)
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: rect.maxX, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
                          control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: 0, y: rect.maxY - radius), control: CGPoint(x: 0, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct SectionCaption: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.secondary)
    }
}

/// APP-889 (owner 2026-11-11: "the image enlarged but theres no lcose button"): a picture a click shows larger, in a
/// popover hidden from screen sharing (APP-406), the same way everywhere it is used (a payment page, a row's live
/// preview). Closing is plain and standard: its ✕, a click on the larger picture, a click outside it, or Esc
/// (NotchModel.closeEnlargedPicture, which the notch and the chat window ask first); the keyboard focus then goes back
/// where it was.
struct EnlargeablePicture<Small: View, Large: View>: View {
    @ObservedObject var model: NotchModel
    let label: String
    @ViewBuilder let small: () -> Small
    @ViewBuilder let large: () -> Large
    /// This view's own key: the same picture drawn in two places never opens twice.
    @State private var key = UUID().uuidString

    var body: some View {
        let model = model, key = key
        Button { model.togglePicture(key) } label: { small() }
            .buttonStyle(.plain)
            .help(model.isEnlarged(key) ? "Click to make it small again" : "Click to enlarge")
            .accessibilityLabel(label)
            .accessibilityHint("Shows it larger")
            .popover(isPresented: Binding(get: { model.isEnlarged(key) },
                                         set: { if !$0, model.isEnlarged(key) { model.closeEnlargedPicture() } }),
                     arrowEdge: .bottom) {
                EnlargedPicture(label: label, close: { model.closeEnlargedPicture() }, content: large)
                    .background(TaskPreviewWindow(model: model, hidesFromCapture: true))
            }
    }
}

/// The larger picture with its ✕ in the top corner; a click on the picture makes it small again, as does Esc.
struct EnlargedPicture<Content: View>: View {
    let label: String
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .contentShape(Rectangle())
            .onTapGesture { close() }
            .overlay(alignment: .topTrailing) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.6), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.28), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(6)
                .help("Close (Esc)")
                .accessibilityLabel("Close the larger picture")
            }
            .padding(8)
            .onExitCommand { close() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label + ", larger")
    }
}

/// APP-889: how large a task's live preview shows when enlarged (16:9, as the short view's 300 × 170).
enum EnlargedPreview {
    static let size = CGSize(width: 640, height: 360)
}
