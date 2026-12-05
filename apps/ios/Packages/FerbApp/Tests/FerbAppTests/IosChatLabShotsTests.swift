#if canImport(UIKit)
@testable import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import AVFoundation
import SwiftUI
import XCTest
@testable import FerbAppUI

/// The iPhone's real views in the states the owner's redesign lab draws (kb APP-1192, T-1373), written as
/// `<screen-id>--<state>.png` into the folder `FERB_LAB_SHOTS` names, to lie beside the lab's own pictures. Not a check:
/// it runs only when the folder is given, and compares nothing.
@MainActor
final class IosChatLabShotsTests: XCTestCase {
    private var folder: URL?
    private var rig: Rig!

    override func setUp() async throws {
        folder = ProcessInfo.processInfo.environment["FERB_LAB_SHOTS"].map { URL(fileURLWithPath: $0) }
        rig = Rig()
    }

    override func tearDown() async throws { rig.tearDown() }

    private func write<V: View>(_ name: String, hour: Double = 12.5, width: CGFloat = PhoneInsets.labSize.width, @ViewBuilder _ view: () -> V) {
        guard let folder else { return }
        let size = CGSize(width: width, height: PhoneInsets.labSize.height)
        let content = PhoneScreen(moment: .lab(hour), glide: false) { view() }
            .frame(width: size.width, height: size.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(size)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    /// A question docked on the chat's composer, as the chat draws it.
    private func docked(_ m: AppModel, _ q: Question, ask: String) -> some View {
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

    /// A page with one of the app's sheets over it, as the lab draws its sheet states.
    private func writeSheet<P: View, S: View>(_ name: String, hour: Double = 12.5, @ViewBuilder page: () -> P, @ViewBuilder sheet: () -> S) {
        guard let folder else { return }
        let content = PhoneScreen(moment: .lab(hour), glide: false, sheet: sheet, page: page)
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(PhoneInsets.labSize)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    /// Memory on the phone (re.phone.memory, IC-G35, IC-G36): his kept words marked with the capsule and its Undo, the
    /// memory named under the answer that used it, its sheet and Forget's question; and a request that picks one up.
    func testMemory() async throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        func row(_ r: ChatRow) -> some View { ChatRowView(model: m, row: r, today: 0, olderLoading: false) }
        let brief = "Here\u{2019}s this morning\u{2019}s brief: the supplier call moved to 11, two decisions are waiting on you, and Sam\u{2019}s venue answer is in."
        let said = "Good, but keep morning briefs short, with decisions first."
        let kept = KeptMark(words: "keep morning briefs short, with decisions first.", note: nil, undo: UndoTarget("u-memory-m-1"))
        func marked() -> some View {
            chat {
                FerbBubble(brief)
                row(.owner(key: "m1", text: said, files: [], note: nil, kept: kept))
                FerbBubble("Will do.")
            }
        }
        write("re.phone.memory--marked") { marked() }
        write("re.phone.memory--in-ferb\u{2019}s-words") {
            chat {
                FerbBubble(brief)
                row(.owner(key: "m2", text: "That was too long. Three lines at most, and start with what I have to decide.", files: [], note: nil,
                           kept: KeptMark(words: "Three lines at most, and start with what I have to decide.", note: "briefs short, decisions first",
                                          undo: UndoTarget("u-memory-m-2"))))
                FerbBubble("Will do.")
            }
        }
        rig.phone.undoWords = "Not kept"
        await m.undo(UndoTarget("u-memory-m-1")).value
        write("re.phone.memory--undone") { marked() }
        let used = UsedShown(id: "m-office", words: "keep morning briefs short, with decisions first", keptAt: Date().addingTimeInterval(-86400 * 4))
        var ui = AnswerUi(bubble: true, blocks: Present.richNow("Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier.\n\nNothing else needs you."),
                          copy: "", note: nil, lines: [], details: [], sites: [], above: [], below: [], pages: [], files: [], statusWords: nil)
        ui.used = [used]
        func usedPage() -> some View {
            chat {
                row(.owner(key: "u1", text: "Morning brief", files: [], note: nil))
                row(.answer(key: "u1:answer", ui: ui))
            }
        }
        write("re.phone.memory--used") { usedPage() }
        writeSheet("re.phone.memory--changing-it", page: { usedPage() }) {
            MemorySheet(model: m, memory: used, insets: .lab, close: {})
        }
        await m.forgetMemory("m-office").value
        writeSheet("re.phone.memory--forget-asks-first", page: { usedPage() }) {
            MemorySheet(model: m, memory: used, insets: .lab, close: {})
        }
        // a request that carries an ended one on: the plan's sentence, grey, before its slip (e3 §9g)
        write("re.phone.request--picking-up") {
            chat {
                OwnerBubble("Finish the venue notes")
                row(.line(key: "p1:picking", text: "Picking up \u{201C}Venue notes\u{201D} from 27 Nov.", quotes: []))
                RequestSamples.slip("Venue notes", .working(done: 1, total: 3, line: "Reading the three replies"), outcome: AnyView(EmptyView()))
            }
        }
    }

    /// The memories an answer relied on (ORCH-831: usually none or one, at most five), as one line under it: one as its
    /// capsule ("Because you said" for his words, "Because FERB noticed" otherwise) with Change; more as one "Used N
    /// memories" capsule that opens them in place (the owner, 2026-12-05).
    // decision: APP-1218
    func testMemoryLine() async throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        func row(_ r: ChatRow) -> some View { ChatRowView(model: m, row: r, today: 0, olderLoading: false) }
        let his = UsedShown(id: "m-1", words: "keep morning briefs short, with decisions first", origin: "owner_stated", keptAt: nil)
        let noticed = UsedShown(id: "m-4", words: "you take calls at your desk most mornings", origin: "observed", keptAt: nil)
        let three = [his, UsedShown(id: "m-2", words: "Sam handles the venue", origin: "inferred", keptAt: nil),
                     UsedShown(id: "m-3", words: "the supplier prefers calls before noon", origin: "third_party", keptAt: nil)]
        for (name, used) in [("one-his", [his]), ("one-noticed", [noticed]), ("three", three), ("three-opened", three),
                             ("none", [])] as [(String, [UsedShown])] {
            var ui = AnswerUi(bubble: true, blocks: Present.richNow("Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier.\n\nNothing else needs you."),
                              copy: "", note: nil, lines: [], details: [], sites: [], above: [], below: [], pages: [], files: [], statusWords: nil)
            ui.used = used
            let key = "l-\(name):answer"
            if name == "three-opened" { m.toggleMemories(key) }
            write("memory-line--" + name) {
                chat {
                    row(.owner(key: "l-\(name)", text: "Morning brief", files: [], note: nil))
                    row(.answer(key: key, ui: ui))
                }
            }
        }
        // a tap on the cut words shows them whole
        write("memory-line--one-whole") { chat { UsedCapsule(model: m, used: his, whole: true) } }
        // pressed again, the opened line closes
        m.toggleMemories("l-three-opened:answer")
        XCTAssertFalse(m.memoriesOpen.contains("l-three-opened:answer"))
    }

    /// What he gave in his sent message and the pictures in FERB's answer (re.phone.given, re.given.phone; e3 §10c..e,
    /// IC-G1..3): a pasted address as its page's tile, a long paste as its slab, a document and a photo; a picture
    /// under FERB's words.
    func testGiven() async throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        func row(_ r: ChatRow) -> some View { ChatRowView(model: m, row: r, today: 0, olderLoading: false) }
        func picture(_ top: UInt32, _ bottom: UInt32) -> Data {
            UIGraphicsImageRenderer(size: CGSize(width: 480, height: 320)).image { c in
                UIColor(Color(hex: top)).setFill(); c.fill(CGRect(x: 0, y: 0, width: 480, height: 200))
                UIColor(Color(hex: bottom)).setFill(); c.fill(CGRect(x: 0, y: 200, width: 480, height: 120))
                UIColor.white.withAlphaComponent(0.8).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 70, y: 60, width: 60, height: 60))
            }.pngData()!
        }
        let decide = "Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier."
        let url = "https://lanternkitchen.example/menus/autumn"
        let pdf = "/Users/invented/Documents/Lease agreement.pdf", photo = "/Users/invented/Pictures/Shopfront.jpg"
        rig.phone.things = [pdf: GivenThing(path: pdf, name: "Lease agreement.pdf", kind: "document", size: 2_100_000, pages: 12, closed: false, gone: false),
                            photo: GivenThing(path: photo, name: "Shopfront.jpg", kind: "picture", size: 900_000, pages: nil, closed: false, gone: false)]
        rig.phone.pictures = [photo: picture(0xE9B97F, 0x6F4E6E)]
        rig.phone.linkPages = [url: LinkPage(url: url, site: "lanternkitchen.example", read: true, title: "Lantern Kitchen \u{00B7} Menu",
                                             summary: "Squash, pears and slow bread.", why: nil, picture: nil)]
        await m.askGiven([pdf, photo])?.value
        await m.askLinkPages([url])?.value
        func link(_ words: String) -> (String, [GivenPart]) {
            let text = url + " " + words
            return (text, GivenPart.of([GivenItem(kind: "link", path: nil, name: nil, fileKind: nil, ext: nil, size: nil, children: nil, gone: false,
                                                  start: 0, end: UInt32(url.utf16.count), lines: nil, site: "lanternkitchen.example", url: url)], in: text))
        }
        func sent<R: View>(@ViewBuilder _ owner: () -> R) -> some View {
            chat { FerbBubble(decide); owner(); TypingDots() }
        }
        let several = link("Book this place for Thursday at 8 and check the lease allows a sign outside.")
        write("re.phone.given--sent", hour: 22.5) {
            sent { row(.owner(key: "g1", text: several.0, files: [pdf, photo], note: nil, given: several.1)) }
        }
        let one = link("What time do they close on Thursdays?")
        write("re.phone.given--a-link", hour: 22.5) {
            sent { row(.owner(key: "g2", text: one.0, files: [], note: nil, given: one.1)) }
        }
        let pasted = "The supplier confirmed the Tuesday slot, but only if we take the full pallet.\nThey can hold the price until Friday.\nAfter that it goes up by about eight percent.\nSam wants a yes or no by Thursday noon.\nThe Wednesday slot is still open but costs more."
        let pasteText = pasted + "\n\nTurn this into three lines for Sam."
        let paste = GivenPart.of([GivenItem(kind: "paste", path: nil, name: nil, fileKind: nil, ext: nil, size: nil, children: nil, gone: false,
                                            start: 0, end: UInt32(pasted.utf16.count), lines: 5, site: nil, url: nil)], in: pasteText)
        write("re.phone.given--a-long-paste", hour: 22.5) {
            sent { row(.owner(key: "g3", text: pasteText, files: [], note: nil, given: paste)) }
        }
        // an address whose page the Mac couldn't read, and one still being read (ours: the lab draws them in the composer)
        rig.phone.linkPages[url] = LinkPage(url: url, site: "lanternkitchen.example", read: false, title: nil, summary: nil, why: "sign_in", picture: nil)
        let m2 = rig.model()
        await m2.askLinkPages([url])?.value
        write("ours.given--couldn’t-read-the-page", hour: 22.5) {
            chat { FerbBubble(decide); ChatRowView(model: m2, row: .owner(key: "g4", text: one.0, files: [], note: nil, given: one.1), today: 0, olderLoading: false) }
        }
        // a picture in FERB's answer (e3 §10c)
        rig.phone.shownPictures = ["pic-a1": picture(0xC9A27E, 0x5B4636)]
        // kept (ORCH-832: his words asked to keep it, or he tapped Keep): drawn as any picture
        rig.phone.keptPictures = ["pic-a1"]
        await m.askPictures(["pic-a1"])?.value
        var ui = AnswerUi(bubble: true, blocks: Present.richNow("This is the back room. It seats twelve and has its own door to the street."),
                          copy: "", note: nil, lines: [], details: [], sites: [], above: [], below: [], pages: [], files: [], statusWords: nil)
        ui.pictures = [PictureShown(id: "pic-a1", name: "The back room", window: false)]
        let shown = ui
        func answer() -> some View {
            chat {
                OwnerBubble("What does the back room look like?")
                row(.answer(key: "a1:answer", ui: shown))
            }
        }
        write("re.given.phone--in-ferb’s-answer") { answer() }
        write("re.given.phone--in-ferb’s-answer-night", hour: 22.5) { answer() }
        // ORCH-832: one-time (the default) with Keep; kept after his tap; one the Mac no longer has
        rig.phone.shownPictures["pic-once"] = picture(0xC9A27E, 0x5B4636)
        await m.askPictures(["pic-once", "pic-gone"])?.value
        func pictureAnswer(_ id: String) -> some View {
            var u = shown
            u.pictures = [PictureShown(id: id, name: "The back room", window: false)]
            let answered = u
            return chat {
                OwnerBubble("What does the back room look like?")
                row(.answer(key: "a1:answer", ui: answered))
            }
        }
        write("re.given.phone--a-one-time-picture") { pictureAnswer("pic-once") }
        await m.keepPicture("pic-once")?.value
        write("re.given.phone--a-kept-picture") { pictureAnswer("pic-once") }
        write("re.given.phone--a-one-time-picture-gone") { pictureAnswer("pic-gone") }
    }

    /// What he gives FERB in the message box and while its files go (re.phone.given, re.given.phone; IC-G1..IC-G5): the
    /// real Composer over a real model, pasted things held by `typed(_, holding:)` as a paste makes them, picked files
    /// as real copies (pictures, a 12-page PDF, a 42-second video), and a message with files in each SendPhase.
    func testGivenComposer() async throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let dir = rig.root.appendingPathComponent("picked", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func photo(_ name: String, _ top: UInt32, _ bottom: UInt32) -> FerbAppModel.Chip {
            let url = dir.appendingPathComponent(name)
            let data = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { c in
                UIColor(Color(hex: top)).setFill(); c.fill(CGRect(x: 0, y: 0, width: 300, height: 190))
                UIColor(Color(hex: bottom)).setFill(); c.fill(CGRect(x: 0, y: 190, width: 300, height: 110))
                UIColor.white.withAlphaComponent(0.85).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 70, y: 60, width: 60, height: 60))
            }.jpegData(compressionQuality: 0.9)!
            try? data.write(to: url)
            return FerbAppModel.Chip(key: name, name: name, size: Int64(data.count), path: url.path)
        }
        let pdfURL = dir.appendingPathComponent("Lease agreement.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 260)).writePDF(to: pdfURL) { c in
            for _ in 0..<12 { c.beginPage() }
        }
        let pdf = FerbAppModel.Chip(key: "pdf", name: "Lease agreement.pdf", size: 2_100_000, path: pdfURL.path)
        let photos = [photo("IMG_2041.jpeg", 0xE9B97F, 0x6F4E6E), photo("IMG_2042.jpeg", 0x8FB3D9, 0x3E5C76), photo("IMG_2043.jpeg", 0xB7C99A, 0x55684A)]
        let clipURL = dir.appendingPathComponent("walkthrough.mov")
        try await Self.video(clipURL, seconds: 42)
        let clip = FerbAppModel.Chip(key: "clip", name: "walkthrough.mov", size: 18_400_000, path: clipURL.path)

        let url = "https://lanternkitchen.example/menus/autumn"
        let decide = "Decide today: sign the lease by 5, and pick Tuesday or Wednesday for the supplier."
        let booked = "Booked. Lantern Kitchen, Thursday at 8 pm, a table for four."
        func box(_ m: AppModel) -> some View {
            Composer(model: m, placeholder: L.s("chat_placeholder"), picking: Picking(), workRow: false)
        }
        /// A model whose box holds these files and these pastes, then these typed words.
        func model(_ chips: [FerbAppModel.Chip], pastes: [String] = [], typed: String = "") async -> AppModel {
            let m = rig.model()
            // the box as FERB left it is read first (empty here); then these files are in it
            try? await Task.sleep(nanoseconds: 150_000_000)
            m.outgoing.setForPreview(chips)
            for p in pastes { m.typed(m.draft + p, holding: true) }
            if !typed.isEmpty { m.typed(m.draft + typed, holding: true) }
            return m
        }
        func page(_ m: AppModel) -> some View {
            RequestSamples.chat { OwnerBubble("Morning brief"); FerbBubble(decide) } foot: { box(m) }
        }

        // re.given.phone: a link, a photo and a PDF with typed words; a pasted address while its page is read, then read
        rig.phone.linkPages = [url: LinkPage(url: url, site: "lanternkitchen.example", read: true, title: "Autumn menu",
                                             summary: nil, why: nil, picture: nil)]
        let withThings = await model([photos[0], pdf], pastes: [url], typed: "Check the lease allows a sign outside.")
        await withThings.askLinkPages([url])?.value
        await eventually("page read") { withThings.linkPages[url] != nil }
        for (name, hour) in [("re.given.phone--composer-with-things", 12.5), ("re.given.phone--composer-with-things-night", 22.5)] {
            write(name, hour: hour) { RequestSamples.chat { FerbBubble(booked) } foot: { box(withThings) } }
        }
        let gate = Latch()
        rig.phone.linkGate = gate
        let reading = await model([], pastes: [url])
        write("re.given.phone--pasting-a-link") { RequestSamples.chat { FerbBubble(booked) } foot: { box(reading) } }
        gate.release()
        await eventually("page read") { reading.linkPages[url] != nil }
        reading.typed(reading.draft + "What’s on this for groups?", holding: true)
        write("re.given.phone--pasting-a-link-night", hour: 22.5) { RequestSamples.chat { FerbBubble(booked) } foot: { box(reading) } }
        rig.phone.linkGate = nil

        // re.phone.given, each state's composer half
        rig.phone.linkPages[url] = LinkPage(url: url, site: "lanternkitchen.example", read: true, title: "Lantern Kitchen \u{00B7} Menu",
                                            summary: nil, why: nil, picture: nil)
        let aLink = await model([], pastes: [url])
        await aLink.askLinkPages([url])?.value
        await eventually("page read") { aLink.linkPages[url] != nil }
        write("re.phone.given--a-link") { page(aLink) }
        let pasted = (1...48).map { i in i == 1 ? "Hi all, a few notes before Thursday: the venue changed and we still need a final head count." : "Note \(i): the room, the menu and the times stay as agreed." }
            .joined(separator: "\n")
        let m_a_long_paste = await model([], pastes: [pasted])
        write("re.phone.given--a-long-paste") { page(m_a_long_paste) }
        let m_photos = await model(photos)
        write("re.phone.given--photos") { page(m_photos) }
        let m_a_document = await model([pdf])
        write("re.phone.given--a-document") { page(m_a_document) }
        let several = await model([pdf, photos[0]], pastes: [url], typed: "Book this place for Thursday at 8 and check the lease allows a sign outside.")
        await several.askLinkPages([url])?.value
        await eventually("page read") { several.linkPages[url] != nil }
        write("re.phone.given--several-things") { page(several) }
        let m_still_arriving = await model([pdf, clip])
        write("re.phone.given--still-arriving") { page(m_still_arriving) }

        // the sent halves of Photos and A document, after delivery (IC-G1's bubble, APP-1189)
        let sm = rig.model()
        rig.phone.things = [pdf.path: GivenThing(path: pdf.path, name: pdf.name, kind: "document", size: 2_100_000, pages: 12, closed: false, gone: false)]
        for p in photos {
            rig.phone.things[p.path] = GivenThing(path: p.path, name: p.name, kind: "picture", size: UInt64(p.size), pages: nil, closed: false, gone: false)
            rig.phone.pictures[p.path] = try Data(contentsOf: URL(fileURLWithPath: p.path))
        }
        await sm.askGiven([pdf.path] + photos.map(\.path))?.value
        func sentPage(_ text: String, _ files: [String]) -> some View {
            RequestSamples.chat {
                FerbBubble(decide)
                ChatRowView(model: sm, row: .owner(key: "s\(files.count)", text: text, files: files, note: nil), today: 0, olderLoading: false)
                TypingDots()
            } foot: { PhoneComposer(placeholder: L.s("chat_placeholder")) }
        }
        write("re.phone.given--photos-sent", hour: 22.5) { sentPage("Make an album of these called Thursday dinner.", photos.map(\.path)) }
        write("re.phone.given--a-document-sent", hour: 22.5) { sentPage("Does the lease allow a sign outside?", [pdf.path]) }

        // its files going, waiting and not sent (SendPhase in the app's words)
        let m = rig.model()
        func sending(_ phase: SendPhase, done: Int64 = 0, note: Note? = nil) -> some View {
            let s = Sending(id: "s-\(phase.rawValue)", text: "Does the lease allow a sign outside?", chips: [pdf, photos[0]], onMac: [],
                            phase: phase, note: note, done: done, total: pdf.size + photos[0].size)
            return RequestSamples.chat { FerbBubble(decide); WithFilesRow(model: m, m: s) } foot: { box(m) }
        }
        write("re.phone.given--files-on-their-way") { sending(.uploading, done: (pdf.size + photos[0].size) * 62 / 100) }
        write("re.phone.given--files-on-their-way-2") { sending(.sending) }
        write("re.phone.given--files-on-their-way-3", hour: 22.5) { sending(.waitingLink) }
        write("re.phone.given--files-waiting") { sending(.waitingPath) }
        write("re.phone.given--files-waiting-2", hour: 22.5) { sending(.locked) }
        write("re.phone.given--files-not-sent") { sending(.stopped) }
        write("re.phone.given--files-not-sent-2") { sending(.closed) }
        write("re.phone.given--files-not-sent-3", hour: 22.5) { sending(.failed, note: Note("send_files_gone")) }
    }

    /// A short video of `seconds` (one frame a second), for a picked clip's poster and length.
    private static func video(_ url: URL, seconds: Int) async throws {
        try? FileManager.default.removeItem(at: url)
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 96])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 96])
        w.add(input)
        w.startWriting()
        w.startSession(atSourceTime: .zero)
        for i in 0...seconds {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            guard let b = buffer else { continue }
            CVPixelBufferLockBaseAddress(b, [])
            let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<96 {
                for x in 0..<160 {
                    let o = y * CVPixelBufferGetBytesPerRow(b) + x * 4
                    let sky = y < 60
                    base[o] = sky ? 0xD9 : 0x76; base[o + 1] = sky ? 0xB3 : 0x5C; base[o + 2] = sky ? 0x8F : 0x3E; base[o + 3] = 0xFF
                }
            }
            CVPixelBufferUnlockBaseAddress(b, [])
            adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 1))
        }
        input.markAsFinished()
        await w.finishWriting()
    }

    private func chat<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        RequestSamples.chat { rows() } foot: { PhoneComposer(placeholder: L.s("chat_placeholder")) }
    }

    func testGettingIn() throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        write("phone.unlock--cancelled") {
            UnlockPage(insets: .lab, cancelled: "Face ID was closed, so FERB is still locked.", unlockTitle: "Unlock with Face ID")
        }
        write("phone.unlock--prompt-appears") { UnlockPage(insets: .lab, phase: .working("Unlocking"), unlockTitle: "Unlock with Face ID") }
        write("phone.unlock--unlocked") { UnlockPage(insets: .lab, phase: .done("Unlocked"), unlockTitle: "Unlock with Face ID") }
        write("phone.gates--trying-again", hour: 8) {
            MessagePage(title: L.s("failed_title"), text: L.s("failed_text"), action: L.s("try_again"), insets: .lab,
                        phase: .working("Trying again"), dot: Lamp.red)
        }
        let mismatch = "This phone is signed in as sam@example.com, but FERB on this Mac is signed in as sam.k@example.com. Sign in with the same account on both."
        write("phone.removed--another-account-on-the-mac", hour: 8) {
            MessagePage(title: "Use the same account", text: mismatch, action: L.s("pair_again"), insets: .lab,
                        other: AnyView(PhonePill(L.s("account_other"), look: .grey, height: PhoneMetric.hitTarget)))
        }
        write("phone.removed--signing-out", hour: 8) {
            MessagePage(title: "Use the same account", text: mismatch, action: L.s("pair_again"), insets: .lab,
                        other: AnyView(PhonePill(L.s("account_other"), look: .grey, phase: .working(L.s("account_signing_out")),
                                                 height: PhoneMetric.hitTarget)),
                        actionUnavailable: true)
        }
        for (name, state) in [("not-asked", ScanState.notAsked), ("asking", .asking), ("camera-off", .denied), ("no-camera", .none),
                              ("live-camera", .live), ("code-read", .found)] {
            write("phone.scan--\(name)") {
                ScanPageLayout(state: state, insets: .lab, onAllow: {}, onTypeCode: {}, onCancel: {}) {
                    Color(white: 0.35)
                }
            }
        }
        write("phone.scan--update-fingerprint", hour: 8) {
            ScanPageLayout(state: .live, update: true, insets: .lab, onAllow: {}, onTypeCode: {}, onCancel: {}) { Color(white: 0.35) }
        }
        write("phone.codes--matched") { CodesPage(code: "482719", insets: .lab, stage: .matched) }
        write("phone.codes--said-no") { CodesPage(code: "482719", insets: .lab, stage: .refused) }
        write("phone.codes--cancelling") { CodesPage(code: "482719", insets: .lab, cancelling: true) }
        write("phone.signin--signed-in") {
            SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"), apple: L.s("signin_apple"),
                       footnote: L.s("signin_footnote"), insets: .lab, googlePhase: .done("Signed in"),
                       done: "You’re signed in as sam@example.com.")
        }
        write("phone.signin--resting") {
            SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"), apple: L.s("signin_apple"),
                       footnote: L.s("signin_footnote"), insets: .lab)
        }
        write("phone.signin--google,-in-your-browser") {
            SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"), apple: L.s("signin_apple"),
                       footnote: L.s("signin_footnote"), working: true, insets: .lab, googlePhase: .working(L.s("signin_finishing")))
        }
        let rows = [AskRow(symbol: "bell.fill", title: L.s("first_run_notifications"), why: L.s("first_run_notifications_why")),
                    AskRow(symbol: "location.fill", title: L.s("first_run_location"), why: L.s("first_run_location_why")),
                    AskRow(symbol: "camera.fill", title: L.s("first_run_camera"), why: L.s("first_run_camera_why")),
                    AskRow(symbol: "mic.fill", title: L.s("first_run_microphone"), why: L.s("first_run_microphone_why"))]
        write("phone.firstrun--asking") {
            PermissionsPage(title: L.s("first_run_title"), intro: L.s("first_run_intro"), rows: rows, continueTitle: L.s("first_run_continue"),
                            notNowTitle: L.s("first_run_not_now"), insets: .lab, states: [rows[0]: .asking],
                            phase: .working("Asking for notifications"))
        }
        write("phone.firstrun--one-refused") {
            PermissionsPage(title: L.s("first_run_title"), intro: L.s("first_run_intro"), rows: rows, continueTitle: L.s("first_run_continue"),
                            notNowTitle: L.s("first_run_not_now"), insets: .lab,
                            states: [rows[0]: .allowed, rows[1]: .allowed, rows[2]: .refused, rows[3]: .allowed], phase: .done("All set"))
        }
        write("phone.privacy--recorded-or-mirrored", hour: 22.5) { PrivacyCover.Cover(recording: true) }
        write("phone.privacy--app-switcher", hour: 22.5) { PrivacyCover.Cover(recording: false) }
    }

    func testQuestions() throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        let choices = QuestionCards.question(QuestionCards.named("choices"))
        write("phonechat.question.choose--multiple-choice") { docked(m, choices, ask: "Order the running jacket in my basket") }
        let evidence = QuestionCards.question(QuestionCards.named("evidence"))
        write("phonechat.question.more--evidence") { docked(m, evidence, ask: "Email Sam the slides for Thursday") }
        let link = QuestionCards.question(QuestionCards.named("link"))
        write("phonechat.question.more--basis") {
            RequestSamples.chat(waiting: true) { OwnerBubble("Open the thesis draft Maya sent") } foot: {
                AskDock {
                    QuestionCard(model: m, approvalId: link.approvalId, basisShownAtFirst: true).environment(\.questions, [link])
                } field: { PhoneComposer(placeholder: L.s("question_instead"), attach: false, docked: true) }
            }
        }
        write("phonechat.question.more--before-it-is-known") {
            RequestSamples.chat(waiting: true) { OwnerBubble("Clear some space on my Mac") } foot: {
                AskDock {
                    QuestionCard(model: m, approvalId: "q-unknown", title: "FERB has a question", reason: "FERB needs your answer")
                        .environment(\.questions, [])
                } field: { PhoneComposer(placeholder: L.s("question_instead"), attach: false, docked: true) }
            }
        }
        // the Home shelf with two questions waiting: the second as the stacked edge
        let routine = QuestionCards.question(QuestionCards.named("check_in"))
        write("re.phone.home--two-questions") {
            HomePage(needs: AnyView(HomeQuestion(model: m, q: routine, count: (1, 2)).environment(\.questions, [routine])), back: [])
        }
        write("re.phone.home--sending") {
            HomePage(needs: AnyView(QuestionCard(model: m, approvalId: routine.approvalId, title: routine.title, reason: nil, count: nil)
                .environment(\.questions, [routine]).environment(\.busy, ["answer:\(routine.approvalId)"])
                .environment(\.sendingWords, "Holding it")), back: [])
        }
    }

    func testSecretAndNotices() throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let phases: [(String, SecretPhase, Bool)] = [
            ("kept", .kept, false), ("asking-for-face-id", .asking, false),
            ("shown", .shown(value: "hT7-q2Vx-91mR", until: now.addingTimeInterval(24)), false),
            ("copied", .shown(value: "hT7-q2Vx-91mR", until: now.addingTimeInterval(19)), true),
            ("couldn’t-show", .failed("Face ID was cancelled."), false),
        ]
        for (name, phase, copied) in phases {
            write("phonechat.secret--\(name)") {
                chat {
                    OwnerBubble("What’s the Wi-Fi password at the studio?")
                    FerbBubble("It’s in your Mac’s Keychain. Show it here:")
                    SecretCardView(name: "Studio Wi-Fi", place: "studio-5g", phase: phase, now: now, copied: copied)
                }
            }
        }
        write("re.phone.notices--a-reminder-or-timer-goes-off", hour: 17.5) {
            chat {
                OwnerBubble("Remind me to call Sam at 6.")
                ArrivalBox(kind: "Reminder", title: "Call Sam", when: "Now, 6:00 PM")
                ArrivalBox(kind: "Timer done", title: "Tea", when: "4 minutes", timer: true)
            }
        }
        write("re.phone.notices--notices", hour: 22.5) {
            chat {
                NoticeRow(key: "n-1", text: "Maya asked about Thursday. You haven’t replied yet:",
                          quotes: [Quote(text: "Are we still on for Thursday? I can bring the slides.", origin: "Maya · Messages, 4:12 PM")],
                          ui: NoticeUi(boxSays: false, above: [], notes: [], pages: []))
            }
        }
        write("re.phone.notices--the-day’s-memory-note", hour: 8) {
            chat {
                NoticeRow(key: "n-2", text: "I learned 8 things about you. Review them when you like.", quotes: [],
                          ui: NoticeUi(boxSays: false, above: [], notes: [], pages: [], review: "Review"), onReview: {})
            }
        }
    }
    func testChat() async throws {
        try XCTSkipIf(folder == nil, "lab pictures only when FERB_LAB_SHOTS is set")
        let m = rig.model()
        func row(_ r: ChatRow) -> some View { ChatRowView(model: m, row: r, today: 0, olderLoading: false) }
        write("phonechat.lines--live-line") {
            chat {
                OwnerBubble("Find a venue for the offsite: twelve people, within an hour of London, on the 14th")
                row(.line(key: "l", text: "Choosing what to check first", quotes: [], live: true))
            }
        }
        write("phonechat.lines--small-words") {
            chat {
                OwnerBubble("Summarise the school newsletter")
                FerbBubble("Sports day moved to Friday 20 June; bring a packed lunch.")
                row(.small(key: "e:draft", text: "Draft · still responding", amber: false))
                row(.small(key: "e:status", text: "Delivered, with parts not done", amber: true))
            }
        }
        write("phonechat.owner--not-sent") {
            chat {
                OutboxRow(model: m, item: OutboxItem(id: "o-1", text: "Move my 3 pm to Thursday", createdAt: "2026-11-14T06:00:00Z",
                                                     state: "failed", waitingFor: nil, reason: nil, tried: true, attachments: [], replyTo: nil))
            }
        }
        write("phonechat.reply--sent-and-lit") {
            chat {
                FerbBubble("It’s at 10 am. Wednesday has 9:30 or 2:15 free; which one?")
                OwnerBubble("The 9:30, please", quote: QuoteShown(line: "It’s at 10 am. Wednesday has 9:30 or 2:15 free; which one?", label: "Quote"))
                    .bubbleReply(nil, lit: true)
            }
        }
        write("phonechat.macneed--still-reaching") {
            chat { OwnerBubble("What did I ask you yesterday?") }
                .overlay(alignment: .top) { MacNeedCard(need: .lapsed, busy: true, onUnlock: {}, stillReaching: true).padding(.top, 60) }
        }
        write("phonechat.macneed--after-12-hours") {
            chat { OwnerBubble("What did I ask you yesterday?") }
                .overlay(alignment: .top) { MacNeedCard(need: .lapsed, busy: false, onUnlock: {}).padding(.top, 60) }
        }
        write("phonechat.toasts--stack-open") {
            chat {
                OwnerBubble("Keep an eye on the flight price")
                AlertStackCard(rows: [.init(id: "a", words: "The flight to Lisbon dropped to $212."),
                                      .init(id: "b", words: "Your parcel is out for delivery."),
                                      .init(id: "c", words: "Sam replied to your email.")], countLabel: "3 alerts")
            }
        }
        write("phonechat.answers--sites-and-files") {
            chat {
                OwnerBubble("Find last year’s tax return")
                FerbBubble("Found it in Documents/Tax. It’s the one you filed on 28 January.")
                FerbCard(padding: 12) {
                    VStack(spacing: 0) {
                        TaskFileLine(name: "Statement November 2026.pdf", state: .getting(0.44, "1.1 of 2.5 MB"))
                        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                        TaskFileLine(name: "Tax return 2025.pdf", state: .paused(0.62))
                        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                        TaskFileLine(name: "P60 2025.pdf", state: .onMac("On your Mac in Documents/Tax"))
                        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                        TaskFileLine(name: "Receipts.zip", state: .problem("Couldn’t get it: it was moved on the Mac. Ask FERB to find it again."))
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
        // FERB's words as blocks (IC-G12): headings and lists, code, a table and links
        func rich(_ ask: String, _ blocks: [FerbDesign.RichBlock], hour: Double = 12.5, name: String) {
            write(name, hour: hour) {
                chat {
                    OwnerBubble(ask)
                    FerbRichBubble { RichBlocksView(blocks, look: .onBlack, key: name) }
                }
            }
        }
        rich("Plan a quiet weekend in the Cotswolds", [
            .heading(2, [RichRun("Saturday")]),
            .item(marker: "•", level: 0, [RichRun("Walk from "), RichRun("Bourton", bold: true), RichRun(" to the Slaughters, about two hours, flat.")]),
            .item(marker: "•", level: 0, [RichRun("Lunch at the Old Mill; they take bookings until noon.")]),
            .heading(2, [RichRun("Sunday")]),
            .item(marker: "1.", level: 0, [RichRun("Market in Stow from 9.")]),
            .item(marker: "2.", level: 0, [RichRun("Train back from Moreton at 4:12.")]),
        ], name: "phonechat.ferb--rich")
        rich("How do I make the Mac stop sleeping while it downloads?", [
            .paragraph([RichRun("Run this in Terminal; it keeps the Mac awake until the download finishes:")]),
            .code("caffeinate -i -w $(pgrep -n curl)", language: "Terminal"),
            .paragraph([RichRun("It stops by itself when "), RichRun("curl", code: true), RichRun(" ends.")]),
        ], hour: 17.5, name: "phonechat.ferb--rich-code")
        rich("Compare the three standing desks", [
            .paragraph([RichRun("All three fit your desk space. The "), RichRun("Flexispot E7", bold: true), RichRun(" is the best value.")]),
            .table(header: [[RichRun("Desk")], [RichRun("Price")], [RichRun("Delivery")]], rows: [
                [[RichRun("Flexispot E7")], [RichRun("$399")], [RichRun("2 days")]],
                [[RichRun("Fully Jarvis")], [RichRun("$549")], [RichRun("5 days")]],
                [[RichRun("IKEA Bekant")], [RichRun("$375")], [RichRun("8 days")]],
            ]),
            .paragraph([RichRun("Prices from "), RichRun("flexispot.co.uk", link: "https://flexispot.co.uk"), RichRun(" and two others.")]),
        ], hour: 23, name: "phonechat.ferb--rich-table-and-links")
        // Results as things (IC-G9), from the card words the Mac sends (invented here)
        let sixPM = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_797_000_000))!
        let thu = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_796_947_200))!
        func result(_ ask: String, _ title: String, _ card: ResultShown) -> some View {
            chat {
                OwnerBubble(ask)
                RequestSamples.slip(title, .done, outcome: AnyView(ResultCardView(card).environment(\.inSlip, true).environment(\.onFerb, true)))
            }
            .environment(\.cardClock, sixPM.addingTimeInterval(-3600 * 3))
        }
        write("re.phone.results--a-reminder") {
            result("Remind me to call Sam at 6.", "A reminder", .reminder(timer: false, title: "Call Sam", words: nil, due: "Today at 6:00 PM",
                                                                          repeats: false, countdown: nil, at: sixPM))
        }
        // the Mac's Undo under a result (e3 §12a), after it (the Mac's words with Put it back), and once it can't go back
        let um = rig.model()
        let callSam = ResultShown.reminder(timer: false, title: "Call Sam", words: nil, due: "Today at 6:00 PM", repeats: false, countdown: nil, at: sixPM)
        func undoable(_ t: UndoTarget, _ ask: String = "Remind me to call Sam at 6.", _ card: ResultShown? = nil, title: String = "A reminder") -> some View {
            chat {
                OwnerBubble(ask)
                RequestSamples.slip(title, .done, outcome: AnyView(
                    UndoableCard(model: um, card: card ?? callSam, target: t).environment(\.inSlip, true).environment(\.onFerb, true)))
            }
            .environment(\.cardClock, sixPM.addingTimeInterval(-3600 * 3))
        }
        let rem = UndoTarget("u-timer-rem-1")
        write("re.phone.results--a-reminder-with-undo") { undoable(rem) }
        await um.undo(rem).value
        write("re.phone.results--a-reminder-undone") { undoable(rem) }
        let wentOff = UndoTarget("u-timer-rem-2")
        rig.phone.undoNow[wentOff.id] = UndoState(id: wentOff.id, state: "gone", words: nil, why: "Nothing to take back: it has gone off.")
        await um.askUndos([wentOff.id])?.value
        write("re.phone.results--a-reminder-no-longer-possible") {
            undoable(wentOff, "Remind me to call Maya about Thursday at 6:30.",
                     .reminder(timer: false, title: "Call Maya about Thursday", words: nil, due: "Today at 6:30 PM", repeats: false, countdown: nil,
                               at: sixPM.addingTimeInterval(1800)))
        }
        // a schedule's Undo stays signed (e3 §13a, PHN-892): Face ID's mark on it, where a reminder's has none
        write("re.phone.results--an-event,-changed-with-undo") {
            undoable(UndoTarget("u-schedule-sch-1"), "Move parents\u{2019} evening to 6.",
                     .event(meta: "Schedule changed", symbol: "calendar", what: "Parents\u{2019} evening", day: "Thursday", time: "6:00 PM", repeats: false,
                            rule: nil, changes: ["Was: Thursday at 5:40 PM", "Now: Thursday at 6:00 PM"], countdown: nil, at: thu),
                     title: "Parents\u{2019} evening")
        }
        write("re.phone.results--a-timer") {
            result("Set a tea timer for 4 minutes.", "Tea timer", .event(meta: "Timer set", symbol: "timer", what: "Tea", day: nil, time: nil, repeats: false,
                                                                          rule: nil, changes: [], countdown: CountdownShown(at: sixPM.addingTimeInterval(-3600 * 3 + 192), caption: "", dueCaption: ""), at: nil))
        }
        write("re.phone.results--an-event,-changed") {
            result("Move parents’ evening to 6.", "Parents’ evening", .event(meta: "Schedule changed", symbol: "calendar", what: "Parents’ evening", day: "Thursday",
                                                                              time: "6:00 PM", repeats: false, rule: nil,
                                                                              changes: ["Was: Thursday at 5:40 PM", "Now: Thursday at 6:00 PM"], countdown: nil, at: thu))
        }
        write("re.phone.results--schedules") {
            result("What runs on a schedule?", "2 schedules", .schedules(meta: "2 schedules", rows: [
                ScheduleShown(name: "Morning news", rule: "Every day at 8:00 AM", state: nil, day: "Tomorrow", time: "8:00 AM"),
                ScheduleShown(name: "Plant check", rule: "Every Sunday", state: nil, day: "Sun", time: "10:00 AM"),
            ]))
        }
        write("re.phone.results--a-payment") {
            result("Pay the electricity bill.", "Electricity bill", .payment(title: "Northgrid Energy", site: "northgrid.example", savedCard: "Everyday card", amount: "$84.20",
                                                                             receipt: "https://northgrid.example/receipt"))
        }
        // the worker's booking (e3 §11a): the lab's BookingThing, from the card's place, when, detail, foot and address
        let thu8 = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_796_947_200))!
        let booking = ResultShown.booking(place: "Lantern Kitchen", at: thu8,
                                          lines: [Present.clock(thu8) + " \u{00B7} table for four", "Under your name \u{00B7} 4 Mill Lane"],
                                          directions: Present.directions("4 Mill Lane"))
        write("re.phone.results--a-booking") { result("Find a table for four on Thursday at 8, near the office, and book it.", "A table for Thursday", booking) }
        write("re.phone.results--a-booking-night", hour: 22.5) {
            result("Find a table for four on Thursday at 8, near the office, and book it.", "A table for Thursday", booking)
        }
        // the worker's call, refund, comparison and list (e3 §11a) as the Mac lab's things, at the phone's width
        write("re.thing.sent--a-call") {
            result("Call Lantern Kitchen and move Thursday to 8:30.", "Call Lantern Kitchen",
                   .call(initials: "L", title: "Moved to 8:30 PM", line: "Called Lantern Kitchen \u{00B7} they said yes"))
        }
        write("re.thing.paid--a-refund") {
            result("Ask Northgrid to refund the double charge.", "Refund from Northgrid",
                   .refund(title: "Northgrid Energy", amount: "$84.20", line: "To your Everyday card \u{00B7} in 3 to 5 days",
                           reason: "The November bill was charged twice", email: URL(string: "https://northgrid.example/refund")))
        }
        func runs(_ t: String) -> [FerbDesign.RichRun] { [FerbDesign.RichRun(t)] }
        let deskTable = FerbDesign.RichBlock.table(header: ["", "Arc Desk", "Riser Two", "Oakline"].map(runs), rows: [
            ["Price", "$519", "$389", "$629"], ["Height", "64\u{2013}129 cm", "71\u{2013}121 cm", "62\u{2013}127 cm"], ["Motors", "Two", "One", "Two"],
            ["Noise", "Quiet", "Hums", "Quiet"], ["Warranty", "10 years", "5 years", "15 years"]].map { $0.map(runs) })
        let compared = Present.comparing([deskTable], [.comparison(header: [], rows: [], pickColumn: nil, pickRow: nil,
            reason: "I\u{2019}d pick the Arc Desk: two quiet motors and ten years\u{2019} cover for $110 less than the Oakline. The Riser Two is cheapest but hums, and you take calls at your desk.")],
                                         picks: ["Arc Desk"])
        XCTAssertTrue(compared.0.isEmpty, "the table leaves the words")
        write("re.thing.answers--a-comparison") {
            result("Compare three standing desks under $650 for me.", "Three standing desks", compared.1[0])
        }
        // the narrowest iPhone the app runs on (375 pt): each cell still reads whole
        write("re.thing.answers--a-comparison-375", width: 375) {
            result("Compare three standing desks under $650 for me.", "Three standing desks", compared.1[0])
        }
        write("re.thing.answers--a-list") {
            result("What do I need to bring to the lease signing?", "For the lease signing",
                   .list(items: ["The signed lease, both copies", "Sam\u{2019}s deposit cheque", "Your ID for the landlord", "The sign drawings from Maya",
                                 "Keys to the old office"]))
        }
        write("re.phone.results--forgotten") {
            result("Forget my gym address.", "Forgotten", .note(meta: "Forgotten", text: "Gym: 14 Market Street", forgotten: true))
        }
        // Came back as the things they are (PH-G1), with invented things till the Mac sends them (e3 contract §2)
        write("re.phone.home--busy") {
            HomePage(back: [
                HomeRow(kind: .done, title: "Table for four on Thursday", detail: "Lantern Kitchen · 8:00 PM",
                        thing: ThingFace.of(kind: "booking", at: "2026-12-10T20:00:00+05:30", amount: nil, docType: nil)),
                HomeRow(kind: .done, title: "Electricity bill", detail: "Paid to Northgrid Energy",
                        thing: ThingFace.of(kind: "receipt", at: nil, amount: "$84.00", docType: nil)),
                HomeRow(kind: .done, title: "Call Sam", detail: "Today at 6:00 PM",
                        thing: ThingFace.of(kind: "reminder", at: "2026-11-14T18:00:00+05:30", amount: nil, docType: nil)),
                HomeRow(kind: .done, title: "Lease summary.pdf", detail: "2 pages · Documents",
                        thing: ThingFace.of(kind: "document", at: nil, amount: nil, docType: "PDF")),
            ])
        }
        write("phonechat.voice--finishing") {
            RequestSamples.chat { OwnerBubble("Book a table for two at Nori tonight") } foot: {
                PhoneComposer(placeholder: "Add to this", listening: true, listeningText: "Getting your last words…", micState: .finishing)
            }
        }
        // tap to talk (kb PHN-899): the microphone before the tap; listening, its button is the cross, Silk behind the words
        write("tap.phone--idle", hour: 22.5) {
            RequestSamples.chat { OwnerBubble("What’s on my calendar today?") } foot: {
                PhoneComposer(placeholder: "Ask anything…", onMic: {}, micLabel: L.s("voice_speak"))
            }
        }
        write("tap.phone--listening-with-the-cross", hour: 22.5) {
            RequestSamples.chat { OwnerBubble("What’s on my calendar today?") } foot: {
                PhoneComposer(placeholder: "Ask anything…", typed: SpokenSample.heard(at: SpokenSample.Moment.phrase), onMic: {},
                              listening: true, listeningText: L.s("voice_listening"), micLabel: L.s("voice_stop"), micState: .listening,
                              voice: SpokenSample.signal(at: SpokenSample.Moment.phrase))
            }
        }
    }
}
#endif
