import AppKit
import SwiftUI
import FerbKit

/// A macOS alert in FERB's look (setup.alerts): FERB's mark, a short title, the explanation under it, the buttons at
/// the foot with real ranks: the safe, expected answer is the primary; what stops or removes something is drawn as
/// destructive. Two short buttons share a row (the primary on the right, as macOS has it); three, or long ones, stack,
/// primary first. It runs modally on the Space showing, as FERB's alerts do (AppWindowPresentation).
struct FerbAlertButton: Equatable {
    var title: String
    var rank: ButtonRank
}

struct FerbAlertView: View {
    let title: String
    let message: String?
    let buttons: [FerbAlertButton]
    var width: CGFloat = 300
    /// A command to copy, drawn in a code box under the message ("ferb setup").
    var code: String? = nil
    /// What the alert asks him to choose, drawn between the words and the buttons (the lab's accessory: the keep-awake
    /// question's two options and its switch).
    var accessory: AnyView? = nil
    /// The button pressed, by its index in `buttons`.
    var pick: (Int) -> Void = { _ in }

    var body: some View {
        VStack(spacing: Space.m) {
            FerbMark(size: 52, mood: .ready)
            VStack(spacing: Space.xs + 2) {
                Text(title).ink(.heading).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if let message {
                    Text(message).ink(.note, .dim).multilineTextAlignment(.center).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let code { CodeBox(code) }
            if let accessory { accessory }
            Group {
                if buttons.count == 2 && buttons.allSatisfy({ $0.title.count <= 16 }) {
                    HStack(spacing: Space.s) { ForEach(Array(buttons.enumerated()), id: \.offset) { button($0.offset) } }
                } else {
                    // stacked, the main button comes first, as macOS stacks an alert's buttons
                    let order = buttons.indices.filter { buttons[$0].rank == .primary }
                        + buttons.indices.filter { buttons[$0].rank != .primary }
                    VStack(spacing: Space.s) { ForEach(order, id: \.self) { button($0) } }
                }
            }
            .padding(.top, Space.xs)
        }
        .padding(Space.l + Space.xs)
        .frame(width: width)
        .background { Frost(top: 0.86, bottom: 0.8).clipShape(Radius.shape(Radius.window)) }
        .environment(\.colorScheme, .dark)
    }

    private func button(_ index: Int) -> some View {
        Button(buttons[index].title) { pick(index) }
            .buttonStyle(.ferb(buttons[index].rank, wide: true))
            .keyboardShortcut(buttons[index].rank == .primary ? .defaultAction : nil)
    }
}

/// The window an alert runs in: borderless glass that takes the keyboard (Return presses the primary) and closes with
/// Escape as its last non-primary button.
final class FerbAlertPanel: NSPanel {
    var cancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { cancel?() }
}

@MainActor
enum FerbAlert {
    /// Runs the alert (tests stand in their own): the index of the button pressed.
    static var run: (FerbAlertView) -> Int = { view in
        var picked = view.buttons.indices.last ?? 0
        let panel = FerbAlertPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                                   defer: true)
        var shown = view
        shown.pick = { index in
            picked = index
            NSApp.stopModal()
        }
        let host = NSHostingView(rootView: shown.shadow(color: .black.opacity(0.5), radius: 40, y: 18).padding(48))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .modalPanel
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // Escape answers as the plain way out: the regular button ("Not now"), else the one that isn't the primary,
        // else the only one
        let way = view.buttons.indices.last { view.buttons[$0].rank == .regular }
            ?? view.buttons.indices.last { view.buttons[$0].rank != .primary } ?? 0
        panel.cancel = {
            picked = way
            NSApp.stopModal()
        }
        if let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameOrigin(CGPoint(x: screen.midX - panel.frame.width / 2,
                                         y: screen.midY - panel.frame.height / 2 + screen.height * 0.12))
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return picked
    }

    /// Shows the alert on the Space showing (APP-796) and returns the index of the button pressed.
    @discardableResult
    static func show(_ title: String, message: String? = nil, buttons: [FerbAlertButton] = [.init(title: "OK", rank: .primary)],
                     width: CGFloat = 300, code: String? = nil, accessory: AnyView? = nil) -> Int {
        let view = FerbAlertView(title: title, message: message, buttons: buttons, width: width, code: code,
                                 accessory: accessory)
        return AppWindowPresentation.opening("an alert", activating: true) { run(view) }
    }
}
