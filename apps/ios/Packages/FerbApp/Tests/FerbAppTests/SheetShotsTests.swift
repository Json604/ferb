#if canImport(UIKit)
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppModel
@testable import FerbAppUI

/// The redesign's sheets as the iPhone draws them (kb APP-1192; phonemore.sheet.*), each state from the model's own
/// values, written to `FERB_SHEETS_SHOTS` as `<screen-id>--<state>.png` to lie beside the lab's pictures of the same
/// names. Not a check: it runs only when the folder is given, and compares nothing.
@MainActor
final class SheetShotsTests: XCTestCase {
    private var folder: URL?
    private var rig: Rig!

    override func setUp() async throws {
        folder = ProcessInfo.processInfo.environment["FERB_SHEETS_SHOTS"].map { URL(fileURLWithPath: $0) }
        rig = Rig()
    }

    override func tearDown() async throws { rig.tearDown() }

    private func write<S: View>(_ name: String, hour: Double = 12.5, @ViewBuilder sheet: () -> S) {
        guard let folder else { return }
        let content = PhoneScreen(moment: .lab(hour), glide: false, sheet: sheet, page: { macPage })
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(PhoneInsets.labSize)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    private var macPage: some View {
        MacPage(link: .direct, ownRelay: nil, settingsDetail: L.bio("settings_note"), waiting: nil,
                terminal: (L.s("terminal_title"), L.bio("terminal_row_detail")))
    }

    private func model(_ link: LinkStatus? = nil) -> AppModel {
        let m = rig.model()
        m.ui.link = link ?? FakePhone.status(.online, paired: true, path: .direct)
        m.ui.mac = MacInfo(name: "Sam's MacBook Pro", pairedAt: "2026-11-02T10:00:00Z", phoneName: nil, uploadFolder: nil, lockOff: nil)
        return m
    }

    private func settingsRows() -> [MacSettingRow] {
        MacSettings.specs.map { spec in
            switch spec.kind {
            case .toggle: MacSettingRow(spec: spec, on: true)
            case .list: MacSettingRow(spec: spec, items: spec.key.hasSuffix("apps") ? ["1Password", "Messages"] : ["bank.example"])
            case .days: MacSettingRow(spec: spec, days: 30)
            }
        }
    }

    func testSheetShots() throws {
        try XCTSkipIf(folder == nil, "sheet pictures only when FERB_SHEETS_SHOTS is set")
        let lab = PhoneInsets.lab
        let none: () -> Void = {}

        // This phone
        var m = model()
        write("phonemore.sheet.phone--top") { ThisPhoneSheet(model: m, insets: lab, close: none, cityOff: none, notificationsOff: { false }) }
        m = model()
        m.ui.said["lock"] = Note("profile_lock_off_note")
        write("phonemore.sheet.phone--face-id-to-open-turned-off") { ThisPhoneSheet(model: m, insets: lab, close: none, cityOff: none, notificationsOff: { false }) }
        m = model()
        m.ui.newKeys = true
        write("phonemore.sheet.phone--face-id-changed") { ThisPhoneSheet(model: m, insets: lab, close: none, cityOff: none, notificationsOff: { false }) }
        m = model()
        m.ui.said["keys"] = Note("keys_registered", L.bioWord())
        write("phonemore.sheet.phone--face-id-changed-done") { ThisPhoneSheet(model: m, insets: lab, close: none, cityOff: none, notificationsOff: { false }) }
        m = model()
        write("phonemore.sheet.phone--notifications-are-off") { ThisPhoneSheet(model: m, insets: lab, close: none, cityOff: none, notificationsOff: { true }) }
        m = model()
        m.ui.said["city"] = Note("city_denied")
        write("phonemore.sheet.phone--city-refused") {
            ThisPhoneSheet(model: m, insets: lab, close: none, cityOff: none, notificationsOff: { false }).environment(\.longSheetAtEnd, true)
        }

        // Account
        m = model()
        write("phonemore.sheet.account--your-account") { AccountSheet(model: m, insets: lab, close: none) }
        write("phonemore.sheet.account--sign-out?") { SignOutSheet(model: m, insets: lab, close: none) }
        write("phonemore.sheet.account--delete-account?") { DeleteAccountSheet(model: m, insets: lab, close: none) }
        m = model()
        m.ui.busy = ["account"]
        write("phonemore.sheet.account--signing-out") { SignOutSheet(model: m, insets: lab, close: none) }
        write("phonemore.sheet.account--deleting") { DeleteAccountSheet(model: m, insets: lab, close: none) }
        m = model()
        m.ui.accountProblem = Note("account_delete_failed")
        write("phonemore.sheet.account--couldn’t-delete") { DeleteAccountSheet(model: m, insets: lab, close: none) }

        // Connection
        for (state, link) in [("connected-directly", FakePhone.status(.online, path: .direct)),
                              ("shared-relay", FakePhone.status(.online, path: .publicRelay)),
                              ("own-relay", FakePhone.status(.online, path: .ownRelay)),
                              ("connecting", FakePhone.status(.connecting, path: .direct)),
                              ("can’t-reach", FakePhone.status(.waiting, path: .direct))] {
            let c = model(link)
            if state == "can’t-reach" { c.ui.linkLost = true }
            write("phonemore.sheet.connection--\(state)") { ConnectionSheetFor(model: c, insets: lab, close: none) }
        }

        // Relay
        write("phonemore.sheet.relay--shared-relay") { RelaySheetFor(model: model(FakePhone.status(.connecting, path: .publicRelay)), insets: lab, close: none) }
        write("phonemore.sheet.relay--trying-for-direct") { RelaySheetFor(model: model(FakePhone.status(.online, path: .publicRelay)), insets: lab, close: none) }
        write("phonemore.sheet.relay--direct-again") { RelaySheetFor(model: model(FakePhone.status(.online, path: .direct)), insets: lab, close: none) }
        write("phonemore.sheet.relay--no-relay-of-your-own") {
            Plain(title: L.s("mac_own_relay_title"), text: L.s("mac_own_relay_none"), insets: lab, close: none) {
                Pill(title: L.s("sheet_done"), kind: .grey, height: 48, onClick: none)
            }
        }

        // Settings
        m = model()
        write("phonemore.sheet.settings--loading") { SettingsView(model: m, insets: lab, close: none) }
        m = model()
        m.ui.said["settings"] = Note("sheet_settings_unreachable")
        write("phonemore.sheet.settings--couldn’t-read") { SettingsView(model: m, insets: lab, close: none) }
        m = model()
        m.ui.settings = settingsRows()
        write("phonemore.sheet.settings--settings") { SettingsView(model: m, insets: lab, close: none) }
        m.ui.busy = ["setting:sense.window_titles"]
        write("phonemore.sheet.settings--saving-a-switch") { SettingsView(model: m, insets: lab, close: none) }
        m.ui.busy = []
        m.ui.said["saved:sense.window_titles"] = Note("sheet_saved")
        write("phonemore.sheet.settings--saved") { SettingsView(model: m, insets: lab, close: none) }
        m = model()
        m.ui.settings = settingsRows()
        write("phonemore.sheet.settings--days") { DaysView(model: m, key: "retention.trace_days", insets: lab) }
        m.ui.said["days:retention.trace_days"] = Note("set_days_invalid")
        write("phonemore.sheet.settings--days:-not-a-number") { DaysView(model: m, key: "retention.trace_days", insets: lab) }
        m.ui.said = [:]
        m.ui.busy = ["setting:retention.trace_days"]
        write("phonemore.sheet.settings--days:-saving") { DaysView(model: m, key: "retention.trace_days", insets: lab) }

        // Stop everything, forget
        m = model()
        let stop = { (m: AppModel) in
            Confirm(title: L.s("stop_all_title"), text: L.s("stop_all_text"), act: L.s("stop_all_yes"), insets: lab,
                    busy: m.ui.busy.contains("stop-all"), working: L.s("sheet_stopping_all"),
                    done: m.ui.said["stop-all"] != nil ? L.s("sheet_stopped") : nil, symbol: "stop.fill", close: none) {}
        }
        write("phonemore.sheet.stop--are-you-sure") { stop(m) }
        m.ui.busy = ["stop-all"]
        write("phonemore.sheet.stop--stopping") { stop(m) }
        m.ui.said["stop-all"] = Note("sheet_stopped")
        write("phonemore.sheet.stop--stopped") { stop(m) }
        let forget = { (busy: Bool, kept: Bool) in
            Confirm(title: L.s("forget_title"), text: L.s("forget_text"), act: L.s("forget_yes"), insets: lab, busy: busy,
                    working: L.s("sheet_forgetting"), done: kept ? L.s("sheet_forgotten") : nil, symbol: "link", close: none) {
                if kept { PaperProblem(L.s("forget_mac_kept")) }
            } onAct: {}
        }
        write("phonemore.sheet.forget--are-you-sure") { forget(false, false) }
        write("phonemore.sheet.forget--forgetting") { forget(true, false) }
        write("phonemore.sheet.forget--mac-out-of-reach") { forget(false, true) }

        // Notifications, voice, help, background
        m = model()
        write("phonemore.sheet.notifications--get-ferb’s-questions-here") { NotifySheet(model: m, insets: lab, explained: none) }
        write("phonemore.sheet.notifications--notifications-are-off") {
            Plain(title: L.s("cant_notify_title"), text: L.s("cant_notify_off"), insets: lab, close: none) {
                Pill(title: L.s("cant_notify_open_settings"), kind: .black, onClick: none)
                Pill(title: L.s("first_run_not_now"), kind: .grey, height: 48, onClick: none)
            }
        }
        write("phonemore.sheet.notifications--while-ferb-is-closed") {
            Plain(title: L.s("background_title"), text: L.s("background_text"), insets: lab, close: none) {
                Pill(title: L.s("sheet_done"), kind: .grey, height: 48, onClick: none)
            }
        }
        write("phonemore.sheet.pairing--pairing-help") {
            Plain(title: L.s("help_title"), text: L.s("help_text"), insets: lab, close: none) {
                Pill(title: L.s("sheet_done"), kind: .grey, height: 48, onClick: none)
            }
        }
        write("phonemore.sheet.pairing--type-the-code") { TypeCode(model: m, insets: lab, close: none) }
        m = model()
        m.ui.said["pair"] = Note("pair_wrong_code")
        write("phonemore.sheet.pairing--wrong-code") { TypeCode(model: m, insets: lab, close: none) }

        // Location
        for (state, said, busy) in [("exact-location", nil, false), ("finding-it", nil, true),
                                    ("sent", "sheet_exact_sent", false), ("not-shared", "sheet_exact_not_shared", false)] as [(String, String?, Bool)] {
            let l = model()
            if let said { l.ui.said["location"] = Note(said) }
            if busy { l.ui.busy = ["location"] }
            write("phonemore.sheet.location--\(state)") { LocationSheet(model: l, requestId: "loc-1", insets: lab) { _ in } }
        }

        // Sites
        write("phonemore.sheet.sites--a-few-sites") {
            SitesSheet(sites: ["octopus.energy", "uswitch.com", "ofgem.gov.uk"], insets: lab, close: none) { _ in }
        }
        write("phonemore.sheet.sites--many-sites") {
            SitesSheet(sites: ["octopus.energy", "britishgas.co.uk", "edfenergy.com", "ovoenergy.com", "uswitch.com", "moneysavingexpert.com",
                               "ofgem.gov.uk", "which.co.uk", "trustpilot.com", "energysavingtrust.org.uk"], insets: lab, close: none) { _ in }
        }

        // How it went (re.phone.request "The trail"), invented sites
        let row = TaskRow(taskId: "t1", name: "Dinner for four", goal: "", status: "done", createdAt: nil, updatedAt: nil, answer: "",
                          stepsDone: 4, stepsTotal: 4)
        let trailSites = [
            TrailSite(site: "tablemap.example", title: nil, took: "Found eleven places within ten minutes of the office", chosen: false, calls: []),
            TrailSite(site: "cityeats.example", title: nil, took: "Three had a table for four at 8", chosen: false, calls: []),
            TrailSite(site: "reviews.example", title: nil, took: "Lantern Kitchen was rated best for groups", chosen: false, calls: []),
            TrailSite(site: "lanternkitchen.example", title: nil, took: "Booked here, under your name", chosen: true, calls: []),
        ]
        let steps = (1...4).map { TrailStep(id: "s\($0)", title: "Step \($0)", state: "done", site: nil, sites: [], line: nil, took: nil, seen: nil) }
        let page = RequestPage(row: row, asked: "Book dinner for four near the office", parts: [], cards: [], fix: nil, stopped: nil,
                               pausedWhy: nil, trail: steps, trailSites: trailSites, sitesSoFar: [])
        write("re.phone.request--the-trail", hour: 17.5) {
            TrailSheet(page: page, loading: false, problem: nil, insets: lab, close: none) { _ in }
        }

        // Insomnia
        m = model()
        write("phonemore.sheet.insomnia--cover-the-screen") { InsomniaSheet(model: m, insets: lab) }
        m.ui.busy = ["insomnia"]
        write("phonemore.sheet.insomnia--starting") { InsomniaSheet(model: m, insets: lab) }
        m.ui.busy = []
        m.ui.said["insomnia"] = Note("insomnia_already")
        write("phonemore.sheet.insomnia--already-on") { InsomniaSheet(model: m, insets: lab) }

        // Night
        write("phonemore.sheet.phone--top-night", hour: 22.5) { ThisPhoneSheet(model: model(), insets: lab, close: none, cityOff: none, notificationsOff: { false }) }
    }

    /// To check: reading, the list, approving and nothing left (MEM-485).
    func testReviewSheetShots() async throws {
        try XCTSkipIf(folder == nil, "sheet pictures only when FERB_SHEETS_SHOTS is set")
        let m = model()
        rig.session.unlocked()
        write("phonemore.sheet.review--reading") { ReviewSheet(model: m, insets: .lab, close: {}) }
        let item = { (id: String, text: String) in ReviewItem(id: id, text: text, note: "", answers: []) }
        let b = { (a: String, l: String) in ReviewButton(answer: a, label: l) }
        m.review.review = MemoryReview(parts: [
            ReviewPart(part: "always_on", title: "Keep in mind always", hint: "Untick anything that isn't right.",
                       groups: [ReviewGroup(title: "", items: [item("a1", "You prefer aisle seats on flights"),
                                                               item("a2", "Your gym is open until 10 PM on weekdays")], all: [])],
                       answers: [b("approve", "Approve"), b("decline", "Decline")], all: []),
            ReviewPart(part: "still_true", title: "Still true?", hint: "",
                       groups: [ReviewGroup(title: "", items: [item("s1", "You work from home on Fridays")], all: [])],
                       answers: [b("yes", "Yes"), b("no", "No")], all: []),
        ], count: 3, all: [b("approve", "Approve all"), b("decline", "Decline all")], some: "Approve {n}", hint: "")
        m.review.toggle("s1")
        write("phonemore.sheet.review--list") { ReviewSheet(model: m, insets: .lab, close: {}) }
        m.ui.busy = ["review"]
        write("phonemore.sheet.review--approving") { ReviewSheet(model: m, insets: .lab, close: {}) }
        m.ui.busy = []
        m.review.review = MemoryReview(parts: [], count: 0, all: [], some: "", hint: "")
        write("phonemore.sheet.review--nothing-to-check") { ReviewSheet(model: m, insets: .lab, close: {}) }
    }
}
#endif
