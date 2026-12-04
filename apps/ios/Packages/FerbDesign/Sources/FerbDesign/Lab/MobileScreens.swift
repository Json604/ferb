// Ported from ~/Desktop/ferb-glass-lab Sources/FerbGlassLab/MobileScreens.swift at 23a0fde (LabSource.commit): the
// twelve phone screens' pages and sheets and the frame they sit in (MobileContent, as PhoneScreen). Kept: every
// layout, number and word of the lab's iPhone. Changed so the app can draw real data with them (kb PHN-509, the way
// Android's design module did): each page and sheet is a stateless view whose data and callbacks are parameters,
// with defaults that draw the lab's sample (LabSample.swift); the pages that hold lists (chat, tasks, files) scroll
// when the list is longer than the screen (the lab's still screens never are); `os` is PhoneInsets. The lab's stage
// (MobileStage, LabModel) is not carried; the gallery (FerbGallery) is its stand-in.

import SwiftUI

// The phone screens. One description, the same on both phones. Every name, task, code and place is invented.

// MARK: The frame

/// Every phone screen (MobileContent): the sky over the owner, the season's layer when `season` is on (the home
/// screen only; it fades out over 1.4 s when switched off, as a chat starts), the page below the status bar, and a
/// sheet over it. The sky's ink and the moment are given to everything inside. It fills the whole screen, under the
/// system's bars: the app passes their size as `insets`.
public struct PhoneScreen<Page: View, SheetContent: View>: View {
    let moment: SkyMoment
    var insets: PhoneInsets = .lab
    var season = false
    /// The sky glides to a new time over 2.2 s (the lab's Stage), unless off.
    var glide = true
    var sheet: SheetContent
    var page: Page

    public init(moment: SkyMoment, insets: PhoneInsets = .lab, season: Bool = false, glide: Bool = true,
                @ViewBuilder sheet: () -> SheetContent, @ViewBuilder page: () -> Page) {
        self.moment = moment
        self.insets = insets
        self.season = season
        self.glide = glide
        self.sheet = sheet()
        self.page = page()
    }

    public var body: some View {
        ZStack {
            SkyView(date: moment.date, latitude: moment.place.latitude, longitude: moment.place.longitude)
                .animation(glide ? .easeInOut(duration: 2.2) : nil, value: moment.date)
                .accessibilityHidden(true)
            // The season is Home's, drawn in its empty band (HomePage, the redesign's re.phone.home); a chat keeps just the
            // sky, sun, moon and stars.
            page.padding(.top, insets.top)
            sheet
        }
        .background(Color.black)
        .environment(\.skyInk, moment.ink)
        .environment(\.skyMoment, moment)
        // FERB's black lifts one step over a dark sky (the redesign's SkyTime.ferb)
        .environment(\.ferbSurface, FerbSurface.of(lightTop: moment.look.lightTop))
        .environment(\.phoneInsets, insets)
        .ignoresSafeArea()
    }
}

public extension PhoneScreen where SheetContent == EmptyView {
    init(moment: SkyMoment, insets: PhoneInsets = .lab, season: Bool = false, glide: Bool = true, @ViewBuilder page: () -> Page) {
        self.init(moment: moment, insets: insets, season: season, glide: glide, sheet: { EmptyView() }, page: page)
    }
}

// MARK: Data

/// A row of work: its mark, title, detail and the value on its right.
public struct WorkRow: Equatable, Sendable {
    public var kind: MarkKind
    public var title: String
    public var detail: String
    public var value: String?
    /// Steps done of all, while it runs (the count and its track, PHN-856).
    public var done: Int?
    public var total: Int?
    /// Paused: dim and still, "Paused" leading its line.
    public var paused: Bool
    public init(kind: MarkKind, title: String, detail: String, value: String? = nil, done: Int? = nil, total: Int? = nil, paused: Bool = false) {
        self.kind = kind; self.title = title; self.detail = detail; self.value = value; self.done = done; self.total = total; self.paused = paused
    }
}

/// A labelled group of rows on the sky.
public struct WorkGroup: Equatable, Sendable {
    public var label: String
    public var rows: [WorkRow]
    public init(label: String, rows: [WorkRow]) { self.label = label; self.rows = rows }
}

/// One thing in the chat.
public enum ChatItem: Equatable, Sendable {
    case owner(String)
    case ferb(String)
    case task(headline: String, progress: String, parts: [PlanPart])
    case typing
}

/// A place on the Mac: its symbol, name and how many things are in it.
public struct PlaceRow: Equatable, Sendable {
    public var symbol: String
    public var title: String
    public var count: String?
    public init(symbol: String, title: String, count: String?) { self.symbol = symbol; self.title = title; self.count = count }
}

/// A file: its name and what is known about it.
public struct FileRow: Equatable, Sendable {
    public var name: String
    public var detail: String
    public init(name: String, detail: String) { self.name = name; self.detail = detail }
}

/// A transfer under way.
public struct Transfer: Equatable, Sendable {
    public var title: String
    public var fraction: Double
    public init(title: String, fraction: Double) { self.title = title; self.fraction = fraction }
}

// MARK: Pages

/// Something running, as Home's Running shelf shows it (Kit+RPhone.swift `RunRow`): its name, its count of steps done
/// with the track, and its live line; `waits` while it waits for the Mac (no count, nothing turns).
public struct HomeRun: Equatable, Sendable {
    public var title: String
    public var done: Int
    public var total: Int
    public var line: String
    public var waits: Bool
    public init(title: String, done: Int = 0, total: Int = 0, line: String, waits: Bool = false) {
        self.title = title; self.done = done; self.total = total; self.line = line; self.waits = waits
    }
}

/// One row of a shelf (Home's Came back, Needs you while the question's words aren't known): its state disc, what it is,
/// one line.
public struct HomeRow: Equatable, Sendable {
    public var kind: MarkKind
    public var title: String
    public var detail: String
    /// What came back, as the thing it is (re.phone.home's Came back, PH-G1): its face; nil draws the state disc.
    public var thing: ThingFace?
    /// Its one verb (Directions, Open…): waiting on the Mac's verbs (e3 contract §2, e1).
    public var verb: String?
    public init(kind: MarkKind, title: String, detail: String, thing: ThingFace? = nil, verb: String? = nil) {
        self.kind = kind; self.title = title; self.detail = detail; self.thing = thing; self.verb = verb
    }
}

/// The shelves' names (the lab's words; the app passes its catalog's).
public struct HomeLabels: Equatable, Sendable {
    public var needs: String, running: String, back: String, day: String
    public init(needs: String = "Needs you", running: String = "Running", back: String = "Came back", day: String = "Your day") {
        self.needs = needs; self.running = running; self.back = back; self.day = day
    }
}

