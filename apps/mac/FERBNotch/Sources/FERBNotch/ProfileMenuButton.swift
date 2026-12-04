import AppKit
import OSLog
import SwiftUI
import FerbKit

/// Keep the profile glyph outside NSPopUpButton/SwiftUI Menu's intrinsic layout.
/// Lazy menu creation must never change the header's width or image position.
struct ProfileMenuButton: NSViewRepresentable {
    let model: NotchModel
    /// Shows the menu under the button (tests stand in their own; AppKit's runs its own event loop).
    static let log = Logger(subsystem: "com.ferb.FERB", category: "spaces")
    @MainActor static var present: (NSMenu, NSButton) -> Void = { menu, button in
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: button)
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSButton {
        let button = ProfileFace(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        button.setButtonType(.momentaryChange)
        button.isBordered = false
        button.title = ""
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.image = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
        button.image?.size = NSSize(width: 18, height: 18)
        button.alternateImage = button.image   // a press keeps the glyph (momentaryChange shows the alternate image)
        button.contentTintColor = NSColor(Tone.textDim)      // the kit's dim ink (NotchControls)
        button.focusRingType = .none
        button.toolTip = "Profile and options"
        button.setAccessibilityLabel("Profile and options")
        button.target = context.coordinator
        button.action = #selector(Coordinator.showMenu(_:))
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {}

    @MainActor
    final class Coordinator: NSObject {
        private let model: NotchModel
        init(model: NotchModel) { self.model = model }

        @objc func showMenu(_ button: NSButton) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            add("Open app window", to: menu) { [model] in model.onOpenWindow?() }
            add("Conversation history", to: menu, action: model.history)
            add("Settings…", to: menu, key: ",") { [model] in model.onSettings?() }
            if model.session.phase == .result {
                menu.addItem(.separator())
                add("Reveal in Finder", to: menu, key: "r", action: model.revealDocument)
            }
            if !model.runningTasks.isEmpty {
                menu.addItem(.separator())
                // each running task with the amber lamp before it (setup.menu.profile); choosing one still shows it
                for (taskID, goal) in model.runningTasks.sorted(by: { $0.key < $1.key }) {
                    add("Running: " + goal, to: menu, lamp: NSColor(Lamp.amber)) { [model] in model.selectRunningTask(taskID) }
                }
            }
            menu.addItem(.separator())
            let connection = NSMenuItem(title: model.connectionLine, action: nil, keyEquivalent: "")
            let connectionMenu = NSMenu()
            add("Reconnect to FERB", to: connectionMenu) { [model] in
                model.disconnectDaemon()
                model.connectDaemon()
            }
            connection.submenu = connectionMenu
            menu.addItem(connection)
            menu.addItem(.separator())
            add("Hide FERB", to: menu) { [model] in model.collapse() }
            add("Quit FERB", to: menu, key: "q") { NSApplication.shared.terminate(nil) }
            model.setProfileMenuOpen(true)
            (button as? ProfileFace)?.open = true             // lit while its menu is open
            ProfileMenuButton.log.notice("Profile menu opens (window key \(button.window?.isKeyWindow == true, privacy: .public))")
            defer {
                (button as? ProfileFace)?.open = false
                model.setProfileMenuOpen(false)
                ProfileMenuButton.log.notice("Profile menu closes")
            }
            ProfileMenuButton.present(menu, button)
        }

        private func add(_ title: String, to menu: NSMenu, enabled: Bool = true,
                         key: String = "", lamp: NSColor? = nil, action: @escaping () -> Void) {
            let command = MenuCommand(action)
            let item = NSMenuItem(title: title, action: #selector(MenuCommand.run), keyEquivalent: key)
            item.target = command
            item.representedObject = command // NSMenuItem's target is weak.
            item.isEnabled = enabled
            if let lamp {
                let dot = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
                    lamp.setFill()
                    NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
                    return true
                }
                dot.cacheMode = .never
                item.image = dot
            }
            menu.addItem(item)
        }
    }
}

/// The profile button's face (setup.menu.profile): resting in the kit's dim ink on nothing; under the pointer it
/// brightens on the kit's hover fill with the pointing hand, and it stays lit while its menu is open. Only the colours
/// change: the glyph never moves or resizes (APP-556).
final class ProfileFace: NSButton {
    private var hovered = false { didSet { restyle() } }
    var open = false { didSet { restyle() } }
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func restyle() {
        let lit = hovered || open
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            layer?.backgroundColor = lit ? NSColor(Tone.fill3).cgColor : NSColor.clear.cgColor
            contentTintColor = NSColor(lit ? Tone.text : Tone.textDim)
        }
    }
}

@MainActor
private final class MenuCommand: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}
