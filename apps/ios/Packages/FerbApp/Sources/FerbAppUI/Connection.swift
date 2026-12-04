import FerbAppModel
import FerbDesign
import FerbMobile
import SwiftUI

// The connection control in the top bar and its sheet (kb PHN-751, PHN-752; Android's ui/Connection.kt): the one place
// the link's state is read for them. Connecting is never an error: "can't reach" waits for UiState.linkLost (PHN-753).

/// The link's mark: connected by its path, else connecting until the Mac has really been out of reach.
func linkMark(_ l: LinkStatus?, lost: Bool) -> LinkMark {
    if l?.phase == .online {
        switch l?.path {
        case .direct: return .direct
        case .ownRelay: return .ownRelay
        default: return .sharedRelay
        }
    }
    return lost ? .unreachable : .connecting
}

/// How the link stands, in his words.
func linkStateWords(_ mark: LinkMark) -> String {
    switch mark {
    case .connecting: L.s("conn_connecting")
    case .unreachable: L.s("conn_unreachable")
    default: L.s("conn_connected")
    }
}

/// The path, in his words, when connected.
func linkPathWords(_ mark: LinkMark) -> String? {
    switch mark {
    case .direct: L.s("conn_direct")
    case .ownRelay: L.s("mac_own_relay")
    case .sharedRelay: L.s("conn_shared")
    default: nil
    }
}

/// The control's value: its mark, what VoiceOver says, and its tap (the sheet).
@MainActor
func connection(_ model: AppModel) -> Connection {
    let mark = linkMark(model.ui.link, lost: model.ui.linkLost)
    let words = [linkStateWords(mark), linkPathWords(mark)].compactMap { $0 }.joined(separator: ", ")
    return Connection(mark: mark, label: L.s("conn_a11y", words)) { model.show(.connection) }
}

/// The connection sheet (the redesign's phonemore.sheet.connection): the Mac's name, the link's mark beside its state and
/// path (or, when the Mac can't be reached, what would bring it back), on the shared relay what works there, Try again
/// only when the Mac can't be reached (it becomes "Trying" the moment it is pressed), and the Mac tab for the rest.
/// Connecting is a loader, never an error (PHN-750, PHN-755).
struct ConnectionSheetFor: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void
    @State private var trying = false

    var body: some View {
        let mark = linkMark(model.ui.link, lost: model.ui.linkLost)
        // what would bring it back ("Open FERB on the Mac"), never the link's raw reason (ORCH-789); else the lab's line
        let allow = model.ui.link?.problem?.allow.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        let path = mark == .unreachable ? (allow ?? L.s("conn_no_answer")) : linkPathWords(mark)
        PaperSheet(model.ui.mac?.name ?? L.s("mac_name"), insets: insets, onDismiss: close) {
            HStack(alignment: .top, spacing: 12) {
                LinkMarkView(mark, size: 28).background(Ink.black, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(linkStateWords(mark)).phone(.heading, .black)
                    if let path { Text(path).phone(.body, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .accessibilityElement(children: .combine)
            if mark == .sharedRelay { RelayTable() }
            VStack(spacing: 8) {
                if mark == .unreachable {
                    Pill(title: L.s("try_again"), kind: .black, phase: trying ? .working(L.s("sheet_trying")) : .idle,
                         onClick: trying ? nil : { trying = true; model.retryLink() })
                }
                Pill(title: L.s("conn_more"), kind: .grey, height: 48) { close(); model.choose(.mac) }
            }
        }
        // the press is answered by the link: trying ends when its state moves (or after a while with no word)
        .onChange(of: model.ui.link?.phase) { _, p in if p != .connecting { trying = false } }
        .task(id: trying) {
            guard trying else { return }
            try? await Task.sleep(for: .seconds(10))
            trying = false
        }
    }
}
