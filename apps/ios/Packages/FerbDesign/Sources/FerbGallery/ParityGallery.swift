import FerbDesign
import SwiftUI

// The Bundle 1 parity set (kb T-1369): each state the coordinator lays beside Android's picture of the same name, one
// phone a picture, noon unless the name says night, the lab's own invented words. Drawn from FerbDesign's pieces as the
// app lays them out; the app-only states (the question kinds, Files' folder, the sheets the app draws itself, the
// toasts' marks) are drawn by FerbAppTests' ParityShotsTests into the same folder.

public enum ParityGallery {
    typealias G = RedesignGallery

    static func noon<P: View>(_ mark: LinkMark = .direct, @ViewBuilder _ page: () -> P) -> AnyView { G.phone(G.noon, mark: mark, page) }

    static func chatPage<Rows: View, Foot: View>(waiting: Bool = false, @ViewBuilder rows: () -> Rows, @ViewBuilder foot: () -> Foot) -> some View {
        RequestSamples.chat(waiting: waiting, rows: rows, foot: foot)
    }

    static let terminalBox = "Lantern Kitchen · Thu 10 Dec, 8 PM · Everyday card"

    static func sheetOver<P: View, S: View>(_ mark: LinkMark = .direct, @ViewBuilder page: () -> P, @ViewBuilder sheet: () -> S) -> AnyView {
        AnyView(PhoneScreen(moment: .lab(G.noon), insets: .lab, glide: false, sheet: sheet, page: page)
            .environment(\.connection, Connection(mark: mark, label: "Connected", onClick: {})))
    }

    static func tile(_ name: String, _ size: String) -> AttachmentChip {
        AttachmentChip(name, detail: size, removeLabel: "Remove \(name)", onRemove: {})
    }

    static var macDirect: some View {
        MacPage(link: .direct, ownRelay: nil, settingsDetail: "Each change asks for Face ID", waiting: nil, onTab: { _ in }, onProfile: {},
                terminal: ("Terminal", "Opening it asks for Face ID"))
    }

    static let running = WorkTask(id: "t1", title: "Compare standing desks", line: "Comparing price and delivery")

