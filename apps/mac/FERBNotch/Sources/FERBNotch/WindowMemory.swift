import AppKit
import Combine
import SwiftUI
import NotchCore
import FerbKit

/// Memory (the redesign's re.window.memory and window.memory.import, T-1369): what FERB keeps, as the owner's own
/// sentence with the kept part marked when FERB sends it (else FERB's words), one row each with one verb, Change, which
/// opens the row in place with every control a memory has (its words, edited in place, Always on, where it applies,
/// Not right, Forget…; APP-1192: no "Correct in chat…"); what came in from another assistant, to tick; what it noticed
/// along the way (its notices, with the outside words they rest on as quotes); and bringing in what other assistants
/// know. Not right is put back with Undo (`memory.restore`); Forget deletes for good (MEM-2), so it asks first with the
/// daemon's own list of what goes.
struct MemoryBoard: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var review: MemoryReviewModel
    /// The memory open for Change, and the one whose project is being named.
    @State private var opened: String?
    @State private var scoping: String?
    @State private var asking: PlaceConfirmation?
    /// What just happened to a memory, said where it was: put aside (Not right, with Undo) or forgotten.
    @State private var results: [String: MemoryResult]
    @State private var starting: Bool
    @State private var menuHovered = false

    struct MemoryResult: Equatable {
        enum Kind: Equatable { case notRight, forgotten }
        let kind: Kind
        let item: MemoryRow
        /// Where it stood in the list.
        let index: Int
    }

    /// A row of the list: a memory, or what just happened to one.
    private enum Line: Identifiable {
        case memory(MemoryRow)
        case result(MemoryResult)
        /// An older offer an imported line carries, asked about once (MEM-444), as its own row.
        case offer(MemoryRow, ImportedLine)
        var id: String {
            switch self {
            case .memory(let item): return item.id
            case .result(let result): return "result " + result.item.id
            case .offer(let item, _): return "offer " + item.id
            }
        }
    }

    init(store: FERBWindowStore, opened: String? = nil, scoping: String? = nil,
         results: [String: MemoryResult] = [:], asking: PlaceConfirmation? = nil, starting: Bool = false) {
        self.store = store
        self.review = store.memoryReview
        _opened = State(initialValue: opened)
        _scoping = State(initialValue: scoping)
        _results = State(initialValue: results)
        _asking = State(initialValue: asking)
        _starting = State(initialValue: starting)
    }

    private var loading: Bool { store.answeredAt[.memory] == nil && store.activeMemory.isEmpty && store.problem == nil }

    /// What is always on first, in the core profile's order, then everything else.
    private var ordered: [MemoryRow] {
        let order = store.coreProfile.sections.flatMap(\.ids)
        let always = order.compactMap { id in store.activeMemory.first { $0.id == id } }
        let alwaysIDs = Set(always.map(\.id))
        return always + store.activeMemory.filter { !alwaysIDs.contains($0.id) }
    }

    private var lines: [Line] {
        var out: [Line] = ordered.flatMap { item -> [Line] in
            guard let imported = store.importedLines[item.id], !imported.offer.isEmpty, imported.offerAnswer.isEmpty else {
                return [.memory(item)]
            }
            return [.memory(item), .offer(item, imported)]
        }
        for result in results.values.sorted(by: { $0.index < $1.index }) where !store.activeMemory.contains(where: { $0.id == result.item.id }) {
            out.insert(.result(result), at: min(result.index, out.count))
        }
        return out
    }

    var body: some View {
        PlacePage("Memory", "What FERB keeps from what you say, marked in your own words. Yours to change.") {
            VStack(alignment: .leading, spacing: Space.xl) {
                WindowNotes(store: store)
                if let live = store.importLive { liveImport(live) }
                if loading {
                    loadingList
                } else {
                    if review.review.count > 0 { broughtIn }
                    if let source = store.memoryFilter { filter(source) }
                    if lines.isEmpty && store.notices.isEmpty && review.review.count == 0 {
                        empty
                    } else if !lines.isEmpty {
                        memories
                    }
                    if !store.notices.isEmpty { noticed }
                }
                // MEM-478: paused by the owner: no switches or import controls (what came in stays above)
                if !store.importPaused { importSection }
            }
            .animation(Motion.move, value: lines.map(\.id))
        }
        .overlay { PlaceConfirmLayer(asking: $asking) }
        .task { await review.load() }
        .onChange(of: review.review) { _, _ in Task { await store.loadMemory() } }
    }

    // MARK: What FERB keeps

    private var memories: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead(store.memoryFilter.map { "From " + Self.sourceName($0) } ?? "In your words") {
                if store.memoryFilter == nil { profileLine }
            }
            PlaceLedger {
                ForEach(lines) { line in
                    switch line {
                    case .memory(let item):
                        MemoryItemRow(item: item, imported: store.importedLines[item.id], opened: opened == item.id,
                                      store: store, scoping: scoping == item.id, offerApart: true,
                                      toggle: { withAnimation(Motion.move) { opened = opened == item.id ? nil : item.id } },
                                      notRight: { notRight(item) }, forget: { forget(item) })
                    case .result(let result):
                        resultRow(result)
                    case .offer(let item, let imported):
                        offerRow(item, imported)
                    }
                }
            }
        }
    }

    /// The core profile's line (always in FERB's prompts): how many are always on and how much of its room they use.
    @ViewBuilder private var profileLine: some View {
        let always = store.coreProfile.sections.flatMap(\.ids).count
        if store.coreProfile.budgetTokens > 0 {
            Text("\(always) always on · Core profile · \(store.coreProfile.usedTokens) of \(store.coreProfile.budgetTokens) tokens")
                .ink(.caption, .faint).monospacedDigit()
        }
    }

    /// An older offer, asked about once (re.window.memory, An older offer): what was offered, where it applies and when,
    /// "Is this still on?" in amber, and the three answers (MEM-444).
    private func offerRow(_ item: MemoryRow, _ line: ImportedLine) -> some View {
        VStack(alignment: .leading, spacing: Space.xs + 2) {
            Text(line.offer).ink(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Text([line.whereLine, line.saidAt.map { "From a chat on " + Self.day($0) }].compactMap { $0 }.joined(separator: " · "))
                .ink(.caption, .faint)
            Text("Is this still on?").ink(.note, color: Lamp.amber)
            HStack(spacing: Space.s) {
                Button("Still on") { Task { await store.answerOffer(item, "open") } }.buttonStyle(.ferb(.regular, compact: true))
                Button("Done") { Task { await store.answerOffer(item, "done") } }.buttonStyle(.ferb(.regular, compact: true))
                Button("No thanks") { Task { await store.answerOffer(item, "not interested") } }
                    .buttonStyle(.ferb(.quiet, compact: true))
            }
        }
        .padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A day as the page says it: "1 December".
    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide)) }

    /// When, as a memory's line says it: "today", "yesterday", "on Friday" within the week, else "on 27 November".
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: before) {
            return "yesterday"
        }
        let weekAgo = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
        return "on " + (date >= weekAgo ? date.formatted(.dateTime.weekday(.wide)) : day(date))
    }

    /// Where he said it (re.window.memory): "Said in a chat on 27 November".
    static func saidLine(_ said: SaidSentence) -> String {
        said.at.map { "Said in a chat " + when($0) } ?? "Said in a chat"
    }

    /// The last request that had it in hand: "Used today, for Table for four" (re.window.memory's "Used …").
    static func usedLine(_ used: MemoryUse) -> String {
        let at = used.at.map { " " + when($0) } ?? ""
        return "Used" + at + (used.name.isEmpty ? "" : (at.isEmpty ? " for " : ", for ") + used.name)
    }

    /// A source's name ("ChatGPT") from its key.
    static func sourceName(_ source: String) -> String {
        // "ChatGPT (data export)…" → "ChatGPT", as the lab's headings say it
        (MemoryImportSource(rawValue: source)?.title ?? source).replacingOccurrences(of: "…", with: "")
            .components(separatedBy: " (").first ?? source
    }

    @ViewBuilder private func resultRow(_ result: MemoryResult) -> some View {
        switch result.kind {
        case .notRight:
            HStack(spacing: Space.s) {
                Text("FERB stopped using “\(Self.quoted(result.item.content))”. Its history is kept.")
                    .ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.s)
                Button("Undo") {
                    Task { if await store.restore(result.item) { results[result.item.id] = nil } }
                }
                .buttonStyle(.ferb(.regular, compact: true))
            }
            .padding(.vertical, Space.m)
            .transition(.arrive)
        case .forgotten:
            HStack(spacing: Space.s) {
                Tick(size: 10, color: Lamp.green)
                Text("Forgotten. FERB deleted it and won’t learn it again.").ink(.note, .dim)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.s)
            }
            .padding(.vertical, Space.m)
            .transition(.arrive)
        }
    }

    private func position(_ item: MemoryRow) -> Int { ordered.firstIndex { $0.id == item.id } ?? 0 }

    /// A memory's words inside a sentence's quotes, without their own last full stop.
    static func quoted(_ words: String) -> String {
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
    }

    /// Not right: FERB stops using it and keeps its history (`memory.retract`), so the row says so with Undo.
    private func notRight(_ item: MemoryRow) {
        let index = position(item)
        Task {
            await store.retract(item)
            guard store.problem == nil else { return }
            withAnimation(Motion.move) {
                results[item.id] = MemoryResult(kind: .notRight, item: item, index: index)
                if opened == item.id { opened = nil }
            }
        }
    }

    /// Forget deletes it for good (MEM-2): first the daemon's own list of what goes, for the owner's Yes.
    private func forget(_ item: MemoryRow) {
        let index = position(item)
        Task {
            guard let list = await store.forgetPreview(item) else { return }
            asking = PlaceConfirmation(title: "Forget this for good?",
                                       message: (list.isEmpty ? "FERB deletes this memory." : "FERB deletes: " + list.joined(separator: "; ") + ".")
                                           + " It won’t learn it again. Your own message stays.",
                                       act: "Forget") {
                await store.forget(item)
                guard store.problem == nil else { return }
                withAnimation(Motion.move) {
                    results[item.id] = MemoryResult(kind: .forgotten, item: item, index: index)
                    if opened == item.id { opened = nil }
                }
            }
        }
    }

    // MARK: To check, and one source's lines

    /// What came in from another assistant, waiting to be ticked (re.window.memory, Brought in from ChatGPT; MEM-460):
    /// the review's lines as ticks in his blue, then FERB's own Keep and Leave answers for all of them, and the way to
    /// show only what came from there. Answered here, it reloads the page.
    private var broughtIn: some View {
        let source = review.review.source
        return VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead(source.map { "Brought in from " + Self.sourceName($0) } ?? "To check") {
                Text("Tick what’s right").ink(.caption, .faint)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(review.review.parts.flatMap { $0.groups.flatMap(\.items) }) { item in
                    TickItemRow(model: review, item: item)
                }
                HStack(spacing: Space.s) {
                    if let keep = review.approveLabel {
                        ActionButton(keep, phase: review.sendingAll ? .working(keep) : .idle, rank: .primary, compact: true) {
                            Task { await review.answerAll(approve: true) }
                        }
                    }
                    if review.review.all.count > 1 {
                        // the Memory page's own words for leaving them all out (the lab; FERB sends the chat's "Keep
                        // none": e1 8)
                        let leave = review.review.all[1]
                        Button(leave.answer == "decline" ? "Leave all out" : leave.label) {
                            Task { await review.answerAll(approve: false) }
                        }
                            .buttonStyle(.ferb(.quiet, compact: true))
                            .disabled(review.sendingAll)
                    }
                    Spacer(minLength: 0)
                    if let source, store.memoryFilter == nil {
                        Button("Show only these") {
                            store.memoryFilter = source
                            Task { await store.loadMemory() }
                        }
                        .buttonStyle(.ferb(.quiet, compact: true))
                    }
                }
                .padding(.top, Space.xs)
                if let problem = review.problem {
                    Text(problem).ink(.caption, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Space.s)
            .background(Tone.fill1, in: Radius.shape(Radius.group))
        }
        .transition(.arrive)
    }

    /// Empty (re.window.memory): what will gather here, and the mark as the chat shows it.
    private var empty: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("FERB hasn’t kept anything yet.").ink(.title)
                Text("When you tell FERB how you like things, it marks the words it keeps right in your message, and they gather here with where you said them. You can change or forget any of them.")
                    .ink(.body, .dim).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Text("In the chat it looks like this").ink(.caption, .faint).padding(.leading, Space.xs)
                VStack(alignment: .leading, spacing: Space.m) {
                    KeptBubble("Good, but ", kept: "keep morning briefs short, with decisions first.")
                        .allowsHitTesting(false)                       // a picture of the mark, not a message
                }
                .padding(Space.l)
                .frame(width: 460)
                .background(Tone.fill0, in: Radius.shape(Radius.surface))
            }
        }
    }

    /// Only what came from one source (an import notice's page card), with the way back to everything.
    private func filter(_ source: String) -> some View {
        let name = Self.sourceName(source)
        return HStack(spacing: Space.s) {
            Text("Showing what FERB imported from \(name)").ink(.note, .dim)
            Spacer(minLength: Space.s)
            Button("Show everything") {
                store.memoryFilter = nil
                Task { await store.loadMemory() }
            }
            .buttonStyle(.ferb(.regular, compact: true))
        }
        .padding(.horizontal, Space.m)
        .frame(height: Metric.control + 12)
        .background(Tone.fill1, in: Radius.shape(Radius.group))
    }

    // MARK: Noticed along the way

    /// What FERB noticed rather than was told (its notices): in FERB's words, with the outside words it rests on as
    /// quotes and where they came from (MP2: what FERB read is data, shown as a quote), and when.
    private var noticed: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("Noticed along the way")
            PlaceLedger {
                ForEach(store.notices) { notice in
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(notice.text).ink(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        ForEach(Array(notice.quotes.enumerated()), id: \.offset) { _, quote in
                            Text("“\(quote.text)”").font(Ink.note.font).italic().foregroundStyle(Tone.textDim)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                .accessibilityLabel("Quote from \(quote.origin): \(quote.text)")
                        }
                        if let source = Self.noticedLine(notice) { Text(source).ink(.caption, .faint) }
                    }
                    .padding(.vertical, Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// Where and when FERB noticed it, in one line (re.window.memory): "Noticed in Sam’s email on Wednesday".
    static func noticedLine(_ notice: NoticeRow, now: Date = Date(), calendar: Calendar = .current) -> String? {
        let origin = notice.quotes.map(\.origin).first { !$0.isEmpty }
        let when = notice.at.map { at -> String in
            if calendar.isDate(at, inSameDayAs: now) { return "today" }
            if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(at, inSameDayAs: before) {
                return "yesterday"
            }
            let weekAgo = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
            return at >= weekAgo ? at.formatted(.dateTime.weekday(.wide)) : day(at)
        }
        switch (origin, when) {
        case let (origin?, when?): return "Noticed in \(origin) " + (["today", "yesterday"].contains(when) ? when : "on " + when)
        case let (origin?, nil): return "Noticed in \(origin)"
        case let (nil, when?): return "Noticed " + (["today", "yesterday"].contains(when) ? when : "on " + when)
        default: return nil
        }
    }

    // MARK: Bringing in what other assistants know (MEM-455..459)

    private var running: Bool { store.importStatus?.running ?? false }
    /// Both switches off (window.memory.import, Switched off): nothing more is read, so nothing is offered to read.
    private var switchedOff: Bool {
        store.settingsKnown && MemoryImportSwitch.allCases.allSatisfy { store.settings.has($0.setting) && !store.settings.bool($0.setting) }
    }

    /// MEM-456: the import going on now, at the top of the page, as the chat shows it.
    private func liveImport(_ live: MemoryImportCard) -> some View {
        MemoryImportLiveCard(card: live, cancel: running ? { Task { await store.cancelImport() } } : nil)
            .transition(.arrive)
    }

    /// The two switches (the same as Settings', MEM-459), Import from…, Bring in what's new (MEM-466), the estimate
    /// before anything is sent, and each source's last run.
    private var importSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("Bring in what other assistants know")
            Divided {
                ForEach(MemoryImportSwitch.allCases) { which in
                    HStack(alignment: .center, spacing: Space.m) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(which.title).ink(.body)
                            Text(which.detail).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Space.m)
                        if store.settingsKnown && store.settings.has(which.setting) {
                            HStack(spacing: Space.s) {
                                // window.memory.import (Switched off): the answer beside the switch just turned off
                                SavedNote(shown: store.importSwitchTurned == which && !store.settings.bool(which.setting),
                                          words: "Off. Nothing more is read")
                                FerbSwitch(which.title, isOn: store.importSwitch(which))
                            }
                        } else {
                            RowValue("Unknown")                              // APP-884: FERB didn't say
                        }
                    }
                    .padding(.vertical, Space.s + 2)
                }
                HStack(spacing: Space.s) {
                    // APP-796: a menu of FERB's window, one of the Space rule's paths (AppWindowPresentation.paths)
                    Menu(content: {
                        ForEach(MemoryImportSource.allCases.filter(\.needsFile)) { source in
                            Button(source.title) { Task { await choose(source) } }
                        }
                        Divider()
                        ForEach(MemoryImportSource.allCases.filter { !$0.needsFile }) { source in
                            Button(source.title) { Task { await choose(source) } }
                        }
                    }, label: {
                        // the lab's MenuButton (window.parts): fill1 at rest, fill3 under the pointer, an 8-pt chevron
                        HStack(spacing: 6) {
                            Text("Import from…").font(Ink.label.font).foregroundStyle(Tone.text)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                        }
                        .padding(.horizontal, Space.m)
                        .frame(minHeight: Metric.control)
                        .background(menuHovered ? Tone.fill3 : Tone.fill1, in: Radius.shape(Radius.control))
                    })
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .onHover { menuHovered = $0 }
                    .pointingHand()
                    .animation(Motion.hover, value: menuHovered)
                    .disabled(running || switchedOff)
                    // MEM-466: his coding sessions are read again only when he asks
                    Button(MemoryImportSwitch.bringInWhatsNew) { Task { await store.bringInWhatsNew() } }
                        .buttonStyle(.ferb(.regular))
                        .disabled(running || switchedOff)
                    Spacer(minLength: Space.s)
                    if running, let status = store.importStatus { LiveLine(status.line).transition(.swap) }
                }
                .padding(.vertical, 10)
                if let estimate = store.importEstimate {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text(estimate.line).ink(.note, .dim).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: Space.s) {
                            Spacer(minLength: 0)
                            if !starting { Button("Cancel") { store.importEstimate = nil }.buttonStyle(.ferb(.quiet)) }
                            ActionButton("Start import", phase: starting ? .working("Starting") : .idle, rank: .primary) {
                                starting = true
                                Task {
                                    await store.startImport()
                                    starting = false
                                }
                            }
                        }
                    }
                    .padding(.vertical, 10)
                    .transition(.arrive)
                }
                // MEM-456: each source's last import, in plain words, while nothing is being read or weighed (the one
                // going on now is the card at the top)
                if !store.importRuns.isEmpty && !running && store.importEstimate == nil && store.importLive == nil {
                    VStack(alignment: .leading, spacing: Space.s) {
                        ForEach(store.importRuns) { run in
                            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                                Text(run.name).ink(.caption, weight: .semibold, .dim).frame(width: 84, alignment: .leading)
                                Text(run.line).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.group))
            if let said = store.importSwitchSaid, let turned = store.importSwitchTurned, store.settings.bool(turned.setting) {
                Text(said).ink(.note, .dim).fixedSize(horizontal: false, vertical: true).padding(.leading, Space.xs)
            }
        }
        .animation(Motion.move, value: store.importEstimate)
        .task {
            await store.loadSettings()
            await store.loadImportStatus()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if running || store.importLive != nil { await store.loadImportStatus() }
            }
        }
    }

    /// An export needs its file or unzipped folder; what's on this Mac is read where it lives. The estimate comes first.
    private func choose(_ source: MemoryImportSource) async {
        guard source.needsFile else { await store.estimateImport(source); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose the \(source.title.replacingOccurrences(of: "…", with: "")) file or its unzipped folder"
        guard AppWindowPresentation.runModal(panel) == .OK, let url = panel.url else { return }
        await store.estimateImport(source, path: url.path)
    }

    // MARK: Loading

    private var loadingList: some View {
        PlaceLoadingShelf(title: 110) {
            ForEach(0..<4, id: \.self) { index in
                VStack(alignment: .leading, spacing: Space.s) {
                    Skeleton(width: [420, 360, 400, 300][index], height: 12)
                    Skeleton(width: [220, 200, 240, 180][index], height: 9)
                }
                .padding(.vertical, Space.m)
            }
        }
    }
}

