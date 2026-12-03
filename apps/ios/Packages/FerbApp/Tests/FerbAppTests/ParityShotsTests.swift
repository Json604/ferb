#if canImport(UIKit)
import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppUI

/// The Bundle 1 parity set's app-drawn states (kb T-1369): the question kinds as the composer carries them, the
/// fingerprint card, Files' folder before its list and a file on its way, and the sheets the app draws itself, written
/// to `FERB_PARITY_DIR` to lie beside Android's pictures of the same names (FerbDesignTests' RedesignShots writes the
/// rest). Not a check: it runs only when the folder is given, and compares nothing.
@MainActor
final class ParityShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        folder = ProcessInfo.processInfo.environment["FERB_PARITY_DIR"].map { URL(fileURLWithPath: $0) }
    }

    private func write<V: View>(_ name: String, sheet: Bool = false, @ViewBuilder _ view: () -> V) {
        guard let folder else { return }
        let content = view().frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(PhoneInsets.labSize)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    private func question(_ id: String, _ body: String) -> Question {
        Questions.parse(QuestionItem(entry: "e-\(id)", approvalId: id, requestId: "r-1", taskId: "t-1", state: "open", open: true,
                                     bodyJson: body, shown: "end_of_chat", row: nil))
    }

    /// The chat page with his message and the question docked on its composer, as the chat draws it.
    private func docked(_ m: AppModel, _ q: Question, ask: String) -> some View {
        PhoneScreen(moment: .lab(12.5), glide: false) {
            RequestSamples.chat(waiting: true) {
                OwnerBubble(ask)
            } foot: {
                AskDock {
                    QuestionCard(model: m, approvalId: q.approvalId, title: q.title, reason: nil, count: nil)
                        .environment(\.questions, [q])
                } field: {
                    PhoneComposer(placeholder: QuestionCard.fieldHint(q) ?? L.s("question_instead"), attach: false, docked: true)
                }
            }
        }
    }

    private func over<P: View, S: View>(@ViewBuilder page: () -> P, @ViewBuilder sheet: () -> S) -> some View {
        PhoneScreen(moment: .lab(12.5), glide: false, sheet: sheet, page: page)
    }

    /// Files' search field as it reads in a folder ("Search in Documents"); the renderer can't draw a text field, so its
    /// words stand in Text, in the field's own font and ink.
    private var searchPill: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium)).foregroundStyle(Ink.onDark)
            Text(L.s("search_in", "Documents")).font(.system(size: 16.5)).foregroundStyle(Ink.onDark)
            Spacer()
        }
        .padding(.horizontal, 16).frame(minHeight: 50)
        .background(Ink.black, in: Capsule())
        .padding(.top, 14)
    }

    private var macPage: some View {
        MacPage(link: .direct, ownRelay: nil, settingsDetail: L.bio("settings_note"), waiting: nil, terminal: (L.s("terminal_title"), L.bio("terminal_row_detail")))
    }

    func testParityShots() throws {
        try XCTSkipIf(folder == nil, "parity pictures only when FERB_PARITY_DIR is set")
        let rig = Rig()
        defer { rig.tearDown() }
        let m = rig.model()
        // the question kinds (engine/fixtures' shapes; Android's ParityShotsTest has the same bodies)
        let routine = question("q-routine", #"{"approval_id":"q-routine","capability":"ferb.confirm","kind":"owner_question","reason":"FERB: this saves the card. Go ahead?","options":["Yes","No"],"summary":"Save this card for next time?","why":"So the next booking at Lantern Kitchen needs no card typed.","title":"Check before FERB goes on","labels":["Save it","Don't save"]}"#)
        write("phonechat.question.yesno--routine") { docked(m, routine, ask: RequestSamples.ask) }
        let terminal = question("q-terminal", #"{"approval_id":"q-terminal","capability":"ferb.confirm","kind":"owner_question","reason":"FERB: this runs a command. The step: shell.run. Go ahead?","options":["Yes","No"],"summary":"Run this command in Terminal?","detail":"FERB types it into Terminal and presses Return.","exact":"brew upgrade --cask figma","title":"Check before FERB goes on","labels":["Run it","Don't run"],"note":"Your Yes covers Terminal for the rest of this task."}"#)
        write("phonechat.question.more--terminal") { docked(m, terminal, ask: "Update Figma before opening the file") }
        let code = QuestionCards.question(QuestionCards.named("code"))
        write("phonechat.question.private--code") { docked(m, code, ask: "Check my course assignments") }

        // the fingerprint card, on Home's place for it
        write("phonechat.fingerprint--changed") {
            PhoneScreen(moment: .lab(12.5), glide: false) {
                // at the top of the chat, under the bar, as ChatView places it (and Android)
                VStack(spacing: 0) {
                    TopBar(chosen: .chat, waiting: nil, onTab: { _ in }, onProfile: {})
                    FingerprintCard(step: .changed(problem: nil), busy: false, bio: .faceID, onScan: {})
                        .padding(.horizontal, 16).padding(.top, 12)
                    Spacer()
                    PhoneComposer(placeholder: L.s("chat_placeholder")).padding(16).padding(.bottom, PhoneInsets.lab.bottom)
                }
            }
        }

        // Files: a folder before its list, and a file on its way to the phone
        write("phonemore.files.folder--before-the-list") {
            PhoneScreen(moment: .lab(12.5), glide: false) {
                VStack(spacing: 0) {
                    TopBar(chosen: .files, waiting: nil, onTab: { _ in }, onProfile: {})
                    searchPill.padding(.horizontal, 16)
                    FolderComing(name: "Documents").padding(.horizontal, 16)
                    Spacer()
                }
            }
        }
        write("phonemore.files.folder--fetching-a-file") {
            PhoneScreen(moment: .lab(12.5), glide: false) {
                VStack(spacing: 0) {
                    TopBar(chosen: .files, waiting: nil, onTab: { _ in }, onProfile: {})
                    searchPill.padding(.horizontal, 16)
                    // the folder's own back row, as FilesView draws an open folder's head
                    FolderComing(name: "Documents", opening: false).padding(.horizontal, 16)
                    Card {
                        FolderEntryRow(entry: FileEntry(name: "Flat", path: "~/Documents/Flat", dir: true, link: false, size: 0, modified: 0, locked: false), detail: nil)
                        Divide()
                        FolderEntryRow(entry: FileEntry(name: "Lease agreement (signed).pdf", path: "~/Documents/Lease.pdf", dir: false, link: false, size: 1_100_000, modified: 0, locked: false),
                                       detail: "1.1 MB", coming: true)
                        Divide()
                        FolderEntryRow(entry: FileEntry(name: "Budget 2026.numbers", path: "~/Documents/Budget.numbers", dir: false, link: false, size: 96_000, modified: 0, locked: false),
                                       detail: "96 KB")
                    }
                    .padding(.horizontal, 16).padding(.top, 4)
                    Spacer()
                }
            }
        }

        // the sheets the app draws itself
        write("phonemore.sheet.notifications--resting") {
            over(page: { macPage }) {
                Plain(title: L.s("notify_title"), text: L.s("notify_text"), insets: .lab, close: {}) {
                    Pill(title: L.s("notify_allow"), kind: .black) {}.padding(.top, 18)
                    Pill(title: L.s("cancel"), kind: .grey, height: 48) {}.padding(.top, 8)
                }
            }
        }
        write("phonemore.sheet.location--resting") {
            over(page: { macPage }) {
                Plain(title: L.s("exact_title"), text: L.s("exact_text"), insets: .lab, close: {}) {
                    Pill(title: L.s("exact_share"), kind: .black) {}.padding(.top, 18)
                    Pill(title: L.s("exact_no"), kind: .grey, height: 48) {}.padding(.top, 8)
                }
            }
        }
        write("phonemore.sheet.pairing--type-code") { over(page: { PairPage() }) { TypeCode(model: m, insets: .lab, close: {}) } }
        write("phonemore.sheet.insomnia--asking") { over(page: { macPage }) { InsomniaSheet(model: m, insets: .lab) } }
    }
}
#endif