/// Home is the day (the redesign's re.phone.home): the greeting and its line from the words corpus, then under them what
/// needs him first (answered in place), what is running, what came back, and the composer always at the foot. A shelf
/// with nothing in it is not shown; while the phone reaches the Mac the shelves show their shape.
public struct HomePage: View {
    @Environment(\.skyInk) private var ink
    @Environment(\.skyMoment) private var moment
    /// The words; nil takes the lab's own for the screen's moment (HomeTexts.lab).
    var texts: HomeTexts?
    /// What needs him: the app's question card (answered in place), or rows when its words aren't known.
    var needs: AnyView?
    var needsRows: [HomeRow]
    var running: [HomeRun]
    /// The words beside Running when more than one runs ("3 on your Mac").
    var runningCount: String?
    var back: [HomeRow]
    /// The line under Came back when more came back than it shows.
    var backMore: String?
    var loading: Bool
    /// When the Mac can't be reached: what still works, in a calm note under the greeting.
    var awayNote: String?
    var labels: HomeLabels
    var insets: PhoneInsets
    var typed: String?
    var onTab: ((PhoneTab) -> Void)?
    var onProfile: (() -> Void)?
    var onNeed: ((Int) -> Void)?
    var onRun: ((Int) -> Void)?
    var onBack: ((Int) -> Void)?
    var onMore: (() -> Void)?
    /// The app's own composer in place of the lab's still one.
    var composer: AnyView?
    /// The way back to earlier days' messages (kb PHN-626, APP-806), at the top of the page.
    var earlier: String?
    var onEarlier: (() -> Void)?
    /// A card FERB keeps live in Running (the memory import's progress while one runs, kb MEM-457), or Update
    /// fingerprint's card above the shelves (PHN-849).
    var live: AnyView?
    var notice: AnyView?
    /// FERB's own line under the greeting (just paired), in its bubble.
    var bubble: String?
    /// The season's leaves, petals or fireflies in the empty sky (Home only; they go as a chat starts).
    var seasons: Bool
    /// The temporary chat's button in the bar (Home is the chat tab: re.phone.home draws it).
    var temporary: TemporaryToggle?

    public init(temporary: TemporaryToggle? = nil, texts: HomeTexts? = nil, needs: AnyView? = nil, needsRows: [HomeRow] = [], running: [HomeRun] = [], runningCount: String? = nil,
                back: [HomeRow] = LabSample.back, backMore: String? = nil, loading: Bool = false, awayNote: String? = nil,
                labels: HomeLabels = HomeLabels(), insets: PhoneInsets = .lab, typed: String? = nil,
                onTab: ((PhoneTab) -> Void)? = nil, onProfile: (() -> Void)? = nil, onNeed: ((Int) -> Void)? = nil,
                onRun: ((Int) -> Void)? = nil, onBack: ((Int) -> Void)? = nil, onMore: (() -> Void)? = nil, composer: AnyView? = nil,
                earlier: String? = nil, onEarlier: (() -> Void)? = nil, live: AnyView? = nil, notice: AnyView? = nil, bubble: String? = nil,
                seasons: Bool = true) {
        self.seasons = seasons
        self.temporary = temporary
        self.texts = texts
        self.needs = needs
        self.needsRows = needsRows
        self.running = running
        self.runningCount = runningCount
        self.back = back
        self.backMore = backMore
        self.loading = loading
        self.awayNote = awayNote
        self.labels = labels
        self.insets = insets
        self.typed = typed
        self.onTab = onTab
        self.onProfile = onProfile
        self.onNeed = onNeed
        self.onRun = onRun
        self.onBack = onBack
        self.onMore = onMore
        self.composer = composer
        self.earlier = earlier
        self.onEarlier = onEarlier
        self.live = live
        self.notice = notice
        self.bubble = bubble
    }

    private var dim: Color { ink.top.opacity(ink.top == .black ? 0.62 : 0.72) }

    public var body: some View {
        let words = texts ?? HomeTexts.lab(moment ?? .lab(12.5))
        let waiting = needs != nil || !needsRows.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            TopBar(chosen: .chat, waiting: waiting ? .tasks : nil, onTab: onTab, onProfile: onProfile, temporary: temporary)
            if let earlier { EarlierLink(earlier, onClick: onEarlier).padding(.top, 4) }
            VStack(alignment: .leading, spacing: 6) {
                Text(words.greeting).phone(.greeting, ink.top).lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    Text(words.subline).phone(.body, dim).fixedSize(horizontal: false, vertical: true)
                    if loading { Spin(size: 13, color: dim) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 28)
            if let awayNote {
                Text(awayNote).phone(.note, .white).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(OnFerbSurface(radius: PhoneRadius.inner))
                    .padding(.horizontal, PhoneMetric.side).padding(.top, 14)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let line = bubble ?? words.chat {
                FerbBubble(line, maxWidth: 300).padding(.horizontal, PhoneMetric.side).padding(.top, 16)
            }
            // the empty sky between the greeting and the shelves: the season keeps to it (re.phone.home · Seasons)
            ZStack {
                if seasons, let m = moment, let kind = SeasonBandKind.of(m.season, night: m.night) {
                    SeasonBand(kind).padding(.vertical, 10).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 12, maxHeight: .infinity)
            VStack(spacing: 14) {
                if let notice { notice }
                if waiting {
                    VStack(spacing: 6) {
                        ShelfLabel(labels.needs)
                        if let needs { needs } else { rows(needsRows, tap: onNeed) }
                    }
                    .transition(.opacity)
                }
                if live != nil || !running.isEmpty {
                    VStack(spacing: 6) {
                        ShelfLabel(labels.running, trailing: running.count > 1 ? runningCount : nil)
                        if let live { live }
                        if !running.isEmpty {
                            ShelfCard(count: running.count) { i in
                                runRow(running[i]).pressable(onRun.map { f in { f(i) } })
                            }
                        }
                    }
                }
                if loading && running.isEmpty && back.isEmpty && !waiting { loadingShelf }
                if !back.isEmpty {
                    VStack(spacing: 6) {
                        ShelfLabel(labels.back)
                        rows(back, tap: onBack, more: backMore)
                    }
                }
                Group {
                    if let composer { composer } else { PhoneComposer(placeholder: words.placeholder, typed: typed) }
                }
            }
            .padding(.horizontal, PhoneMetric.side)
            .padding(.bottom, insets.bottom + 8)
        }
        .animation(KitMotion.move, value: waiting)
    }

    /// Rows on FERB's dark card: at most three, then the line that says how many more.
    private func rows(_ rows: [HomeRow], tap: ((Int) -> Void)?, more: String? = nil) -> some View {
        let shown = Array(rows.prefix(3))
        return ShelfCard(count: shown.count + (more == nil ? 0 : 1)) { i in
            if i < shown.count {
                awayRow(shown[i]).pressable(shown[i].kind == .done ? nil : tap.map { f in { f(i) } })
            } else if let more {
                HStack {
                    Text(more).phone(.label, .white)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.onFerbDim)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .pressable(onMore)
            }
        }
    }

    /// Kit+Phone.swift `AwayRow`: its state disc, what it is, and a line in the state's colour (two lines before it is
    /// cut). A row that asks or failed opens where it is; a done row is only told.
    @ViewBuilder private func awayRow(_ r: HomeRow) -> some View {
        if let face = r.thing, r.kind == .done {
            // a finished one is the thing it made, with its one verb (re.phone.home, Came back: ThingRow)
            ThingRow(face: face, title: r.title, detail: r.detail, verb: r.verb)
                .contentShape(Rectangle())
                .environment(\.onFerb, true)
                .accessibilityElement(children: .combine)
        } else {
            stateRow(r)
        }
    }

    private func stateRow(_ r: HomeRow) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Mark(kind: r.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).phone(.strong, .white).lineLimit(2)
                Text(r.detail).phone(.note, r.kind == .asking ? PhoneTone.amber : (r.kind == .failed ? Lamps.redSoft : PhoneTone.onFerbDim))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if r.kind != .done {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.onFerbDim)
            }
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .environment(\.onFerb, true)
        .accessibilityElement(children: .combine)
    }

