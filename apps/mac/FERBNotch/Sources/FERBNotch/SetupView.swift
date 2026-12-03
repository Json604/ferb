import SwiftUI
import NotchCore
import FerbKit

// What setup's old step views left for the rest of FERB.app (there is no setup window, APP-685): the window's glass and
// its buttons. Settings' tabs are drawn in the redesign's calm format in their own files (T-1369: SettingsAI.swift,
// SettingsPermissions.swift, SettingsBrowsers.swift), on the same setup model (plan C).

struct SetupGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> FerbGlassView {          // APP-785: progressive, heavy at the top
        let view = FerbGlassView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: FerbGlassView, context: Context) {}
}

/// The window's buttons: the design kit's (FerbKit's FerbButtonStyle) since the redesign (T-1369).
struct SetupActionStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        FerbKit.FerbButtonStyle(primary ? .primary : .regular).makeBody(configuration: configuration)
    }
}