/// One memory (re.window.memory): his own sentence with the kept part marked under a thin bar of his blue when FERB
/// sends it (else FERB's words for what it keeps), then Always on when it is, where he said it and where FERB last
/// used it (an imported line: where it applies and when it came in), and one verb, Change. Changed, the row opens in
/// place: the words to correct (`memory.edit`, saved as the owner's), the sentence it came from, Always on, where it
/// applies (Everywhere or Only in a project…, MEM-443), Not right and Forget….
struct MemoryItemRow: View {
    let item: MemoryRow
    let imported: ImportedLine?
    let opened: Bool
    @ObservedObject var store: FERBWindowStore
    /// The list draws an imported line's open offer as its own row (re.window.memory, An older offer).
    var offerApart = false
    let toggle: () -> Void
    let notRight: () -> Void
    let forget: () -> Void
    @State private var draft = ""
    @State private var saving = false
    @State private var scoping: Bool
    @State private var project: String
    @FocusState private var typing: Bool

    init(item: MemoryRow, imported: ImportedLine?, opened: Bool, store: FERBWindowStore, scoping: Bool = false,
         offerApart: Bool = false, toggle: @escaping () -> Void, notRight: @escaping () -> Void,
         forget: @escaping () -> Void) {
        self.item = item
        self.imported = imported
        self.opened = opened
        self.store = store
        self.offerApart = offerApart
        self.toggle = toggle
        self.notRight = notRight
        self.forget = forget
        _scoping = State(initialValue: scoping)
        _project = State(initialValue: scoping ? imported?.scope ?? "" : "")
        _draft = State(initialValue: item.content)
    }

