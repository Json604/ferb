import AppKit
import SwiftUI
import NotchCore

/// The transcript's reminder details, directly on the notch's black glass.
/// The notch's reminder arrival (APP-622, APP-762): its buttons (Done; a timer's Stop and Repeat) take their own clicks
/// and anywhere else opens today's chat (APP-622, APP-624). For VoiceOver it is one button that opens the chat, with
/// its buttons as named actions (APP-765), so Stop, Repeat and Done are reachable without the pointer.
struct ReminderArrivalSurface: View {
    let card: ResultCard
    let text: String
    @ObservedObject var model: NotchModel

    var body: some View {
        // it grows to fit its words and never scrolls, so Done is always reachable (cards.arrival.reminder)
        ReminderArrivalView(card: card, text: text, model: model)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .pointingHand("reminder")
            .onTapGesture { model.openReminderChat() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Open reminder in chat")
            .accessibilityAction { model.openReminderChat() }
            .accessibilityActions {
                ForEach(model.arrivalActions(card)) { action in Button(action.name) { action.run() } }
            }
    }
}

struct ReminderArrivalView: View {
    let card: ResultCard
    let text: String
    var model: NotchModel? = nil

    var body: some View {
        ReminderCard(card: card, framed: false, words: Self.words(card, text), model: model)
            .padding(.horizontal, 26).padding(.top, 16).padding(.bottom, 24)
    }

    /// The reminder's own words under its title, when they say more than it (as its box in the chat, CardBoxes.words).
    static func words(_ card: ResultCard, _ text: String) -> String? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return card.isTimer || words.isEmpty || words == card.title ? nil : words
    }
}
