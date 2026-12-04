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
        let button = ProfileGlyphButton(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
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
                for (taskID, goal) in model.runningTasks.sorted(by: { $0.key < $1.key }) {
                    // cut in the middle when long, so the menu keeps its width; the amber lamp before it (notch.shell)
                    add("Running: " + Self.middleCut(goal), to: menu, lamp: Lamp.amber) { [model] in
                        model.selectRunningTask(taskID)
                    }
                }
            }
            menu.addItem(.separator())
            let connection = NSMenuItem(title: model.connectionLine, action: nil, keyEquivalent: "")
            connection.image = Self.lamp(model.daemonLink.state == .connected ? Lamp.green
                                         : (model.daemonLink.state == .unreachable ? Lamp.red : Lamp.amber))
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
            (button as? ProfileGlyphButton)?.menuOpen = true
            ProfileMenuButton.log.notice("Profile menu opens (window key \(button.window?.isKeyWindow == true, privacy: .public))")
            defer {
                (button as? ProfileGlyphButton)?.menuOpen = false
                model.setProfileMenuOpen(false)
                ProfileMenuButton.log.notice("Profile menu closes")
            }
            ProfileMenuButton.present(menu, button)
        }

        /// A long item cut in the middle: its start and its end stay.
        static func middleCut(_ text: String, limit: Int = 48) -> String {
            guard text.count > limit else { return text }
            let half = (limit - 1) / 2
            return String(text.prefix(half)).trimmingCharacters(in: .whitespaces) + "…"
                + String(text.suffix(limit - 1 - half)).trimmingCharacters(in: .whitespaces)
        }

        /// The kit's lamp as a menu item's image: a 6 pt dot.
        static func lamp(_ color: Color) -> NSImage {
            let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
                NSColor(color).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                return true
            }
            image.isTemplate = false
            return image
        }

        private func add(_ title: String, to menu: NSMenu, enabled: Bool = true,
                         key: String = "", lamp: Color? = nil, action: @escaping () -> Void) {
            let command = MenuCommand(action)
            let item = NSMenuItem(title: title, action: #selector(MenuCommand.run), keyEquivalent: key)
            if let lamp { item.image = Self.lamp(lamp) }
            item.target = command
            item.representedObject = command // NSMenuItem's target is weak.
            item.isEnabled = enabled
            menu.addItem(item)
        }
    }
}

@MainActor
private final class MenuCommand: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}

/// The profile button: it brightens under the pointer, shows the hand and stays lit while its menu is open
/// (setup.menu.profile, notch.shell "Controls hovered"): the kit's round control, ivory on a faint circle.
final class ProfileGlyphButton: NSButton {
    private var hovered = false { didSet { refresh() } }
    var menuOpen = false { didSet { refresh() } }
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func refresh() {
        let lit = hovered || menuOpen
        contentTintColor = NSColor(lit ? Tone.text : Tone.textDim)
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.backgroundColor = lit ? NSColor(Tone.text).withAlphaComponent(0.10).cgColor : NSColor.clear.cgColor
    }
}
