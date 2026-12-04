import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings → Sound (T-1369; today's "Sounds & Notifications"): FERB's sounds in one card, whether macOS lets FERB
// notify in a second, and what FERB notifies the owner about in a third (plan D's categories, `notifications.categories`).
// The eight sounds are one step in (Sound › Individual sounds): click one to hear it, its switch turns it on or off.

struct SoundTab: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var feedback: SoundFeedback
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var models: SettingsModels
    let openSettings: () -> Void
    /// The banner switches' first read has come back (answered or not): until then the card is loading.
    @State private var asked = false
    @State private var said: (row: String, note: RowNote)?

    private var macOff: Bool { models.notifications == .denied }

    var body: some View {
        Group { cards }
            .task { await load() }
    }

    @ViewBuilder private var cards: some View {
        ListCard {
            ListRow(AppSettings.soundsOn.name, note: line("on") ?? .plain("Only for big moments: when FERB needs you, can’t finish, or listens")) {
                FerbSwitch(AppSettings.soundsOn.name, isOn: Binding(get: { feedback.enabled }, set: { feedback.enabled = $0; saved("on") }))
            }
            ListRow(AppSettings.volume.name, note: line("volume"), dimmed: !feedback.enabled) {
                SettingsVolume(value: $feedback.volume, enabled: feedback.enabled) {
                    feedback.preview(.notification)          // the owner hears the level they chose, once
                    saved("volume")
                }
            }
            ListRow(AppSettings.intensity.name, note: line("intensity") ?? .plain("Subtle is softer and shorter"),
                    dimmed: !feedback.enabled) {
                SettingsPicker(shown: feedback.subtle ? "Subtle" : "Standard", label: AppSettings.intensity.name,
                               selection: Binding(get: { feedback.subtle }, set: { feedback.subtle = $0; saved("intensity") }),
                               choices: [SettingsChoice(false, "Standard"), SettingsChoice(true, "Subtle")])
                    .disabled(!feedback.enabled)
                    .opacity(feedback.enabled ? 1 : 0.4)
            }
            SettingsLinkRow(action: { selection.open(.sounds) }) {
                ListRow("Individual sounds", "During a call only “Needs you” plays, softly", dimmed: !feedback.enabled) {
                    RowChevron("\(SoundSwitch.allCases.filter(feedback.isOn).count) of \(SoundSwitch.allCases.count) on")
                }
            }
        }
        ListCard(tint: macOff ? .asks : .none) {
            ListRow("Notifications from FERB", note: notificationsNote) {
                if models.notifications == .notDetermined {
                    // MAC-13 (APP-1165): never asked yet: macOS's own question, then what it says now
                    Button("Turn On…") { Task { models.notifications = await models.requestNotifications() } }
                        .buttonStyle(.ferb(.regular, compact: true))
                } else {
                    Button("Open Settings…", action: openSettings).buttonStyle(.ferb(.regular, compact: true))
                }
            }
        }
        if store.bannersKnown {
            ListCard("Notify me about") {
                ForEach(BannerCategory.allCases, id: \.rawValue) { category in
                    ListRow(category.title, note: line(category.rawValue), dimmed: macOff) {
                        FerbSwitch(category.title, isOn: Binding(get: { store.banners[category.rawValue] ?? true },
                                                                 set: { on in set(category, on) }))
                    }
                }
            }
            .opacity(macOff ? 0.55 : 1)
        } else if asked {
            SettingsWait(words: "FERB isn’t answering yet", detail: "Your choices appear here as soon as it’s back.", working: false)
            SettingsSkeleton(rows: 5, lines: false)
        } else {
            SettingsWait(words: "Asking FERB what it notifies you about")
            SettingsSkeleton(rows: 5, lines: false)
        }
    }

    private var notificationsNote: RowNote? {
        switch models.notifications {
        case .granted?: return .plain("Allowed in macOS")
        case .denied?: return .asks("Off in macOS, so none of the ones below reach you")
        case .notDetermined?: return .plain("macOS hasn’t asked about them yet")
        default: return nil
        }
    }

    private func line(_ row: String) -> RowNote? { said?.row == row ? said?.note : nil }
    private func saved(_ row: String) { said = (row, RowSaid.saved) }

    private func set(_ category: BannerCategory, _ on: Bool) {
        Task {
            if await store.setBannerSaying(category, on) {
                said = (category.rawValue, RowSaid.saved)
            } else {
                said = (category.rawValue, .failed("FERB couldn’t save this, so it’s back as it was. Try again in a moment."))
            }
        }
    }

    /// Reads the switches and macOS's answer when the tab shows.
    func load() async {
        await store.loadBanners()
        asked = true
        await models.readNotificationsNow()
    }
}