    var body: some View {
        if opened { change } else { resting }
    }

    /// Where it came from: where he said it; an imported line's place and when it came in; else FERB's label and what
    /// it is about.
    private var origin: String {
        if let said = item.said { return MemoryBoard.saidLine(said) }
        if let imported {
            return [imported.whereLine, imported.broughtAt.map { "Brought in on " + MemoryBoard.day($0) }]
                .compactMap { $0 }.joined(separator: " · ")
        }
        return [item.label, item.about].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var resting: some View {
        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs + 2) {
                if let said = item.said, !said.kept.isEmpty {
                    KeptLine(said.before, kept: said.kept, said.after).textSelection(.enabled)
                } else {
                    Text(item.content).ink(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                HStack(spacing: 6) {
                    if item.inProfile {
                        Text("Always on").ink(.caption, weight: .medium, .dim)
                        if !origin.isEmpty { Text("·").ink(.caption, .faint) }
                    }
                    if !origin.isEmpty { Text(origin).ink(.caption, .faint) }
                    if let used = item.used {
                        Text("·").ink(.caption, .faint)
                        Text(MemoryBoard.usedLine(used)).ink(.caption, .dim)
                    }
                }
                .padding(.leading, item.said?.kept.isEmpty == false ? Space.m + 2 : 0)
                if !offerApart, let imported, !imported.offerLine.isEmpty { offer(imported) }
            }
            Spacer(minLength: Space.s)
            Button("Change") { toggle() }.buttonStyle(.ferb(.quiet, compact: true))
        }
        .padding(.vertical, Space.m)
    }

    /// What an imported line offers, with the owner's three answers (MEM-444).
    private func offer(_ line: ImportedLine) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(line.offerLine).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s) {
                Button("Still on") { Task { await store.answerOffer(item, "open") } }.buttonStyle(.ferb(.regular, compact: true))
                Button("Done") { Task { await store.answerOffer(item, "done") } }.buttonStyle(.ferb(.regular, compact: true))
                Button("No thanks") { Task { await store.answerOffer(item, "not interested") } }
                    .buttonStyle(.ferb(.quiet, compact: true))
            }
        }
        .padding(.top, 2)
    }

    // MARK: Changing it

    private var change: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("What FERB keeps").ink(.caption, .faint)
            TextField("", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Ink.body.font)
                .foregroundStyle(Tone.text)
                .focused($typing)
                .padding(.horizontal, Space.s)
                .padding(.vertical, 6)
                .frame(minHeight: Metric.control + 4)
                .background(typing ? Tone.fill2 : Tone.fill1, in: Radius.shape(Radius.control))
                .overlay(Radius.shape(Radius.control).strokeBorder(Lamp.blue.opacity(typing ? 0.7 : 0), lineWidth: 1.5))
                .animation(Motion.hover, value: typing)
                .accessibilityLabel("What FERB keeps")
            if let said = item.said {
                // re.window.memory: the sentence it came from, and when
                Text("From “\(said.sentence.trimmingCharacters(in: .whitespaces))”" + (said.at.map { " on " + MemoryBoard.day($0) } ?? ""))
                    .ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
            } else if !origin.isEmpty {
                Text(origin).ink(.caption, .faint)
            }
            HStack(spacing: Space.l) {
                // MEM-489: an imported line is never always on, so it offers no Always on
                if item.offersAlwaysOn {
                    HStack(spacing: Space.s) {
                        Text("Always on").ink(.note, .dim)
                        FerbSwitch("Always on", isOn: Binding(get: { item.inProfile },
                                                              set: { on in Task { await store.setInProfile(item, on) } }))
                    }
                }
                if let scope = imported?.scope {
                    HStack(spacing: Space.s) {
                        Text("Applies").ink(.note, .dim)
                        Menu(content: {
                            Button("Everywhere") { Task { await store.setScope(item, "general") } }
                            Button("Only in a project…") {
                                project = scope
                                withAnimation(Motion.move) { scoping = true }
                            }
                        }, label: {
                            HStack(spacing: 6) {
                                Text(scoping ? "Only in a project…" : (scope.isEmpty ? "Everywhere" : "Only in the project “\(scope)”"))
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.text).lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Tone.textFaint)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: Metric.control - 2)
                            .background(Tone.fill2, in: Radius.shape(Radius.control))
                        })
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .fixedSize()
                        .pointingHand()
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, Space.xs)
            if scoping {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.s) {
                        FerbKit.FerbField("Project name", text: $project).frame(width: 220)
                        Button("Save") {
                            let name = project.trimmingCharacters(in: .whitespacesAndNewlines)
                            Task {
                                if !name.isEmpty { await store.setScope(item, name) }
                                withAnimation(Motion.move) { scoping = false }
                            }
                        }
                        .buttonStyle(.ferb(.regular, compact: true))
                        .disabled(project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Cancel") { withAnimation(Motion.move) { scoping = false } }
                            .buttonStyle(.ferb(.quiet, compact: true))
                    }
                    Text("FERB will use this only when you’re working on that project.").ink(.caption, .faint)
                }
                .transition(.arrive)
            }
            HStack(spacing: Space.s) {
                ActionButton("Save", phase: saving ? .working("Saving…") : .idle, rank: .primary, compact: true) { save() }
                    .disabled(!changed || saving)
                Button("Cancel") { toggle() }.buttonStyle(.ferb(.quiet, compact: true))
                Spacer(minLength: 0)
                Button("Not right") { notRight() }.buttonStyle(.ferb(.regular, compact: true))
                Button("Forget…") { forget() }.buttonStyle(.ferb(.destructive, compact: true))
            }
            .padding(.top, Space.xs)
        }
        .padding(.vertical, Space.m)
        .onAppear { draft = item.content }
        .transition(.arrive)
    }

    private var changed: Bool {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !words.isEmpty && words != item.content
    }

    private func save() {
        saving = true
        Task {
            let done = await store.edit(item, to: draft)
            saving = false
            if done { toggle() }
        }
    }
}