    /// Kit+RPhone.swift `RunRow`: its name and count with the track, its live line.
    private func runRow(_ run: HomeRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(run.title).phone(.strong, .white).lineLimit(1)
                Spacer(minLength: 8)
                if !run.waits && run.total > 1 {
                    PhoneTrack(step: run.done + 1, of: run.total).frame(width: CGFloat(run.total) * 13)
                    Text("\(run.done) of \(run.total)").phone(.caption, PhoneTone.onFerbDim).monospacedDigit().fixedSize()
                }
            }
            if !run.line.isEmpty { PhoneLiveLine(run.line, working: !run.waits) }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// While the phone reaches the Mac: the shelves' shapes (Home.swift loadingShelf).
    private var loadingShelf: some View {
        VStack(spacing: 6) {
            ShelfLabel(labels.day)
            ShelfCard(count: 3) { index in
                HStack(spacing: 14) {
                    PhoneRadius.shape(PhoneRadius.chip).fill(.white.opacity(0.14)).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 8) {
                        PhoneSkeleton(width: [180, 150, 200][index], height: 13)
                        PhoneSkeleton(width: [120, 170, 110][index], height: 10)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48)
            }
        }
        .accessibilityElement(children: .ignore)
    }
}

/// FERB's surface under something that is not a card (Home.swift `FerbSurface`).
struct OnFerbSurface: ViewModifier {
    var radius: CGFloat
    @Environment(\.ferbSurface) private var surface
    func body(content: Content) -> some View { content.background(surface, in: PhoneRadius.shape(radius)) }
}

public struct ChatPage: View {
    var items: [ChatItem]
    var insets: PhoneInsets
    var waiting: PhoneTab?
    var onTab: ((PhoneTab) -> Void)?
    var onProfile: (() -> Void)?
    var onWatch: ((Int) -> Void)?
    var onStop: ((Int) -> Void)?
    var placeholder: String
    var composer: AnyView?

    public init(items: [ChatItem] = LabSample.chat, insets: PhoneInsets = .lab, waiting: PhoneTab? = .tasks,
                onTab: ((PhoneTab) -> Void)? = nil, onProfile: (() -> Void)? = nil, onWatch: ((Int) -> Void)? = nil,
                onStop: ((Int) -> Void)? = nil, placeholder: String = "Add to this", composer: AnyView? = nil) {
        self.items = items
        self.insets = insets
        self.waiting = waiting
        self.onTab = onTab
        self.onProfile = onProfile
        self.onWatch = onWatch
        self.onStop = onStop
        self.placeholder = placeholder
        self.composer = composer
    }

    public var body: some View {
        VStack(spacing: 0) {
            TopBar(chosen: .chat, waiting: waiting, onTab: onTab, onProfile: onProfile)
            FitOrScroll {
                VStack(spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                        switch item {
                        case .owner(let text): OwnerBubble(text)
                        case .ferb(let text): FerbBubble(text)
                        case let .task(headline, progress, parts):
                            TaskCard(headline: headline, progress: progress, parts: parts,
                                     onWatch: onWatch.map { f in { f(i) } }, onStop: onStop.map { f in { f(i) } })
                        case .typing: TypingDots()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 12)
            }
            Group {
                if let composer { composer } else { PhoneComposer(placeholder: placeholder) }
            }
            .padding(.horizontal, 16).padding(.bottom, insets.bottom + 8)
        }
    }
}

/// Tasks (the redesign's phonemore.tasks): what waits for him as FERB's dark cards under the deep amber tint (its line
/// in amber), what runs on a white card with its count and the track of its steps and the live line with the spinner
/// after it, what finished with its mark (a failure's reason in red, in full). While the list is on its way, rows in the
/// shape of tasks; when the Mac can't be reached, a line saying the list is what the phone last heard.
public struct TasksPage: View {
    var groups: [WorkGroup]
    var waiting: PhoneTab?
    var onTab: ((PhoneTab) -> Void)?
    var onProfile: (() -> Void)?
    var onRow: ((Int, Int) -> Void)?
    /// What shows when there are no groups.
    var empty: AnyView?
    /// The group whose rows are FERB's waiting cards (the first group by default when it is "waiting").
    var waitingGroup: Int?
    var loading: Bool
    var note: String?
    var count: (Int, Int) -> String
    /// The word that leads a paused task's line.
    var pausedWord: String

    public init(groups: [WorkGroup] = LabSample.tasks, waiting: PhoneTab? = .tasks, onTab: ((PhoneTab) -> Void)? = nil,
                onProfile: (() -> Void)? = nil, onRow: ((Int, Int) -> Void)? = nil, empty: AnyView? = nil, waitingGroup: Int? = 0,
                loading: Bool = false, note: String? = nil, count: @escaping (Int, Int) -> String = { "\($0) of \($1)" },
                pausedWord: String = "Paused") {
        self.pausedWord = pausedWord
        self.groups = groups
        self.waiting = waiting
        self.onTab = onTab
        self.onProfile = onProfile
        self.onRow = onRow
        self.empty = empty
        self.waitingGroup = waitingGroup
        self.loading = loading
        self.note = note
        self.count = count
    }

