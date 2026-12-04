import ActivityKit
import FerbDesign
import SwiftUI
import WidgetKit

// FERB's Live Activity (kb APP-1192, PH-G9; the redesign's re.phone.island and re.phone.lock): the app keeps it current
// (FerbAppModel/LiveActivity.swift); this extension only draws it, with FerbDesign's views.
@main
struct FerbActivityBundle: WidgetBundle {
    var body: some Widget { FerbActivityWidget() }
}

struct FerbActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FerbActivityAttributes.self) { context in
            FerbLiveCard(context.state)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { FerbIslandExpanded(context.state) }
            } compactLeading: {
                FerbIslandLeading(context.state)
            } compactTrailing: {
                FerbIslandTrailing(context.state)
            } minimal: {
                FerbIslandLeading(context.state)
            }
            // amber while it needs him, a soft green when it is done (re.phone.island)
            .keylineTint(context.state.look == .done ? Lamp.green : PhoneTone.amber)
        }
    }
}
