import SwiftUI
import NotchCore
import FerbKit

/// Where FERB draws the voice while it listens (VOICE.md, Silk: the owner's "ok its final", 3 December; APP-674 is
/// superseded). Chosen once, when listening begins, from what the owner did and what shows.
enum ListeningPlace: Equatable {
    /// The keys held with the notch closed in the hardware notch: the drop alone at the camera, the silk inside it; the
    /// panel opens with the words when the keys are let go.
    case drop
    /// Dictating while the chat shows (the composer's microphone, or the keys held with it open): the composer's field
    /// holds the words, the silk lying on its bottom edge behind them; a question on the composer takes them the same way.
    case composer
    /// The listening panel: the notch opened for listening on a pill, without a notch, in window mode, or in the tour.
    case panel

    static func choose(held: Bool, open: Bool, inWindow: Bool, inHardwareNotch: Bool, tour: Bool) -> ListeningPlace {
        if tour { return .panel }                       // the tour's Control beat speaks over the listening panel
        if !held { return .composer }                   // the composer's own microphone
        if open && !inWindow { return .composer }
        // a closed notch opens on the listening panel, as before the redesign: the drop at the camera is gone (the owner,
        // 2026-12-04: "why not like before??? why this weird ass looking oval", APP-1179)
        return .panel
    }
}

@MainActor
extension NotchModel {
    /// The drop shows: listening began with the keys held and the notch closed, and it hasn't opened since.
    var voiceDropShows: Bool { session.phase == .listening && listeningPlace == .drop && !expanded }
    /// The drop's panel: its 244 points of glass at full voice (3% wider), and room for its shadow (16, 8 down).
    static let dropPanelSize = CGSize(width: 244 * 1.03 + 40, height: (136 - 18) * 1.06 + 36)
    /// The composer's field holds the words being dictated.
    var dictatingInComposer: Bool { session.phase == .listening && listeningPlace == .composer }
    /// What the field or the panel shows as heard: the words already there, then what is being said.
    var heardWords: String {
        let said = voiceTranscript
        guard listeningPlace == .composer else { return said }
        let before = session.draft
        return before + (before.isEmpty || said.isEmpty ? "" : " ") + said
    }
}

/// Silk drawn from the microphone. Only this view observes the signal, so its frames redraw nothing else; they come on
/// the display's frames while there is voice (ListeningSignal), none in silence.
struct ListeningSilk: View {
    @ObservedObject var listening: ListeningSignal
    var height: CGFloat
    var anchor: VoiceSilk.Anchor = .centre

    var body: some View {
        VoiceSilk(listening.signal, height: height, anchor: anchor)
    }
}

/// The drop at the camera while the keys are held with the notch closed (VOICE.md "The drop").
struct VoiceDropSurface: View {
    @ObservedObject var listening: ListeningSignal

    var body: some View {
        VoiceDrop(listening.signal)
            .frame(maxWidth: .infinity, alignment: .top)
            .accessibilityElement()
            .accessibilityLabel("FERB is listening")
    }
}

/// What FERB has heard so far: the newest word white, the rest in ivory at 78% (VOICE.md); "Listening…" before a word.
struct HeardText: View {
    let words: String
    var lines = 3

    var body: some View {
        Group {
            if words.isEmpty {
                Text("Listening…").ink(.body, .dim)
            } else {
                lit.lineLimit(lines).truncationMode(.head).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
    }

    private var lit: Text {
        let parts = words.split(separator: " ", omittingEmptySubsequences: false)
        let last = parts.last.map(String.init) ?? ""
        let before = parts.dropLast().joined(separator: " ")
        return Text(before.isEmpty ? "" : before + " ").font(Ink.body.font).foregroundColor(Tone.text.opacity(0.78))
            + Text(last).font(Ink.body.font).foregroundColor(.white)
    }
}
