#if DEBUG && targetEnvironment(simulator)
import FerbDesign
import SwiftUI

// A Debug simulator started with `-FERBUITestPager YES` shows the tabs' pager (the owner, 2026-12-03: swipe left and
// right between the pages) over stand-in pages: the real TabBarHost and TabPager, the chat page holding the message
// box's row of tiles, so the UI test can swipe between pages and on the tiles. Never in a Release build or on a phone.
struct PagerCheckPage: View {
    @State private var tab: PhoneTab = .chat
    @State private var progress = PagerProgress()

    var body: some View {
        PhoneScreen(moment: .lab(12.5), glide: false) {
            TabBarHost(chosen: tab, waiting: nil, onTab: { tab = $0 }, onProfile: {}, progress: progress) {
                TabPager(chosen: tab, onSettle: { tab = $0 }, onProgress: { [progress] in progress.value = $0 }) { t in
                    VStack(spacing: 16) {
                        TopBar(chosen: t, waiting: nil)
                        Spacer()
                        Text("On \(t.title)").font(.title.bold()).foregroundStyle(.white).accessibilityIdentifier("on-\(t.title.lowercased())")
                        Spacer()
                        if t == .chat {
                            AttachmentRow {
                                ForEach(1...8, id: \.self) { i in
                                    AttachmentChip("Photo \(i).pdf", detail: "1 MB", removeLabel: "Remove \(i)", onRemove: {})
                                }
                            }
                            .accessibilityIdentifier("tiles")
                            .padding(.horizontal, 16)
                        }
                    }
                    .padding(.bottom, 60)
                }
            }
        }
    }
}
#endif
