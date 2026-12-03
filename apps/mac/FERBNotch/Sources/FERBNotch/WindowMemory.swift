import AppKit
import Combine
import SwiftUI
import NotchCore
import FerbKit

/// Memory (the redesign's re.window.memory and window.memory.import, T-1369): what FERB keeps about the owner, one row
/// each with one verb, Change, which opens the row in place with every control a memory has (its words to correct,
/// Always on, where it applies, Correct in chat…, Not right, Forget…); what FERB wants checked; what it noticed along
/// the way (its notices, with the outside words they rest on as quotes); and bringing in what other assistants know.
/// Not right is put back with Undo (`memory.restore`); Forget deletes for good (MEM-2), so it asks first with the
/// daemon's own list of what goes. The lab's marks on the owner's words and "Used on …" need records FERB doesn't keep
/// yet (not in Bundle 1): each row is FERB's words for what it keeps, as today.
struct MemoryBoard: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var review: MemoryReviewModel
    var correctMemory: ((String) -> Void)?
    /// The memory open for Change, and the one whose project is being named.
    @State private var opened: String?
    @State private var scoping: String?
    @State private var asking: PlaceConfirmation?
    /// What just happened to a memory, said where it was: put aside (Not right, with Undo) or forgotten.
    @State private var results: [String: MemoryResult]
    @State private var starting: Bool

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
        var id: String {
            switch self {
            case .memory(let item): return item.id
            case .result(let result): return "result " + result.item.id
            }
        }
    }

    init(store: FERBWindowStore, correctMemory: ((String) -> Void)? = nil, opened: String? = nil, scoping: String? = nil,
         results: [String: MemoryResult] = [:], asking: PlaceConfirmation? = nil, starting: Bool = false) {
        self.store = store
        self.review = store.memoryReview
        self.correctMemory = correctMemory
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
        var out = ordered.map(Line.memory)
        for result in results.values.sorted(by: { $0.index < $1.index }) where !store.activeMemory.contains(where: { $0.id == result.item.id }) {
            out.insert(.result(result), at: min(result.index, out.count))
        }
        return out
    }

    var body: some View {
        PlacePage("Memory", "What FERB knows about you. Yours to change.") {
            VStack(alignment: .leading, spacing: Space.xl) {
                WindowNotes(store: store)
                if let live = store.importLive { liveImport(live) }
                if loading {
                    loadingList
                } else {
                    if review.review.count > 0 { toCheck }
                    if let source = store.memoryFilter { filter(source) }
                    if lines.isEmpty && store.notices.isEmpty && review.review.count == 0 {
                        PlaceEmptyCard("FERB doesn’t know anything about you yet.",
                                       "As you ask FERB for things, it learns what matters and lists it here for you to check.")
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
            PlaceShelfHead(store.memoryFilter == nil ? "Everything FERB remembers" : "Imported") { profileLine }
            PlaceLedger {
                ForEach(lines) { line in
                    switch line {
                    case .memory(let item):
                        MemoryItemRow(item: item, imported: store.importedLines[item.id], opened: opened == item.id,
                                      store: store, scoping: scoping == item.id, correctMemory: correctMemory,
                                      toggle: { withAnimation(Motion.move) { opened = opened == item.id ? nil : item.id } },
                                      notRight: { notRight(item) }, forget: { forget(item) })
                    case .result(let result):
                        resultRow(result)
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
                                       message: list.isEmpty ? "FERB deletes this memory." : "FERB deletes: " + list.joined(separator: "; "),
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

    /// FERB's review of what it learned (MEM-460), the same list as the chat's card: answered here, it reloads the page.
    private var toCheck: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("To check")
            MemoryReviewList(model: review, compact: false)
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tone.fill1, in: Radius.shape(Radius.group))
        }
        .transition(.arrive)
    }

    /// Only what came from one source (an import notice's page card), with the way back to everything.
    private func filter(_ source: String) -> some View {
        let name = MemoryImportSource(rawValue: source)?.title.replacingOccurrences(of: "…", with: "") ?? source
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
                            VStack(alignment: .leading, spacing: 2) {
                                Text("“\(quote.text)”").font(Ink.note.font).italic().foregroundStyle(Tone.textDim)
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                if !quote.origin.isEmpty { Text(quote.origin).ink(.caption, .faint) }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("Quote from \(quote.origin): \(quote.text)")
                        }
                        if let at = notice.at { Text(at.formatted(date: .abbreviated, time: .shortened)).ink(.caption, .faint) }
                    }
                    .padding(.vertical, Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: Bringing in what other assistants know (MEM-455..459)

    private var running: Bool { store.importStatus?.running ?? false }

    /// MEM-456: the import going on now, at the top of the page, as the chat shows it.
    private func liveImport(_ live: MemoryImportCard) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            MemoryImportCardView(card: live, onPage: true)
            if running {
                Button("Cancel import") { Task { await store.cancelImport() } }
                    .buttonStyle(.ferb(.quiet, compact: true))
                    .padding(.horizontal, Space.s)
                    .padding(.bottom, Space.s)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.fill2, in: Radius.shape(Radius.surface))
        .transition(.arrive)
    }

    /// The two switches (the same as Settings', MEM-459), Import from…, Bring in what's new (MEM-466), the estimate
    /// before anything is sent, and each source's last run.
    private var importSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PlaceShelfHead("Import from other assistants")
            Divided {
                ForEach(MemoryImportSwitch.allCases) { which in
                    HStack(alignment: .center, spacing: Space.m) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(which.title).ink(.body)
                            Text(which.detail).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Space.m)
                        if store.settingsKnown && store.settings.has(which.setting) {
                            FerbSwitch(which.title, isOn: store.importSwitch(which))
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
                        HStack(spacing: 6) {
                            Text("Import from…").font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.text)
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Tone.textFaint)
                        }
                        .padding(.horizontal, Space.m)
                        .frame(minHeight: Metric.control)
                        .background(Tone.fill2, in: Radius.shape(Radius.control))
                    })
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .pointingHand()
                    .disabled(running)
                    // MEM-466: his coding sessions are read again only when he asks
                    Button(MemoryImportSwitch.bringInWhatsNew) { Task { await store.bringInWhatsNew() } }
                        .buttonStyle(.ferb(.regular))
                        .disabled(running)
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
                // MEM-456: each source's last import, in plain words; the one going on now is the card at the top
                if !store.importRuns.isEmpty {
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
            if let said = store.importSwitchSaid {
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

/// One memory: FERB's words for what it keeps, then Always on when it is, where it came from and what it is about, an
/// imported line's offer with its three answers (MEM-444), and one verb, Change. Changed, the row opens in place: the
/// words to correct (`memory.edit`, saved as the owner's), Always on, where an imported line applies (Everywhere or
/// Only in a project…, MEM-443), Correct in chat…, Not right and Forget….
struct MemoryItemRow: View {
    let item: MemoryRow
    let imported: ImportedLine?
    let opened: Bool
    @ObservedObject var store: FERBWindowStore
    var correctMemory: ((String) -> Void)?
    let toggle: () -> Void
    let notRight: () -> Void
    let forget: () -> Void
    @State private var draft = ""
    @State private var saving = false
    @State private var scoping: Bool
    @State private var project: String
    @FocusState private var typing: Bool

    init(item: MemoryRow, imported: ImportedLine?, opened: Bool, store: FERBWindowStore, scoping: Bool = false,
         correctMemory: ((String) -> Void)?, toggle: @escaping () -> Void, notRight: @escaping () -> Void,
         forget: @escaping () -> Void) {
        self.item = item
        self.imported = imported
        self.opened = opened
        self.store = store
        self.correctMemory = correctMemory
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

    /// Where it came from, what it is about, and where an imported line applies.
    private var origin: String {
        [item.label, item.about, imported?.whereLine ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var resting: some View {
        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs + 2) {
                Text(item.content).ink(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                HStack(spacing: 6) {
                    if item.inProfile {
                        Text("Always on").ink(.caption, weight: .medium, .dim)
                        if !origin.isEmpty { Text("·").ink(.caption, .faint) }
                    }
                    if !origin.isEmpty { Text(origin).ink(.caption, .faint) }
                }
                if let imported, !imported.offerLine.isEmpty { offer(imported) }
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
            if !origin.isEmpty { Text(origin).ink(.caption, .faint) }
            HStack(spacing: Space.l) {
                // MEM-489: an imported line is never always on, so it offers no Always on
                if item.offersAlwaysOn {
                    HStack(spacing: Space.s) {
                        Text("Always on").ink(.note, .dim)
                        FerbSwitch("Always on", isOn: Binding(get: { item.inProfile },
                                                              set: { on in Task { await store.setInProfile(item, on) } }))
                    }
                }
                if let imported {
                    HStack(spacing: Space.s) {
                        Text("Applies").ink(.note, .dim)
                        Menu(content: {
                            Button("Everywhere") { Task { await store.setScope(item, "general") } }
                            Button("Only in a project…") {
                                project = imported.scope
                                withAnimation(Motion.move) { scoping = true }
                            }
                        }, label: {
                            HStack(spacing: 6) {
                                Text(imported.scope.isEmpty ? "Everywhere" : "Only in the \(imported.scope) project")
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
                if let correctMemory {
                    Button("Correct in chat…") { correctMemory(item.content) }.buttonStyle(.ferb(.quiet, compact: true))
                }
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