/// Sound › Individual sounds: the eight sounds, each a row with its meaning on its line and its switch at the end;
/// clicking a row plays it as the engine would play it now (a sound that's off stays silent), and its line says
/// "Playing" beside three small bars while it rings.
struct IndividualSoundsPage: View {
    @ObservedObject var feedback: SoundFeedback
    @State private var playing: SoundSwitch?

    private static let first: [SoundSwitch] = [.needsYou, .error, .notification]

    var body: some View {
        ListCard("Click a sound to hear it") {
            ForEach(Self.first, id: \.self) { row($0) }
        }
        ListCard {
            ForEach(SoundSwitch.allCases.filter { !Self.first.contains($0) }, id: \.self) { row($0) }
        }
    }

    private func row(_ sound: SoundSwitch) -> some View {
        SettingsSoundRow(title: sound.title, meaning: sound.meaning, isOn: feedback.binding(sound),
                         playing: playing == sound, dimmed: !feedback.enabled) {
            feedback.preview(sound)
            guard feedback.enabled, feedback.isOn(sound) else { return }
            playing = sound
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                if playing == sound { playing = nil }
            }
        }
    }
}

/// One of FERB's sounds as a row: click the row to hear it, the switch at its end turns it on or off. While it rings
/// its line says "Playing" beside three small bars (still under Reduce Motion). The size and rhythm of a ListRow.
struct SettingsSoundRow: View {
    let title: String
    let meaning: String
    @Binding var isOn: Bool
    var playing = false
    var dimmed = false
    let play: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: Space.m) {
            Button(action: play) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).ink(.body, dimmed ? .dim : .primary).fixedSize(horizontal: false, vertical: true)
                    ZStack(alignment: .leading) {
                        if playing {
                            HStack(spacing: 5) {
                                SettingsSoundBars()
                                Text("Playing").ink(.note, .dim)
                            }
                            .transition(.swap)
                        } else {
                            Text(meaning).ink(.note, .faint).fixedSize(horizontal: false, vertical: true).transition(.swap)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(SinkOnly())
            .accessibilityHint("Click to hear it")
            FerbSwitch(title, isOn: $isOn)
        }
        .padding(.trailing, 14)
        .padding(.vertical, Space.s + 1)
        .frame(minHeight: 52)
        .background {
            Radius.shape(Radius.chip).fill(hovered || playing ? Tone.fill1 : .clear)
                .padding(.leading, -8).padding(.trailing, 6).padding(.vertical, 5)
        }
        .ferbHover(pointing: true, label: "sound") { hovered = $0 }
        .animation(Motion.hover, value: hovered)
        .animation(Motion.quick, value: playing)
        .disabled(dimmed)
    }
}

struct SettingsSoundBars: View {
    @Calm private var calm
    var body: some View {
        TimelineView(.animation(paused: calm)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { index in
                    let wave = calm ? 0.6 : 0.5 + 0.5 * sin(t * 9 + Double(index) * 1.7)
                    Capsule().fill(Lamp.blue).frame(width: 2, height: 3 + 6 * wave)
                }
            }
            .frame(width: 10, height: 10)
        }
        .accessibilityHidden(true)
    }
}
