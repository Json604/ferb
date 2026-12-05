#if DEBUG && targetEnvironment(simulator)
import FerbDesign
import SwiftUI

// A Debug simulator started with `-FERBUITestHoldPull YES` shows the chat's list (the real FollowingList) with a few
// rows and its pull and hold at the top (the owner, 2026-12-04: "scroll down and hold for 1-2 seconds to go back"),
// counting what it opened, so the UI test can pull, hold and let go on a real scroll view. Never in a Release build or
// on a phone.
struct HoldPullCheckPage: View {
    @State private var pull = HoldPullState()
    @State private var opened = 0

    var body: some View {
        PhoneScreen(moment: .lab(12.5), glide: false) {
            VStack(spacing: 0) {
                Text("opened-\(opened)").font(.title3.bold()).foregroundStyle(.white).accessibilityIdentifier("opened")
                    .padding(.top, 60)
                FollowingList(end: ListEnd(key: "r6", mine: false, value: 6), keys: (1...6).map { "r\($0)" },
                              padding: EdgeInsets(top: 16, leading: 16, bottom: 12, trailing: 16),
                              pull: (pull, "Earlier messages", "Keep holding", "Let go to see them"), jump: { _ in nil }, over: { _ in EmptyView() }) {
                    ForEach(1...6, id: \.self) { i in
                        Text("Today line \(i).").foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading).id("r\(i)")
                    }
                }
                .accessibilityIdentifier("pull-list")
            }
        }
        .onAppear {
            pull.enabled = true
            pull.onOpen = { opened += 1 }
        }
    }
}
#endif