/// The import going on now on the Memory page (window.memory.import, Running): FERB's title with Cancel import at its
/// right, then each source: its name with a tick once it is read and what it learned at the right, its live line with
/// the spinner while it reads, the bar with "33 of 40", and a gap in amber.
struct MemoryImportLiveCard: View {
    let card: MemoryImportCard
    var cancel: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.textFaint)
                    .accessibilityHidden(true)
                Text(card.title).ink(.caption, .dim).lineLimit(2)
                Spacer()
                if let cancel { Button("Cancel import", action: cancel).buttonStyle(.ferb(.quiet, compact: true)) }
            }
            .padding(.bottom, Space.s)
            Divided {
                ForEach(card.rows) { row in source(row) }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.m)
        .padding(.bottom, Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.fill2, in: Radius.shape(Radius.surface))
        .accessibilityElement(children: .contain)
    }

    private func source(_ row: MemoryImportCard.Row) -> some View {
        let finished = row.total > 0 && row.done >= row.total
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if !row.name.isEmpty { Text(row.name).ink(.strong) }
                if finished { Tick(size: 10, color: Lamp.green) }
                Spacer()
                if !row.foundLine.isEmpty {
                    Text(row.foundLine).ink(.caption, .dim).monospacedDigit().contentTransition(.numericText())
                }
            }
            if finished { Text(row.line).ink(.note, .dim) } else { LiveLine(row.line) }
            if let fraction = row.fraction {
                HStack(spacing: Space.s) {
                    ProgressBar(fraction, tint: finished ? Tone.textDim : Tone.text)
                    Text(row.count).ink(.caption, .dim).monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.line)
                .accessibilityValue(row.count)
            }
            if !row.detail.isEmpty {
                Text(row.detail).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
            }
            if !row.note.isEmpty {
                Text(row.note).ink(.caption, color: Lamp.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Space.s + 2)
    }
}

