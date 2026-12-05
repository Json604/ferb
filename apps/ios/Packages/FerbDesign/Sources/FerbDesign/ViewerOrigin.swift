import SwiftUI

/// Where each thing he can open in the chat sits on the screen (the owner, 2026-12-05: "i didnt wanted an abrupt open
/// ... it shoudl be smooth expanded transition with curved borders"): the chat's viewer grows out of the one he tapped
/// (a picture's tile, a file's chip, FERB's picture, a task's file) and shrinks back into it. A thing marks itself with
/// `viewerOrigin(_:radius:)` and its tap says `tap(_:)` before it opens; one that went (scrolled away) gets a short
/// scale and fade. Android: ui/Viewer.kt `ViewerOrigins`.
@MainActor
public final class ViewerOrigins {
    public init() {}
    private var frames: [String: (rect: CGRect, radius: CGFloat)] = [:]
    private var tapped: String?

    /// His tap on the thing marked `key`: the viewer opens from it.
    public func tap(_ key: String) { tapped = key }
    /// The thing he tapped last (once: the viewer takes it).
    public func take() -> String? {
        defer { tapped = nil }
        return tapped
    }
    /// Where the thing marked `key` is now (global points) and its corners; nil when it isn't on screen.
    public func frame(_ key: String?) -> (rect: CGRect, radius: CGFloat)? { key.flatMap { frames[$0] } }

    func set(_ key: String, _ rect: CGRect?, radius: CGFloat) {
        if let rect { frames[key] = (rect, radius) } else { frames[key] = nil }
    }
}

private struct ViewerOriginsKey: EnvironmentKey { static let defaultValue: ViewerOrigins? = nil }

public extension EnvironmentValues {
    /// The chat's `ViewerOrigins` (the chat provides one); nil: the viewer opens with a scale and a fade.
    var viewerOrigins: ViewerOrigins? {
        get { self[ViewerOriginsKey.self] }
        set { self[ViewerOriginsKey.self] = newValue }
    }
}

public extension View {
    /// Marks this thing as `key` (nil: not marked), with its corners `radius`, so the viewer can grow out of it.
    func viewerOrigin(_ key: String?, radius: CGFloat) -> some View { modifier(ViewerOriginMark(key: key, radius: radius)) }
}

private struct ViewerOriginMark: ViewModifier {
    let key: String?
    let radius: CGFloat
    @Environment(\.viewerOrigins) private var origins

    func body(content: Content) -> some View {
        if let origins, let key {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { origins.set(key, $0, radius: radius) }
                .onDisappear { origins.set(key, nil, radius: radius) }
        } else {
            content
        }
    }
}
