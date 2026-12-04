import SwiftUI
import NotchCore
import FerbKit

/// Finite completion/attention glows share the native camera-edge geometry.
struct NotchTracerOverlay: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        NotchTracer(active: model.showsTraceGlow, held: model.attentionTraceVisible && model.attentionHeld,
                    completedAt: model.attentionTraceVisible ? model.attentionStartedAt : model.completionStartedAt,
                    color: model.attentionTraceVisible ? Palette.amber : Palette.green,
                    notchSize: CGSize(width: model.handleWidth, height: model.cutoutHeight))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The camera edge lighting up (the kit's CameraLamp): a soft capsule of light just under the housing, 86 % of its
/// width, 5 pt, blurred 7. Steady while a question waits (`held`); a finished task's two pulses otherwise.
struct NotchTracer: View {
    let active: Bool
    var held = false
    let completedAt: Date?
    var color: Color = Palette.green
    let notchSize: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if active && held {
                lamp.opacity(0.9).transition(.opacity)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { timeline in
                    let elapsed = completedAt.map { timeline.date.timeIntervalSince($0) } ?? 0
                    lamp.opacity(active && completedAt != nil
                                  ? CompletionGlow.opacity(at: elapsed, reduceMotion: reduceMotion) : 0)
                }
            }
        }
        .animation(Motion.move, value: held && active)
        .frame(maxWidth: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var lamp: some View {
        Capsule().fill(color)
            .frame(width: notchSize.width * 0.86, height: 5)
            .blur(radius: 7)
            .padding(.top, max(0, notchSize.height - 2))
    }
}