/// Something the owner said, with the part FERB keeps marked in it (the lab's KeptLine, re.window.memory): his blue as
/// a thin bar (these are his words), the rest of the sentence quiet, the kept part bright under the mark KeptText draws.
struct KeptLine: View {
    let before: String
    let kept: String
    let after: String

    init(_ before: String, kept: String, _ after: String = "") {
        self.before = before
        self.kept = kept
        self.after = after
    }

    var body: some View {
        var mark = AttributedString(kept)
        mark.backgroundColor = .white.opacity(0.26)
        mark.foregroundColor = Tone.text
        var quiet1 = AttributedString(before)
        quiet1.foregroundColor = Tone.textFaint
        var quiet2 = AttributedString(after)
        quiet2.foregroundColor = Tone.textFaint
        return Text(quiet1 + mark + quiet2)
            .font(Ink.body.font)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Space.m)
            .overlay(alignment: .leading) { Capsule().fill(Lamp.blue).frame(width: 2) }
    }
}

/// One line of what came in, to tick (the lab's TickItem): the whole row is the target, the circle fills in his blue
/// when ticked.
struct TickItemRow: View {
    @ObservedObject var model: MemoryReviewModel
    let item: MemoryReview.Item

    var body: some View {
        let ticked = model.isTicked(item.id)
        Hoverable(radius: Radius.inner, rest: ticked ? Tone.fill1 : Tone.fill0, action: { model.toggle(item.id) }) { _ in
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                ZStack {
                    Circle().strokeBorder(Tone.textFaint, lineWidth: 1.3).opacity(ticked ? 0 : 1)
                    Circle().fill(Lamp.blue).opacity(ticked ? 1 : 0)
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white).opacity(ticked ? 1 : 0)
                }
                .frame(width: 15, height: 15)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text).ink(.body, ticked ? .primary : .dim).fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    if !item.note.isEmpty { Text(item.note).ink(.caption, .faint) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s + 2)
            .padding(.vertical, Space.s)
        }
        .disabled(model.sendingAll)
        .animation(Motion.hover, value: ticked)
        .accessibilityLabel(Text(item.text))
        .accessibilityValue(Text(ticked ? "Ticked" : "Not ticked"))
        .accessibilityAddTraits(ticked ? .isSelected : [])
    }
}