    public var body: some View {
        VStack(spacing: 0) {
            TopBar(chosen: .tasks, waiting: waiting, onTab: onTab, onProfile: onProfile)
            FitOrScroll {
                // Kit+PhoneMore.swift `TabPage`: the page's parts 8 apart, 16 from the sides, 6 under the bar
                VStack(alignment: .leading, spacing: 8) {
                    if let note { StatusChip(note, mark: .attention).padding(.top, 4) }
                    if loading && groups.isEmpty {
                        // Tasks.swift `tasksLoading`: two groups in the shape of tasks, their labels as shapes too
                        skeletonLabel(110)
                        PaperList {
                            skeletonRow(170, 230)
                            skeletonRow(140, 200)
                            skeletonRow(190, 160)
                        }
                        skeletonLabel(80)
                        PaperList {
                            skeletonRow(150, 210)
                            skeletonRow(180, 120)
                        }
                    } else if groups.isEmpty, let empty { empty }
                    ForEach(Array(groups.enumerated()), id: \.offset) { g, group in
                        SkyLabel(text: group.label).padding(.bottom, -4)   // the lab's label: 2 above its card
                        if g == waitingGroup && group.rows.allSatisfy({ $0.kind == .asking }) {
                            ForEach(Array(group.rows.enumerated()), id: \.offset) { i, row in asks(row).pressable(onRow.map { f in { f(g, i) } }) }
                        } else {
                            PaperList {
                                ForEach(Array(group.rows.enumerated()), id: \.offset) { i, row in
                                    task(row).pressable(onRow.map { f in { f(g, i) } })
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
        }
    }

    /// Tasks.swift `SkyLabel(" ")` with a skeleton laid over it.
    private func skeletonLabel(_ width: CGFloat) -> some View {
        SkyLabel(text: " ").overlay(alignment: .leading) { PhoneSkeleton(width: width, height: 13).padding(.leading, 8).padding(.top, 12) }
            .padding(.bottom, -4)
            .accessibilityHidden(true)
    }

    /// Tasks.swift `SkeletonTaskRow`: a row-shaped placeholder on white while the list is on its way.
    private func skeletonRow(_ title: CGFloat, _ line: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Circle().fill(PhoneTone.paperFill).frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 8) {
                PhoneSkeleton(width: title, height: 13, onPaper: true)
                PhoneSkeleton(width: line, height: 11, onPaper: true)
            }
            Spacer()
        }
        .padding(.vertical, 15)
        .accessibilityHidden(true)
    }

    /// What waits for him (Tasks.swift `TaskSamples.waiting` in `FerbCard(.asks, padding: 16)`): FERB's dark card under
    /// the deep amber tint, white words, its line in amber.
    private func asks(_ row: WorkRow) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(row.title).phone(.strong, .white).fixedSize(horizontal: false, vertical: true)
                if !row.detail.isEmpty {
                    Text(row.detail).phone(.note, PhoneTone.amber).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.white.opacity(0.45)).padding(.top, 4)
        }
        .padding(.vertical, 3)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ZStack { SurfaceFill(radius: PhoneRadius.card); PhoneRadius.shape(PhoneRadius.card).fill(CardTint.asking.phoneWash) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Tasks.swift `TaskRow` on the white card: its mark, its whole title, its line (in code's words with the spinner
    /// after it while it runs; red and in full when it failed; "Paused" leading it when paused, dim and still), the count
    /// of the step under way and the track from two steps on.
    private func task(_ row: WorkRow) -> some View {
        let dim = PhoneTone.onPaperDim
        let live = row.kind == .running && !row.paused
        return HStack(alignment: .top, spacing: 14) {
            (row.paused ? TaskMark(kind: TaskMark.Kind.paused) : TaskMark(kind: row.kind)).padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(row.title).phone(.strong, row.paused ? dim : .black).fixedSize(horizontal: false, vertical: true)
                if row.paused {
                    // Paused on white: dim and still, the word "Paused" doing the work
                    (Text(pausedWord).font(.system(size: 14, weight: .semibold)).foregroundColor(dim)
                        + Text(row.detail.isEmpty ? "" : ". " + row.detail).font(PhoneInk.note.font).foregroundColor(PhoneTone.onPaperFaint))
                        .fixedSize(horizontal: false, vertical: true)
                } else if !row.detail.isEmpty {
                    if live {
                        HStack(spacing: 7) {
                            Text(row.detail).phone(.note, dim).lineLimit(2)
                            Spin(size: 11, color: dim)
                        }
                    } else {
                        Text(row.detail).phone(.note, row.kind == .failed ? PhoneTone.red : dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let done = row.done, let total = row.total, total >= 2, row.kind == .running {
                    HStack(spacing: 10) {
                        PaperStepTrack(states: PaperStepTrack.states(done: done, total: total)).frame(width: min(CGFloat(total) * 18, 150))
                        Text(count(min(done + 1, total), total)).phone(.caption, dim).monospacedDigit()
                    }
                    .padding(.top, 2)
                } else if let value = row.value {
                    Text(value).phone(.caption, dim).monospacedDigit()
                }
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.chevron).padding(.top, 4)
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Tasks.swift `EmptySky`: an empty page: what will show here, and how it comes, straight on the sky in its own ink,
/// centred, 250 points down the page.
public struct EmptySky: View {
    let words: String
    @Environment(\.skyInk) private var ink
    public init(_ words: String) { self.words = words }
    public var body: some View {
        Text(words).phone(.body, ink.low).multilineTextAlignment(.center).frame(maxWidth: 290)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.top, 250)
    }
}

/// A task's state as a small shape on white (Kit+PhoneMore.swift `TaskMark`): the shapes carry the state as well as the
/// colour; a running task is an amber ring with its lamp, a paused one a still hollow ring.
public struct TaskMark: View {
    public enum Kind: Sendable { case done, asking, failed, running, waiting, paused }
    let kind: Kind
    var size: CGFloat = 24
    public init(kind: Kind, size: CGFloat = 24) { self.kind = kind; self.size = size }
    public init(kind: MarkKind, size: CGFloat = 24) {
        switch kind {
        case .done: self.kind = .done
        case .asking: self.kind = .asking
        case .failed: self.kind = .failed
        case .running: self.kind = .running
        case .waiting: self.kind = .waiting
        }
        self.size = size
    }
    public var body: some View {
        ZStack {
            switch kind {
            case .asking:
                Circle().fill(PhoneTone.amber.opacity(0.22))
                Text("?").font(.system(size: size * 0.6, weight: .heavy)).foregroundStyle(PhoneTone.amberOnPaper)
            case .running:
                Circle().strokeBorder(PhoneTone.amber, lineWidth: 2.2)
                BreathingLamp(color: PhoneTone.amber, size: size * 0.34)
            case .done:
                Circle().fill(PhoneTone.onPaper)
                Tick(size: size * 0.55, color: .white)
            case .failed:
                Circle().fill(PhoneTone.red.opacity(0.12))
                Text("!").font(.system(size: size * 0.62, weight: .heavy)).foregroundStyle(PhoneTone.red)
            case .waiting:
                Circle().strokeBorder(PhoneTone.chevron, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
            case .paused:
                Circle().strokeBorder(PhoneTone.chevron, lineWidth: 2)
                Image(systemName: "pause.fill").font(.system(size: size * 0.36, weight: .bold)).foregroundStyle(PhoneTone.onPaperFaint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// FERB's surface for the sky behind it, as a shape's fill.
public struct SurfaceFill: View {
    var radius: CGFloat
    @Environment(\.ferbSurface) private var surface
    public init(radius: CGFloat) { self.radius = radius }
    public var body: some View { PhoneRadius.shape(radius).fill(surface) }
}

/// PhoneFilesPage: search, a transfer, places, recent, and sending files to the Mac.
public struct FilesPage: View {
    var places: [PlaceRow]
    var recent: [FileRow]
    var transfer: Transfer?
    var insets: PhoneInsets
    var waiting: PhoneTab?
    var onTab: ((PhoneTab) -> Void)?
    var onProfile: (() -> Void)?
    var onSearch: (() -> Void)?
    var onPlace: ((Int) -> Void)?
    var onFile: ((Int) -> Void)?
    var onSend: (() -> Void)?
    /// The app's own transfer cards in place of `transfer`'s (not from the lab).
    var transfers: AnyView?
    /// What shows instead of Places and Recent, such as an open folder (FolderList; not from the lab).
    var content: AnyView?
    /// Shown under Recent when there are no recent files (not from the lab).
    var recentNote: String?

    public init(places: [PlaceRow] = LabSample.places, recent: [FileRow] = LabSample.recent, transfer: Transfer? = LabSample.transfer,
                insets: PhoneInsets = .lab, waiting: PhoneTab? = .tasks, onTab: ((PhoneTab) -> Void)? = nil,
                onProfile: (() -> Void)? = nil, onSearch: (() -> Void)? = nil, onPlace: ((Int) -> Void)? = nil,
                onFile: ((Int) -> Void)? = nil, onSend: (() -> Void)? = nil, transfers: AnyView? = nil, content: AnyView? = nil,
                recentNote: String? = nil) {
        self.places = places
        self.recent = recent
        self.transfer = transfer
        self.insets = insets
        self.waiting = waiting
        self.onTab = onTab
        self.onProfile = onProfile
        self.onSearch = onSearch
        self.onPlace = onPlace
        self.onFile = onFile
        self.onSend = onSend
        self.transfers = transfers
        self.content = content
        self.recentNote = recentNote
    }

    @Environment(\.skyInk) private var ink

    public var body: some View {
        VStack(spacing: 0) {
            TopBar(chosen: .files, waiting: waiting, onTab: onTab, onProfile: onProfile)
            FitOrScroll {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium))
                        Text("Search your Mac").phone(.body, Ink.onDark)
                        Spacer()
                    }
                    .foregroundStyle(Ink.onDark)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)
                    .modifier(OnFerbSurface(radius: 25))
                    .pressable(onSearch)
                    .padding(.top, 10)
                    if let transfers {
                        transfers
                    } else if let transfer {
                        TransferCard(title: transfer.title, fraction: transfer.fraction)
                            .padding(.top, 12)
                    }
                    if let content {
                        content
                    } else {
                        SkyLabel(text: "Places")
                        Card {
                            ForEach(Array(places.enumerated()), id: \.offset) { i, p in
                                if i > 0 { Divide() }
                                CardRow(title: p.title, onClick: onPlace.map { f in { f(i) } }) { RowIcon(symbol: p.symbol) } trailing: { Opens(value: p.count) }
                            }
                        }
                        SkyLabel(text: "Recent")
                        if recent.isEmpty, let recentNote {
                            Text(recentNote).phone(.label, ink.low.opacity(ink.low == .black ? 0.62 : 0.72)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
                        } else {
                            Card {
                                ForEach(Array(recent.enumerated()), id: \.offset) { i, f in
                                    if i > 0 { Divide() }
                                    CardRow(title: f.name, detail: f.detail, onClick: onFile.map { g in { g(i) } }) { FileIcon(name: f.name, width: 26) } trailing: { Opens() }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            Pill(title: "Send files to your Mac", kind: .black, symbol: "arrow.up.doc", onClick: onSend)
                .padding(.horizontal, 16)
                .padding(.bottom, insets.bottom + 8)
        }
    }
}

/// The Mac tab (the redesign's phonemore.mac): the phone, the way between and the Mac as one picture near the top (a dot
/// travelling along the way while connecting; out of reach keeps the Mac, dimmed, with its amber mark); a note on FERB's
/// small dark capsule under it; the cards; then one white card of rows: Terminal, your own relay, FERB's settings, and
/// Stop everything in red (dimmed while the Mac can't be reached; once stopped, said in grey).
public struct MacPage: View {
    var link: LinkKind
    var macName: String
    var ownRelay: String?
    var ownRelayUnset: String
    var settingsDetail: String
    var status: String?
    var note: String?
    var name: String?
    var waiting: PhoneTab?
    var onTab: ((PhoneTab) -> Void)?
    var onProfile: (() -> Void)?
    var onLink: (() -> Void)?
    var onOwnRelay: (() -> Void)?
    var onSettings: (() -> Void)?
    var onStopAll: (() -> Void)?
    /// A card above the rows (FERB may use the Mac's screen until the owner is back, PHN-611; keep it working, APP-980).
    var notice: AnyView?
    /// The Terminal row (HAND-730, PHN-857), first, when the app gives its words.
    var terminal: (title: String, detail: String)?
    var onTerminal: (() -> Void)?
    /// FERB on the Mac is stopped (Stop everything): the row says so in grey, at 55 %, with nothing to press.
    var stopped: (title: String, detail: String?)?
    /// The note is something to act on (amber lamp).
    var noteAttention: Bool
    /// On the shared relay: the first row says so and opens what works there, and why (the lab's macRows).
    var relayRow: (title: String, detail: String)?
    /// The Mac can't be reached: why Stop everything is dimmed.
    var unreachable: String?
    /// Terminal is opening (the phone's prompt and the Mac): the row's spinner in place of its chevron.
    var terminalOpening: Bool

    public init(link: LinkKind = .direct, macName: String = "MacBook Pro", ownRelay: String? = "relay.example.net",
                ownRelayUnset: String = "Not set", settingsDetail: String = "Each change asks for your fingerprint",
                status: String? = nil, note: String? = nil, name: String? = nil, waiting: PhoneTab? = .tasks,
                onTab: ((PhoneTab) -> Void)? = nil, onProfile: (() -> Void)? = nil, onLink: (() -> Void)? = nil,
                onOwnRelay: (() -> Void)? = nil, onSettings: (() -> Void)? = nil, onStopAll: (() -> Void)? = nil,
                notice: AnyView? = nil, terminal: (title: String, detail: String)? = nil, onTerminal: (() -> Void)? = nil,
                stopped: (title: String, detail: String?)? = nil, noteAttention: Bool = false,
                relayRow: (title: String, detail: String)? = nil, unreachable: String? = nil, terminalOpening: Bool = false) {
        self.terminalOpening = terminalOpening
        self.relayRow = relayRow
        self.unreachable = unreachable
        self.link = link
        self.macName = macName
        self.ownRelay = ownRelay
        self.ownRelayUnset = ownRelayUnset
        self.settingsDetail = settingsDetail
        self.status = status
        self.note = note
        self.name = name
        self.waiting = waiting
        self.onTab = onTab
        self.onProfile = onProfile
        self.onLink = onLink
        self.onOwnRelay = onOwnRelay
        self.onSettings = onSettings
        self.onStopAll = onStopAll
        self.notice = notice
        self.terminal = terminal
        self.onTerminal = onTerminal
        self.stopped = stopped
        self.noteAttention = noteAttention
    }

    private var reachable: Bool { link == .direct || link == .relay || link == .ownRelay }

    public var body: some View {
        VStack(spacing: 0) {
            TopBar(chosen: .mac, waiting: waiting, onTab: onTab, onProfile: onProfile)
            // with cards above the rows the picture is the lab's compact one, close under the bar (phonemore.mac.cards)
            Spacer(minLength: notice == nil ? 40 : 6).frame(maxHeight: notice == nil ? 90 : 6)
            LinkPicture(kind: link, macName: macName, status: status, name: name, compact: notice != nil, onClick: onLink)
            // the page's note on FERB's surface under the picture (Files.swift `SkyNote`): the amber dot leads what wants
            // him; nothing to press (phonemore.mac)
            if let note {
                FerbNote(note, attention: noteAttention)
                    .padding(.horizontal, 16).padding(.top, 10)
            }
            Spacer(minLength: 12)
            if let notice { notice }
            Card {
                if let relayRow {
                    CardRow(title: relayRow.title, detail: relayRow.detail, onClick: onLink) { RowIcon(symbol: "cloud") } trailing: { Opens() }
                    Divide()
                }
                // the app's own rows go first (Android's MacPage `more`)
                if let terminal {
                    CardRow(title: terminal.title, detail: terminal.detail, onClick: terminalOpening ? nil : onTerminal) {
                        RowIcon(symbol: "apple.terminal")
                    } trailing: {
                        if terminalOpening { Spin(size: 14, color: PhoneTone.onPaperDim) } else { Opens() }
                    }
                    Divide()
                }
                CardRow(title: "Your own relay", detail: ownRelay ?? ownRelayUnset, onClick: onOwnRelay) { RowIcon(symbol: "server.rack") } trailing: { Opens() }
                Divide()
                CardRow(title: "FERB's settings", detail: settingsDetail, onClick: onSettings) { RowIcon(symbol: "slider.horizontal.3") } trailing: { Opens() }
                Divide()
                if let stopped {
                    // FERB stopped: the row says so in grey, quiet; the stop is lifted on the Mac (phonemore.mac)
                    CardRow(title: stopped.title, detail: stopped.detail) { RowIcon(symbol: "stop.circle") }.opacity(0.55)
                } else {
                    CardRow(title: "Stop everything on the Mac", detail: reachable ? nil : unreachable, danger: true, onClick: reachable ? onStopAll : nil) {
                        RowIcon(symbol: "stop.circle", danger: true)
                    }
                    .opacity(reachable ? 1 : 0.4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
    }
}

/// The lock (the redesign's phone.unlock): the mark (the launch's target), "FERB is locked" and how it opens, on the sky;
/// the white card with Unlock, which says it is at work while the system's prompt is up, and a calm line when the prompt
/// was closed.
public struct UnlockPage: View {
    var insets: PhoneInsets
    /// The phone's own kind, as the lab's iPhone words name it ("Face ID"; "Touch ID", "your passcode" elsewhere).
    var bio: String
    var symbol: String
    var onUnlock: (() -> Void)?
    var phase: ActionPhase
    /// The prompt was closed: a calm line above the button.
    var cancelled: String?
    /// The button's words: the catalog's "Unlock with %@" (terminal_unlock) from the app.
    var unlockTitle: String?

    public init(insets: PhoneInsets = .lab, bio: String = "Face ID", symbol: String = "faceid", onUnlock: (() -> Void)? = nil,
                phase: ActionPhase = .idle, cancelled: String? = nil, unlockTitle: String? = nil) {
        self.unlockTitle = unlockTitle
        self.insets = insets
        self.bio = bio
        self.symbol = symbol
        self.onUnlock = onUnlock
        self.phase = phase
        self.cancelled = cancelled
    }

    public var body: some View {
        GatePage(insets: insets) {
            SkyHero("FERB is locked", line: "It opens with \(bio).", launch: true)
        } card: {
            if let cancelled { PaperLine(cancelled) }
            PhonePill(unlockTitle ?? "Unlock with \(bio)", symbol: symbol, phase: phase, action: onUnlock).accessibilityIdentifier("unlock")
            Text("Nothing in FERB can be read until it is unlocked.").phone(.note, PhoneTone.onPaperDim)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Pairing (the redesign's phone.pair): the link picture on the sky, a light travelling along the way while the phone
/// reaches the Mac (a loader, never an error, PHN-750); the white card with its title, the three steps (or why the phone
/// must pair again, a plain grey line), a problem in red right above the button that tries again, the account's way on,
/// Scan the code (its own progress while reaching), and the three small actions on one baseline.
public struct PairPage: View {
    var insets: PhoneInsets
    var onScan: (() -> Void)?
    var onTypeCode: (() -> Void)?
    var onGetMacApp: (() -> Void)?
    var onHelp: (() -> Void)?
    /// Why the phone must pair again (not an error).
    var reason: String?
    /// What went wrong, in the Mac's or the link's words.
    var problem: String?
    /// The Mac refused this phone's account: the way on under the problem (kb PHN-842).
    var other: AnyView?
    var reaching = false
    var words: PairWords

    public init(insets: PhoneInsets = .lab, onScan: (() -> Void)? = nil, onTypeCode: (() -> Void)? = nil,
                onGetMacApp: (() -> Void)? = nil, onHelp: (() -> Void)? = nil, reason: String? = nil, problem: String? = nil,
                other: AnyView? = nil, reaching: Bool = false, words: PairWords = PairWords()) {
        self.insets = insets
        self.onScan = onScan
        self.onTypeCode = onTypeCode
        self.onGetMacApp = onGetMacApp
        self.onHelp = onHelp
        self.reason = reason
        self.problem = problem
        self.other = other
        self.reaching = reaching
        self.words = words
    }

    public var body: some View {
        GatePage(insets: insets) {
            LinkPicture(kind: reaching ? .reaching : .search).padding(.top, 56)
        } card: {
            Text(reason == nil ? "Use FERB from your phone" : words.again).phone(.heading, .black).accessibilityAddTraits(.isHeader)
            if let reason {
                PaperLine(reason)
            } else if other == nil {
                VStack(alignment: .leading, spacing: 10) {
                    PairStep(1, "On your Mac, open FERB and choose Pair a phone.")
                    PairStep(2, "Scan the code it shows.")
                    PairStep(3, "Check both codes match, then say yes on the Mac.")
                }
            }
            if let problem { PaperLine(problem, .problem) }
            if let other { other }
            PhonePill("Scan the code", symbol: "qrcode.viewfinder", phase: reaching ? .working(words.reaching) : .idle, action: onScan)
            HStack(spacing: 0) {
                PairAction(symbol: "keyboard", title: "Type code", onClick: onTypeCode)
                PairAction(symbol: "laptopcomputer", title: "Get the Mac app", onClick: onGetMacApp)
                PairAction(symbol: "questionmark.circle", title: "Help", onClick: onHelp)
            }
            .padding(.top, -4)
            .padding(.bottom, -8)
            .unavailable(reaching)
        }
    }
}

/// The pairing pages' words that come from the app's catalog.
public struct PairWords: Sendable {
    public var again: String
    public var reaching: String
    public init(again: String = "Pair this phone again", reaching: String = "Reaching your Mac") { self.again = again; self.reaching = reaching }
}

/// The six digits both screens show (the redesign's phone.codes): the link picture stays at the top with its light
/// travelling while it waits; the card says "Now say yes on your Mac" with the amber lamp, the code in its boxes,
/// "Waiting for your Mac" with the spinner after it, and Cancel, which becomes its own progress while the Mac is told.
/// When the Mac says yes the way fills, the Mac's disc turns white with a green tick and the card says "Paired"; when
/// it says no, the card says so in red with Pair again.
public struct CodesPage: View {
    public enum Stage: Sendable { case waiting, matched, refused }
    var code: String
    var insets: PhoneInsets
    var onCancel: (() -> Void)?
    var cancelling: Bool
    var stage: Stage
    var onPairAgain: (() -> Void)?

    public init(code: String = LabSample.code, insets: PhoneInsets = .lab, onCancel: (() -> Void)? = nil, cancelling: Bool = false,
                stage: Stage = .waiting, onPairAgain: (() -> Void)? = nil) {
        self.code = code
        self.insets = insets
        self.onCancel = onCancel
        self.cancelling = cancelling
        self.stage = stage
        self.onPairAgain = onPairAgain
    }

    public var body: some View {
        GatePage(insets: insets) {
            LinkPicture(kind: stage == .waiting ? .reaching : .search,
                        status: stage == .matched ? "Paired" : stage == .refused ? "Not paired yet" : "Waiting for your yes",
                        name: "Your Mac", paired: stage == .matched)
                .padding(.top, 56)
        } card: {
            switch stage {
            case .matched:
                HStack(spacing: 10) {
                    Tick(size: 20, color: Lamp.green)
                    Text("Paired").phone(.heading, .black).accessibilityAddTraits(.isHeader)
                }
                Text("Your phone and your Mac are linked.").phone(.body, PhoneTone.onPaperDim)
                PairingCode(code).opacity(0.45)
            case .refused:
                Text("Not paired").phone(.heading, .black).accessibilityAddTraits(.isHeader)
                PaperLine("Your Mac said no, so this phone wasn’t paired.", .problem)
                PhonePill("Pair again", action: onPairAgain)
            case .waiting:
                HStack(spacing: 10) {
                    LampDot(color: PhoneTone.amber, size: 10)
                    Text("Now say yes on your Mac").phone(.heading, .black).accessibilityAddTraits(.isHeader)
                }
                Text("Your Mac shows this phone’s name and a code. Say yes there only if it is this one:")
                    .phone(.body, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
                PairingCode(code)
                HStack(spacing: 8) {
                    Text("Waiting for your Mac").phone(.note, PhoneTone.onPaperDim)
                    Spin(size: 12, color: PhoneTone.onPaperDim)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                PhonePill("Cancel", look: .grey, phase: cancelling ? .working("Cancelling") : .idle, height: PhoneMetric.hitTarget, action: onCancel)
            }
        }
    }
}

// MARK: Sheets

/// A question slides up over whatever is open and shows the exact thing; Yes asks for Face ID.
public struct QuestionSheet<Exact: View>: View {
    var symbol: String
    var title: String
    var reason: String
    var yes: String
    var no: String
    var count: String?
    /// The line under the exact thing; nil leaves it out (the Mac decides what Yes asks for, kb PHN-470).
    var note: String?
    var insets: PhoneInsets
    var onNo: (() -> Void)?
    var onYes: (() -> Void)?
    var onDismiss: (() -> Void)?
    /// Not from the lab: more answers the Mac offers beyond Yes and No (kb PHN-607), each a grey pill under them.
    var more: [(String, (() -> Void)?)]
    /// Not from the lab: one short line under the further answers (what "until I'm back at my Mac" means, PHN-611).
    var moreNote: String?
    /// Not from the lab: FERB.app's header over the question ("Check before FERB goes on", kb PHN-739).
    var header: String?
    /// Not from the lab: what FERB.app shows under the exact thing (the task's reason, the evidence).
    var below: AnyView?
    /// Not from the lab: FERB.app's line under its buttons (what the 30-minute answer covers).
    var answerNote: String?
    var exact: Exact

    public init(symbol: String, title: String, reason: String, yes: String, no: String = "No", count: String? = nil,
                note: String? = "Yes asks for Face ID.", insets: PhoneInsets = .lab, onNo: (() -> Void)? = nil,
                onYes: (() -> Void)? = nil, onDismiss: (() -> Void)? = nil, more: [(String, (() -> Void)?)] = [],
                moreNote: String? = nil, header: String? = nil, below: AnyView? = nil, answerNote: String? = nil,
                @ViewBuilder exact: () -> Exact) {
        self.header = header
        self.below = below
        self.answerNote = answerNote
        self.symbol = symbol
        self.title = title
        self.reason = reason
        self.yes = yes
        self.no = no
        self.count = count
        self.note = note
        self.insets = insets
        self.onNo = onNo
        self.onYes = onYes
        self.onDismiss = onDismiss
        self.more = more
        self.moreNote = moreNote
        self.exact = exact()
    }

    public var body: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: onDismiss) {
            HStack(alignment: .top, spacing: 14) {
                SheetIcon(symbol: symbol)
                VStack(alignment: .leading, spacing: 4) {
                    if let header { Text(header).phone(.note, Ink.detail) }
                    Text(title).phone(.heading, Ink.black).accessibilityAddTraits(.isHeader)
                    if !reason.isEmpty {
                        Text(reason).phone(.body, Ink.detail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if let count { Text(count).phone(.note, Ink.faint).fixedSize() }
            }
            exact
                .padding(.top, 14)
            if let below { below }
            if let note { BiometricNote(note).padding(.top, 12) }
            // Fixed against the lab: its No and Yes both stretch and Yes has the layout priority, so No is squeezed to
            // nothing (seen in this package's first render). No takes its words' width and Yes the rest, as Android does.
            HStack(spacing: 10) {
                Pill(title: no, kind: .grey, fill: false, onClick: onNo)
                Pill(title: yes, kind: .black, onClick: onYes).frame(maxWidth: .infinity).layoutPriority(1)
            }
            .padding(.top, 18)
            ForEach(Array(more.enumerated()), id: \.offset) { _, option in
                Pill(title: option.0, kind: .grey, onClick: option.1).padding(.top, 10)
            }
            if let moreNote {
                Text(moreNote).phone(.note, Ink.detail).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).padding(.horizontal, 4)
            }
            if let answerNote {
                Text(answerNote).phone(.note, Ink.detail).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10).padding(.horizontal, 4)
            }
        }
    }
}

public extension QuestionSheet where Exact == ExactCommand {
    /// The lab's question: run a command in Terminal.
    init(command: String = LabSample.command, reason: String = LabSample.commandReason, count: String? = "1 of 2",
         insets: PhoneInsets = .lab, onNo: (() -> Void)? = nil, onYes: (() -> Void)? = nil, onDismiss: (() -> Void)? = nil) {
        self.init(symbol: "terminal", title: "Run this in Terminal?", reason: reason, yes: "Yes, run it", count: count,
                  insets: insets, onNo: onNo, onYes: onYes, onDismiss: onDismiss) { ExactCommand(command) }
    }
}

/// A private answer goes straight to the Mac, encrypted, and is not kept on the phone. The sheet sits over the keypad.
public struct SecretSheet: View {
    var title: String
    var detail: String
    var filled: Int
    var length: Int
    var insets: PhoneInsets
    var onKey: ((String) -> Void)?
    var onDismiss: (() -> Void)?
    /// What goes under the private line (the app's Send and Decline); nothing in the lab.
    var actions: AnyView?
    /// Not from the lab: FERB.app's header and the task's reason (kb PHN-739).
    var header: String?
    var below: AnyView?

    public init(title: String = "Sign-in code", detail: String = LabSample.secretDetail, filled: Int = 4, length: Int = 6,
                insets: PhoneInsets = .lab, onKey: ((String) -> Void)? = nil, onDismiss: (() -> Void)? = nil, actions: AnyView? = nil,
                header: String? = nil, below: AnyView? = nil) {
        self.header = header
        self.below = below
        self.title = title
        self.detail = detail
        self.filled = filled
        self.length = length
        self.insets = insets
        self.onKey = onKey
        self.onDismiss = onDismiss
        self.actions = actions
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            Sheet(lift: 4 * 57 + 18 + insets.bottom, bottomInset: insets.bottom, onDismiss: onDismiss) {
                HStack(spacing: 14) {
                    SheetIcon(symbol: "key")
                    VStack(alignment: .leading, spacing: 2) {
                        if let header { Text(header).phone(.note, Ink.detail) }
                        Text(title).phone(.heading, Ink.black).accessibilityAddTraits(.isHeader)
                        if !detail.isEmpty { Text(detail).phone(.body, Ink.detail) }
                    }
                }
                if let below { below }
                SecretCodeBoxes(filled: filled, length: length)
                    .padding(.top, 16)
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                    Text("Private: it goes straight to your Mac and is not kept on this phone.")
                }
                .phone(.note, Ink.detail)
                .padding(.top, 12)
                if let actions { actions }
            }
            SecretKeypad(bottomInset: insets.bottom, onKey: onKey)
        }
    }
}

/// What the relay sheet says: the explanation, what works there (what, how), and the line about full speed.
public struct RelayCopy: Equatable, Sendable {
    public var explanation: String
    public var works: [Work]
    public var fullSpeed: String
    public struct Work: Equatable, Sendable {
        public var what: String
        public var how: String
        public init(_ what: String, _ how: String) { self.what = what; self.how = how }
    }
    public init(explanation: String, works: [Work], fullSpeed: String) {
        self.explanation = explanation
        self.works = works
        self.fullSpeed = fullSpeed
    }
}

/// On the shared relay the line goes through it; the sheet says what works there and how to get everything.
public struct RelaySheet: View {
    var copy: RelayCopy
    var insets: PhoneInsets
    var trying: Bool
    /// The link went direct while the sheet is open (phonemore.sheet.relay's Direct again): it says so with a tick
    /// in these words instead of going on about the relay.
    var direct: String?
    var onClose: (() -> Void)?

    public init(copy: RelayCopy = LabSample.relay, insets: PhoneInsets = .lab, trying: Bool = true, direct: String? = nil,
                onClose: (() -> Void)? = nil) {
        self.copy = copy
        self.insets = insets
        self.trying = trying
        self.direct = direct
        self.onClose = onClose
    }

    public var body: some View {
        if let direct {
            Sheet(bottomInset: insets.bottom, onDismiss: onClose) {
                HStack(spacing: 10) {
                    Tick(size: 18, color: Lamp.green)
                    Text(direct).phone(.body, Ink.black).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 8)
                .transition(.opacity)
            }
            .sensoryFeedback(.success, trigger: direct)
        } else {
            relay
        }
    }

    private var relay: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: onClose) {
            SheetTitle("Through the shared relay", onClose: onClose)
            Text(copy.explanation)
                .phone(.body, Ink.detail).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(Array(copy.works.enumerated()), id: \.offset) { i, w in
                    if i > 0 { Rectangle().fill(Ink.line).frame(height: 1) }
                    works(w.what, w.how)
                }
            }
            .background(Ink.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.top, 14)
            // only while the link really tries for a direct path (on the shared relay; PHN-216)
            if trying {
                HStack(spacing: 8) {
                    Text("Trying for a direct connection").phone(.note, PhoneTone.onPaperDim)
                    Spin(size: 12, color: PhoneTone.onPaperDim)
                }
                .padding(.top, 14)
                .accessibilityElement(children: .combine)
            }
            Text(copy.fullSpeed)
                .phone(.note, Ink.detail).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func works(_ what: String, _ how: String) -> some View {
        HStack {
            Text(what).phone(.body, Ink.black)
            Spacer()
            Text(how).phone(.body, Ink.detail)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// The profile button: this phone's own settings, the lock, staying connected, and forgetting the Mac.
public struct ProfileSheet: View {
    var macName: String
    var pairedSince: String
    var insets: PhoneInsets
    var lockOn: Bool
    var stayConnected: Bool
    var onClose: (() -> Void)?
    var onLock: ((Bool) -> Void)?
    var onStayConnected: ((Bool) -> Void)?
    var onForget: (() -> Void)?
    /// The app's own rows, after Stay connected (each starting with a Divide); nothing in the lab.
    var more: AnyView?
    /// The lock row's title ("Face ID to open"; the phone's own kind elsewhere).
    var lockTitle: String
    /// In place of Stay connected (an iPhone has none, kb PHN-566): a row with its words that opens what it says.
    var instead: (title: String, detail: String, onClick: (() -> Void)?)?
    /// PHN-801: the connection's row, first (its state as the top bar's badge shows it; its sheet on a tap).
    var connection: AnyView?
    /// kb PHN-847: "Lock FERB now", right under the lock switch; nothing in the lab.
    var lockNow: AnyView?

    public init(macName: String = "MacBook Pro", pairedSince: String = "10 November", insets: PhoneInsets = .lab,
                lockOn: Bool = true, stayConnected: Bool = true, onClose: (() -> Void)? = nil, onLock: ((Bool) -> Void)? = nil,
                onStayConnected: ((Bool) -> Void)? = nil, onForget: (() -> Void)? = nil, more: AnyView? = nil,
                lockTitle: String = "Face ID to open", instead: (title: String, detail: String, onClick: (() -> Void)?)? = nil,
                connection: AnyView? = nil, lockNow: AnyView? = nil) {
        self.connection = connection
        self.lockNow = lockNow
        self.lockTitle = lockTitle
        self.instead = instead
        self.macName = macName
        self.pairedSince = pairedSince
        self.insets = insets
        self.lockOn = lockOn
        self.stayConnected = stayConnected
        self.onClose = onClose
        self.onLock = onLock
        self.onStayConnected = onStayConnected
        self.onForget = onForget
        self.more = more
    }

    public var body: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: onClose) {
            SheetTitle("This phone", onClose: onClose)
            VStack(spacing: 0) {
                if let connection {
                    connection
                    Divide()
                }
                CardRow(title: lockTitle, detail: "Every time FERB opens") { RowIcon(symbol: "lock") } trailing: {
                    PhoneSwitch(on: lockOn, onChange: onLock, label: lockTitle)
                }
                if let lockNow {
                    Divide()
                    lockNow
                }
                Divide()
                if let instead {
                    CardRow(title: instead.title, detail: instead.detail, onClick: instead.onClick) { RowIcon(symbol: "bell") } trailing: { Opens() }
                } else {
                    CardRow(title: "Stay connected", detail: "Questions arrive while the app is closed") { RowIcon(symbol: "bell") } trailing: {
                        PhoneSwitch(on: stayConnected, onChange: onStayConnected, label: "Stay connected")
                    }
                }
                if let more { more }
                Divide()
                CardRow(title: "Paired with \(macName)", detail: "Since \(pairedSince)") { RowIcon(symbol: "laptopcomputer") }
                Divide()
                CardRow(title: "Forget this Mac", danger: true, onClick: onForget) { RowIcon(symbol: "link", danger: true) }
            }
            .padding(.horizontal, -14)
            .padding(.top, 8)
        }
    }
}