    public static var all: [(String, AnyView)] {
        var out: [(String, AnyView)] = []
        // re.phone.request
        out.append(("re.phone.request--working", noon { RequestSamples.working }))
        out.append(("re.phone.request--needs-you", noon { RequestSamples.needsYou() }))
        out.append(("re.phone.request--needs-you-night", G.phone(G.night) { RequestSamples.needsYou() }))
        out.append(("re.phone.request--answering", noon { RequestSamples.needsYou(phase: .working("Sending your answer…")) }))
        out.append(("re.phone.request--answered", noon {
            chatPage {
                OwnerBubble(RequestSamples.ask)
                RequestSamples.slip("A table for Thursday", .working(done: 2, total: 4, line: "Holding the table"), sites: RequestSamples.sites, picture: true)
            } foot: {
                AskDock(answered: "Hold it", answeredWords: "You answered:") { EmptyView() } field: {
                    PhoneComposer(placeholder: "Ask anything…", onStop: {}, docked: true)
                }
            }
        }))
        if let done = G.all.first(where: { $0.0 == "re.phone.request--done-noon" }) { out.append(("re.phone.request--done", done.1)) }
        // re.phone.parts
        for (from, to) in [("re.phone.parts--running-noon", "re.phone.parts--running"), ("re.phone.parts--a-part-couldnt-noon", "re.phone.parts--a-part-couldnt"),
                           ("re.phone.parts--paused-noon", "re.phone.parts--paused"),
                           ("re.phone.home--busy-noon", "re.phone.home--busy"), ("re.phone.home--needs-you-noon", "re.phone.home--needs-you"),
                           ("re.phone.home--loading-noon", "re.phone.home--loading"), ("phonemore.tasks--three-groups-noon", "phonemore.tasks--three-groups"),
                           ("phonemore.mac--connected-directly-noon", "phonemore.mac--connected-directly"),
                           ("phonemore.sheet.phone--top-noon", "phonemore.sheet.phone--top"),
                           ("phone.signin--resting-noon", "phone.signin--resting"), ("phone.pair--wrong-code-noon", "phone.pair--wrong-code"),
                           ("phone.unlock--face-id-noon", "phone.unlock--resting"), ("phone.firstrun--four-asks-noon", "phone.firstrun--four-asks"),
                           ("phonemore.files--places-and-recent-noon", "phonemore.files--places")] {
            if let v = G.all.first(where: { $0.0 == from }) { out.append((to, v.1)) }
        }
        out.append(("re.phone.parts--delivered-with-gaps", G.phone(G.night) {
            chatPage {
                OwnerBubble("Cancel my gym and the magazine")
                RequestSamples.slip("Cancel the subscriptions", .done, parts: [
                    PlanPart(kind: .done, title: "Cancel the magazine", rich: RichBlock.plain("Cancelled from next month."), display: "done"),
                    PlanPart(kind: .done, title: "Cancel the gym", rich: RichBlock.plain("I drafted the letter; the gym only cancels in person or by post."),
                             notes: [PartNote(label: "Not done: ", text: "the letter still needs your signature.", tone: .amber)], display: "gaps"),
                ], foot: ["Delivered, with parts not done"])
            } foot: { PhoneComposer(placeholder: "Add to this") }
        }))
        out.append(("re.phone.home--quiet", noon {
            HomePage(temporary: TemporaryToggle(on: false, label: "Temporary chat") {}, texts: HomeTexts(greeting: "Good morning", subline: "Nothing needs you.", placeholder: "Ask anything…"),
                     back: [HomeRow(kind: .done, title: "Morning brief", detail: "Three lines today")])
        }))
        // what he gives: the lab's 64 pt tiles in one row (the owner's choice, 2026-12-03)
        out.append(("re.phone.given--composer-with-files", noon {
            chatPage {
                FerbBubble("Booked. Lantern Kitchen, Thursday at 8 pm, a table for four.").frame(maxWidth: .infinity, alignment: .leading)
            } foot: {
                PhoneComposer(placeholder: "Add a note or just send", typed: "Check the lease allows a sign outside.", onSend: {}, onAttach: {},
                              attachments: AnyView(AttachmentRow {
                                  tile("Autumn menu.pdf", "220 KB")
                                  tile("Site photo.jpg", "3.2 MB")
                                  tile("Lease agreement.pdf", "2.1 MB")
                              }), sendable: true)
            }
        }))
        out.append(("re.phone.given--sent-with-files", noon {
            chatPage {
                FilesMessage(files: [(name: "Lease agreement.pdf", detail: "2.1 MB", thumbnail: nil), (name: "Site plan.pdf", detail: "640 KB", thumbnail: nil)],
                             text: "Everything from the site visit. Which room fits twelve?", status: "Sending to your Mac · 62%", bad: false,
                             actions: [("Cancel", {})], quiet: ["Cancel"], working: true, fraction: 0.62)
            } foot: {
                PhoneComposer(placeholder: "Ask anything…")
            }
        }))
        out.append(("phonechat.owner--on-its-way", noon {
            chatPage {
                OwnerBubble("Book a cab to the airport for 6 am").opacity(0.75)
                HStack(spacing: 7) { StatusChip("Sending…", mark: .working) }.frame(maxWidth: .infinity, alignment: .trailing)
            } foot: { PhoneComposer(placeholder: "Ask anything…") }
        }))
        out.append(("phonechat.workrow--out-of-sight", noon {
            chatPage {
                OwnerBubble("What’s on my calendar today?")
                FerbBubble("Two things: the design review at 4, and a call with the bank at 6:30.").frame(maxWidth: .infinity, alignment: .leading)
            } foot: {
                ActiveWorkRow(words: .of(active: 1, paused: 0, kept: 0), running: true, tasks: [running], onPicture: { _ in }, onMore: {}, onViewTasks: {})
                PhoneComposer(placeholder: "Ask anything…", onStop: {})
            }
        }))
        out.append(("phonechat.composer--stop", noon { RequestSamples.working }))
        out.append(("phonechat.voice--listening", noon {
            chatPage {
                OwnerBubble("What’s on my calendar today?")
            } foot: {
                PhoneComposer(placeholder: "Ask anything…", typed: SpokenSample.heard(at: SpokenSample.Moment.phrase), listening: true,
                              listeningText: "Listening…", micState: .listening, voice: SpokenSample.signal(at: SpokenSample.Moment.phrase))
            }
        }))
        // Silk on the phone (voice.phone · In the composer): at the loudest of the sample's first phrase, noon and night
        for (name, hour) in [("voice.phone--in-the-composer", G.noon), ("voice.phone--in-the-composer-night", G.night)] {
            out.append((name, G.phone(hour) {
                chatPage {
                    EmptyView()
                } foot: {
                    PhoneComposer(placeholder: "Ask anything…", typed: SpokenSample.heard(at: SpokenSample.Moment.phrase), listening: true,
                                  listeningText: "Listening…", micState: .listening, voice: SpokenSample.signal(at: SpokenSample.Moment.phrase))
                }
            }))
        }
        out.append(("phonechat.voice--listening-before-words", noon {
            chatPage {
                OwnerBubble("What’s on my calendar today?")
            } foot: {
                PhoneComposer(placeholder: "Ask anything…", listening: true, listeningText: "Listening…", micState: .listening, voice: .silent)
            }
        }))
        out.append(("phonechat.voice--pressed", noon {
            chatPage {
                OwnerBubble("What’s on my calendar today?")
            } foot: {
                PhoneComposer(placeholder: "Ask anything…", listening: true, listeningText: "Getting ready…", micState: .readying, voice: .silent)
            }
        }))
        out.append(("voice.phone--silent", noon {
            chatPage { EmptyView() } foot: {
                PhoneComposer(placeholder: "Ask anything…", listening: true, listeningText: "Listening…", micState: .listening, voice: .silent)
            }
        }))
        // the one toast: an alert, done (a tick), a problem (a red dot)
        for (name, kind, words) in [("phonechat.toasts--alert", ToastKind.alert(1), "Your Mac’s disk is nearly full."),
                                    ("phonechat.toasts--done", ToastKind.done, "FERB stopped. Lift the stop in FERB on your Mac when you want it to go on."),
                                    ("phonechat.toasts--problem", ToastKind.failed, "That didn’t start. Try again in a moment.")] {
            out.append((name, noon {
                chatPage {
                    OwnerBubble("What’s on my calendar today?")
                } foot: {
                    PhoneToast(words, kind: kind, onDismiss: {})
                    PhoneComposer(placeholder: "Ask anything…")
                }
            }))
        }
        // the Mac tab
        out.append(("phonemore.mac--shared-relay", G.phone(G.noon, mark: .sharedRelay) {
            // the app's arguments (MacView): the relay row first, titled as the path, what works there under it
            MacPage(link: .relay, ownRelay: nil, settingsDetail: "Each change asks for Face ID", waiting: nil, onTab: { _ in }, onProfile: {},
                    terminal: ("Terminal", "Opening it asks for Face ID"), relayRow: ("Through the shared relay", "What works here, and why"))
        }))
        out.append(("phonemore.mac--cant-be-reached", G.phone(G.noon, mark: .unreachable) {
            // the app's arguments while the Mac can't be reached: the status between tries, the link's own words as the
            // note, Stop everything dimmed with why
            MacPage(link: .offline, ownRelay: nil, settingsDetail: "Each change asks for Face ID",
                    status: "Can’t be reached right now. Trying again in a moment.", note: "Your Mac can’t be reached right now.",
                    waiting: nil, onTab: { _ in }, onProfile: {}, terminal: ("Terminal", "Opening it asks for Face ID"),
                    unreachable: "Needs your Mac to be reachable")
        }))
        out.append(("phonemore.mac--connecting", G.phone(G.noon, mark: .connecting) {
            MacPage(link: .connecting, ownRelay: nil, settingsDetail: "Each change asks for Face ID", status: "Connecting…", waiting: nil,
                    onTab: { _ in }, onProfile: {}, terminal: ("Terminal", "Opening it asks for Face ID"))
        }))
        out.append(("phonemore.sheet.stop--resting", sheetOver(page: { macDirect }) {
            Sheet(bottomInset: PhoneInsets.lab.bottom) {
                SheetTitle("Stop everything on your Mac?")
                Text("FERB stops what it is doing on your Mac and starts nothing new until you lift the stop in FERB on your Mac.")
                    .phone(.body, Ink.detail).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                PhonePill("Stop everything", symbol: "stop.fill", look: .red).padding(.top, 18)
                PhonePill("Cancel", look: .grey, height: 48).padding(.top, 8)
            }
        }))
        // the task's short view: Stop asks first
        for (name, asking, stopping) in [("phonemore.sheet.task--running", false, false), ("phonemore.sheet.task--stop-are-you-sure", true, false),
                                         ("phonemore.sheet.task--stopping", false, true)] {
            out.append((name, sheetOver(page: { RequestSamples.working }) {
                Sheet(bottomInset: PhoneInsets.lab.bottom) {
                    SheetTitle("Compare standing desks")
                    TaskShortView(task: running, empty: "Waiting for the first picture…", onWatch: {}, onStop: {}, stopping: stopping, asking: asking,
                                  done: 1, total: 3, count: { "\($0) of \($1)" })
                        .padding(.top, 4)
                }
            }))
        }
        for (name, asking) in [("phonemore.live--watching", false), ("phonemore.live--stop-are-you-sure", true)] {
            out.append((name, AnyView(LivePage(title: "Watch live", placeholder: "Waiting for the first picture…", line: "Comparing price and delivery",
                                               closeTitle: "Close", insets: .lab, onClose: {}, onStop: {}, waiting: true, asking: asking)
                .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height))))
        }
        out.append(("phonemore.sheet.relay--table", sheetOver(.sharedRelay, page: {
            MacPage(link: .relay, ownRelay: nil, waiting: nil)
        }) { RelaySheet(trying: true) }))
        out.append(("phonemore.sheet.settings--switch", sheetOver(page: { macDirect }) {
            SettingsSheet(title: "FERB’s settings",
                          rows: [.toggle(title: "Record window titles", symbol: "eye", on: true, onChange: { _ in }),
                                 .list(title: "Apps FERB ignores", symbol: "lock", detail: "1Password, Banking"),
                                 .list(title: "Sites FERB ignores", symbol: "lock", detail: "None")],
                          groupTitle: "How long FERB keeps records",
                          groupRows: [.value(title: "Activity trail", value: "30 days", onClick: {}), .value(title: "Task traces", value: "14 days", onClick: {}),
                                      .value(title: "Screenshots and evidence", value: "7 days", onClick: {})],
                          note: "Each change asks for Face ID. The lists of apps and sites are changed in FERB on your Mac.")
        }))
        // Terminal
        out.append(("phonemore.terminal.list--sessions", AnyView(PhoneScreen(moment: .lab(G.night), glide: false) { TerminalListPage() })))
        out.append(("phonemore.terminal.session--typing-lost", AnyView(TerminalPage(scrolls: false, lost: "What you typed may not have reached your Mac.",
                                                                                    screen: { TerminalStandIn() }, draft: { EmptyView() })
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height))))
        return out
    }
}
