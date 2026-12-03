import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The four tabs as pages side by side (the owner, 2026-12-03: "on phone apps, swipe left right should aslo switch the
/// pages"): a horizontal drag moves between Chat, Tasks, Files and Mac, the page following the finger, settling on the
/// paging scroll's own spring; a tab's tap scrolls there on the tabs' spring (FerbMotion.tab); no wrap past the ends
/// (they rubber-band). It is UIKit's nested scrolling: a page's own sideways content (the message box's tiles, a
/// carousel, Terminal's strip and its web view) takes a horizontal drag first, a vertical drag goes to the page's list
/// (the direction is locked at the start of each drag, past the touch slop), and text selection keeps its own. While
/// the keyboard is up the pages stay put, so moving through typed words never turns the page. Pages are built when
/// they come into view and then left as they are: a drag only moves them. Android: PhonePager.kt, the same.
public struct TabPager<Page: View>: View {
    let chosen: PhoneTab
    let onSettle: (PhoneTab) -> Void
    /// Where the pages are, as a fractional tab index, as they move (the bar's pill follows it).
    var onProgress: ((CGFloat) -> Void)?
    let page: (PhoneTab) -> Page
    @State private var position: PhoneTab?
    @State private var keyboard = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    public init(chosen: PhoneTab, onSettle: @escaping (PhoneTab) -> Void, onProgress: ((CGFloat) -> Void)? = nil,
                @ViewBuilder page: @escaping (PhoneTab) -> Page) {
        self.onProgress = onProgress
        self.chosen = chosen
        self.onSettle = onSettle
        self.page = page
    }

    public var body: some View {
        GeometryReader { geo in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(PhoneTab.allCases, id: \.self) { tab in
                        page(tab)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .id(tab)
                    }
                }
                .scrollTargetLayout()
                // the row's place under the scroll: the pages' offset, so the pill can follow the finger
                .background {
                    GeometryReader { row in
                        Color.clear.preference(key: PagerOffsetKey.self, value: row.frame(in: .named("pager")).minX)
                    }
                }
            }
            .coordinateSpace(name: "pager")
            .onPreferenceChange(PagerOffsetKey.self) { x in
                if geo.size.width > 0 { onProgress?(-x / geo.size.width) }
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollIndicators(.hidden)
            .scrollDisabled(keyboard)
            .onAppear { position = chosen }
            // a tab's tap: the pages slide there on the tabs' spring
            .onChange(of: chosen) { _, now in
                guard position != now else { return }
                withAnimation(reduce ? FerbMotion.reduced.animation : FerbMotion.tab.animation) { position = now }
            }
            // a swipe: the tab the page came to is the chosen one (the bar's pill goes there)
            .onChange(of: position) { _, now in
                if let now, now != chosen { onSettle(now) }
            }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        #endif
    }
}

/// The pages' row's left edge in the pager (its scroll offset, negated).
struct PagerOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Where the pages are while dragged, as a fractional tab index. Written by TabPager on every frame of a drag and read
/// only by the top bar, so a drag redraws the bar's pill and nothing of the pages (their views stay as they are).
@Observable
public final class PagerProgress {
    public var value: CGFloat?
    public init() {}
}
