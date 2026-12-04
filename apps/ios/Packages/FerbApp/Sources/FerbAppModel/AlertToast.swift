import Foundation

/// FERB's alerts as a toast (kb APP-1109; FERB.app NotchCore/OwnerAlerts.swift; Android model/AlertToast.kt): the newest
/// one floats over the chat's foot and leaves by itself after `seconds` in front of the owner (put away on every
/// device), unless the stack is open or his finger is on it. Every phone alert comes from the Mac and none has a button,
/// so every one leaves by itself.
public enum AlertToast {
    /// FERB.app's `OwnerAlerts.toastSeconds`: the six seconds of its planning preview (APP-624).
    public static let seconds: Double = 6

    /// How long a toast with these words stays (the redesign's phonechat.toasts): six seconds, and one more for every
    /// ten words past twenty, so a long note can be read.
    public static func seconds(for words: String) -> Double {
        let count = words.split(whereSeparator: { $0.isWhitespace }).count
        return seconds + Double(max(0, count - 20) / 10)
    }
}
