import AppKit
import SwiftUI
import NotchCore
import FerbKit

// The question band's parts the lab draws beyond its plain lines (re.ask.exact, re.ask.code, re.ask.checks;
// ~/Desktop/ferb-ui-redesign Sources/ExhibitsRAsk/Kit+RAsk.swift): the exact thing drawn as what it is, the payment
// page's picture beside it that opens larger in place, a code's real expiry and the basis opening under the question.

/// The inner surface the exact thing is drawn on: the code box's dark well, "this, to the letter" (the lab's ExactWell).
struct ExactWell<Content: View>: View {
    @ViewBuilder var content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.28), in: Radius.shape(Radius.inner))
    }
}

/// A label and its value, as a receipt or a letter's head sets them (the lab's ExactLine).
struct ExactLine<Value: View>: View {
    var label: String
    var width: CGFloat = 52
    @ViewBuilder var value: Value
    init(_ label: String, width: CGFloat = 52, @ViewBuilder value: () -> Value) {
        self.label = label
        self.width = width
        self.value = value()
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(label).ink(.caption, .faint).frame(width: width, alignment: .leading)
            value
            Spacer(minLength: 0)
        }
    }
}

/// The exact thing, as the daemon describes it (`thing`): a receipt, a letter, the files, the command.
struct ExactThingView: View {
    let thing: ExactThing
    /// The payment page's small picture, when FERB captured it (GATE-579).
    var picture: AnyView? = nil
    var pictureProblem: String? = nil
    /// ORCH-832: the picture's one-time mark with Keep, under the receipt while it is one-time.
    var pictureMark: AnyView? = nil
    @State private var enlarged = false
    @State private var opened = false

    var body: some View {
        switch thing {
        case let .payment(amount, was, payee, site, card, purpose):
            payment(amount: amount, was: was, payee: payee, site: site, card: card, purpose: purpose)
        case let .email(toName, toAddress, from, subject, preview, moreLines, attachments):
            email(toName: toName, toAddress: toAddress, from: from, subject: subject, preview: preview,
                  moreLines: moreLines, attachments: attachments)
        case let .delete(count, size, folder, names, more, kinds, untouched, list):
            delete(count: count, size: size, folder: folder, names: names, more: more, kinds: kinds, untouched: untouched,
                   list: list)
        case let .command(command, app, folder, user):
            ScrollingExact(caption: "The whole command scrolls in its box.") {
                ExactWell { ExactCommandBody(command: command, app: app, folder: folder, user: user) }
            }
        }
    }

    // MARK: A payment (the lab's ExactPayment)

    private func payment(amount: String, was: String?, payee: String, site: String, card: String?, purpose: String?) -> some View {
        ExactWell {
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(amount).ink(.display).monospacedDigit()
                        if let was {
                            // the total changed after he saw it: the old figure struck through beside the new
                            Text(was).ink(.note, .faint).strikethrough(color: Tone.textFaint).monospacedDigit()
                        }
                    }
                    .padding(.bottom, 2)
                    ExactLine("To", width: 34) {
                        HStack(spacing: 6) {
                            if !site.isEmpty { Favicon(site, size: 14) }
                            Text(payee).ink(.note)
                        }
                    }
                    // the card as he saved it, never its digits (ORCH-321)
                    if let card { ExactLine("From", width: 34) { Text(card).ink(.note) } }
                    if let purpose { ExactLine("For", width: 34) { Text(purpose).ink(.note, .dim) } }
                }
                Spacer(minLength: 0)
                if let picture, !enlarged {
                    PageThumbButton(large: false) { enlarged = true } content: { picture }
                }
            }
            .padding(Space.m)
            if let pictureProblem {
                // GATE-579: FERB couldn't take the page's picture: its place says so
                Hairline()
                Text(pictureProblem).ink(.caption, .faint)
                    .padding(.horizontal, Space.m).padding(.vertical, Space.s)
            }
            if let picture, enlarged {
                PageThumbButton(large: true) { enlarged = false } content: { picture }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Space.m).padding(.bottom, Space.m)
                    .transition(.arrive)
            }
            if picture != nil, let pictureMark { pictureMark }
        }
        .animation(Motion.move, value: enlarged)
    }

    // MARK: An email (the lab's ExactEmail)

    private func email(toName: String?, toAddress: String, from: String?, subject: String?, preview: String?,
                       moreLines: Int?, attachments: Int?) -> some View {
        ExactWell {
            VStack(alignment: .leading, spacing: 6) {
                ExactLine("To") {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let toName {
                            Text(toName).ink(.note)
                            Text(verbatim: toAddress).ink(.caption, .dim)
                        } else {
                            Text(verbatim: toAddress).ink(.note)
                        }
                    }
                }
                if let from { ExactLine("From") { Text(verbatim: from).ink(.note, .dim) } }
                if let subject { ExactLine("Subject") { Text(subject).ink(.note) } }
            }
            .padding(.horizontal, Space.m).padding(.top, Space.m).padding(.bottom, Space.s)
            if let preview {
                Hairline()
                Text(preview).ink(.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.m)
                    .frame(height: opened ? nil : 104, alignment: .top)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: opened ? 1 : 0.62),
                                                 .init(color: opened ? .black : .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                let foot = [moreLines.map { $0 == 1 ? "1 more line" : "\($0) more lines" },
                            attachments.map { $0 == 0 ? "no attachments" : ($0 == 1 ? "1 attachment" : "\($0) attachments") }]
                    .compactMap { $0 }.joined(separator: " · ")
                HStack {
                    Text(foot).ink(.caption, .faint)
                    Spacer()
                    if (moreLines ?? 0) > 0 || !opened {
                        Button(opened ? "Show less" : "Read it all") { opened.toggle() }
                            .buttonStyle(.ferb(.quiet, compact: true))
                    }
                }
                .padding(.leading, Space.m).padding(.trailing, Space.xs).padding(.bottom, Space.xs)
            }
        }
        .animation(Motion.move, value: opened)
    }

    // MARK: Files deleted for good (the lab's ExactDelete)

    private func delete(count: Int, size: String?, folder: [String], names: [String], more: Int?, kinds: [String],
                        untouched: String?, list: [String]) -> some View {
        ExactWell {
            HStack(alignment: .top, spacing: Space.m) {
                FannedPages(kinds: Array(kinds.prefix(3)))
                VStack(alignment: .leading, spacing: 3) {
                    Text([count == 1 ? "1 file" : "\(count) files", size].compactMap { $0 }.joined(separator: " · "))
                        .ink(.heading).monospacedDigit()
                    if !folder.isEmpty {
                        HStack(spacing: Space.xs) {
                            ForEach(Array(folder.enumerated()), id: \.offset) { index, name in
                                if index > 0 {
                                    Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold))
                                        .foregroundStyle(Tone.textFaint)
                                }
                                Text(name).ink(.note)
                            }
                        }
                    }
                    if !names.isEmpty {
                        Text(names.joined(separator: ", ") + ((more ?? 0) > 0 ? " and \(more ?? 0) more" : ""))
                            .ink(.caption, .dim)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Space.m)
            if opened, !list.isEmpty {
                Hairline()
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(list.enumerated()), id: \.offset) { _, path in
                            Text(verbatim: path).ink(.caption, .dim).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                }
                .frame(maxHeight: 150)
                .transition(.arrive)
            }
            if untouched != nil || !list.isEmpty {
                Hairline()
                HStack {
                    if let untouched { Text(untouched).ink(.caption, .faint) }
                    Spacer()
                    if !list.isEmpty {
                        Button(opened ? "Hide the list" : "Show the list") { opened.toggle() }
                            .buttonStyle(.ferb(.quiet, compact: true))
                    }
                }
                .padding(.leading, Space.m).padding(.trailing, Space.xs).padding(.vertical, Space.xs)
            }
        }
        .animation(Motion.move, value: opened)
    }
}

/// Three sheets fanned, with their kinds written on them: the files, as files.
private struct FannedPages: View {
    let kinds: [String]
    var body: some View {
        let shown = kinds.isEmpty ? ["", "", ""] : kinds.reversed()
        ZStack {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, kind in
                let at = index + (3 - shown.count)
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Tone.text.opacity([0.55, 0.75, 1][at]))
                    .frame(width: 26, height: 34)
                    .overlay(alignment: .bottom) {
                        Text(kind).font(.system(size: 7, weight: .heavy)).foregroundStyle(.black.opacity(0.7)).padding(.bottom, 4)
                    }
                    .rotationEffect(.degrees([-10, -4, 3][at]))
                    .offset(x: CGFloat(at) * 5)
            }
        }
        .frame(width: 42, height: 42)
        .accessibilityHidden(true)
    }
}

/// A command, to the letter, and where and as whom it runs (the lab's ExactCommand).
struct ExactCommandBody: View {
    let command: String
    var app: String?
    var folder: String?
    var user: String?

    var body: some View {
        Text(verbatim: command)
            .font(.system(size: Ink.note.size, design: .monospaced)).foregroundStyle(Tone.text)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.m).padding(.top, Space.m)
            .padding(.bottom, where_.isEmpty ? Space.m : Space.s)
        if !where_.isEmpty {
            HStack(spacing: Space.s) {
                ForEach(Array(where_.enumerated()), id: \.offset) { index, words in
                    if index > 0 { Text("·").ink(.caption, .faint) }
                    Text(words).ink(.caption, .dim)
                }
            }
            .padding(.horizontal, Space.m).padding(.bottom, Space.m)
        }
    }

    private var where_: [String] {
        [app.map { "In \($0)" }, folder.map { "in \($0)" }, user.map { "as \($0)" }].compactMap { $0 }
    }
}

/// The exact thing in its well, scrolling in a 112-point box that fades at its foot when it is longer than that, never
/// cut off (re.ask.exact "A long command"), with its caption under it.
struct ScrollingExact<Content: View>: View {
    var caption: String?
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0
    static var limit: CGFloat { 112 }

    var body: some View {
        let long = height > Self.limit + 1
        VStack(alignment: .leading, spacing: Space.s) {
            ScrollView(.vertical) {
                content.onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { height = $0 }
            }
            .frame(height: long ? Self.limit : max(height, 1))
            .scrollIndicators(long ? .visible : .hidden)
            .scrollDisabled(!long)
            .mask {
                if long {
                    LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .black.opacity(0.15), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                } else {
                    Rectangle()
                }
            }
            if long, let caption { Text(caption).ink(.caption, .faint) }
        }
    }
}

/// The payment page's picture: small beside the receipt, or larger in place in the well; a click on either changes it,
/// with the glyph that says which (re.ask.exact "The page, larger"; APP-889's popover superseded by APP-1192).
private struct PageThumbButton<Content: View>: View {
    let large: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: large ? nil : 100, height: large ? nil : 76, alignment: .top)
                .frame(maxWidth: large ? .infinity : nil)
                .clipShape(Radius.shape(large ? Radius.chip + 2 : Radius.chip))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 16, height: 16).background(.black.opacity(0.55), in: Circle()).padding(4)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(large ? "Smaller" : "See the page larger")
        .accessibilityLabel("The payment page")
        .accessibilityHint(large ? "Makes it small again" : "Shows it larger")
    }
}

/// The payment page's one-time picture (GATE-579), drawn at whatever size its place gives it; until it comes, a quiet
/// placeholder; if it never comes, its line (PaymentPictures.notShown).
struct PaymentThumb: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var pictures: PaymentPictures
    let approval: DaemonApproval

    var body: some View {
        Group {
            if let image = pictures.images[approval.id] {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else if let missing = pictures.missing[approval.id] {
                Text(missing).ink(.caption, .faint).padding(Space.xs)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Tone.fill1)
            } else {
                Tone.fill1.overlay(Spinner(size: 10, color: Tone.textDim)).accessibilityLabel("Loading the payment page")
            }
        }
        .onAppear { pictures.load(approval) }
    }
}

/// The question with the info icon on its baseline; code's line on whose value it is opens under the question, in
/// place, while the pointer is on the icon or after a click on it (re.ask.checks "Why it counts as yours", T-1346).
struct QuestionBasisInPlace<Line: View>: View {
    @ObservedObject var model: NotchModel
    let text: String
    let line: Line
    @State private var hovering = false
    @State private var kept = false

    var body: some View {
        let shown = hovering || kept
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                line
                Button { kept.toggle() } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(shown ? Tone.text : Tone.textFaint)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .ferbHover(pointing: true, label: "basis") { hovering = $0 }
                .accessibilityLabel("Why FERB counts this as yours")
                .accessibilityValue(text)
            }
            if shown {
                Text(text).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.s).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Tone.floating, in: Radius.shape(Radius.inner))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                    .transition(.arrive)
            }
        }
        .animation(Motion.enter, value: shown)
        .onChange(of: model.expanded) { _, expanded in if !expanded { hovering = false; kept = false } }
    }
}

/// A question's picture without a receipt to sit beside (re.ask.exact, the lab's thumbnail): 100×76 at the band's
/// leading edge, larger in place on a click, smaller on another; a picture FERB couldn't capture is its line.
struct QuestionPicture: View {
    @ObservedObject var model: NotchModel
    let approval: DaemonApproval
    @State private var enlarged = false

    var body: some View {
        Group {
            if let problem = approval.pictureProblem {
                Text(problem).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: 0) {
                        PageThumbButton(large: enlarged) { enlarged.toggle() } content: {
                            PaymentThumb(model: model, pictures: model.paymentPictures, approval: approval)
                        }
                        if !enlarged { Spacer(minLength: 0) }
                    }
                    QuestionPictureMark(pictures: model.paymentPictures, approval: approval)
                        .frame(maxWidth: enlarged ? .infinity : 240, alignment: .leading)
                }
            }
        }
        .animation(Motion.move, value: enlarged)
    }
}

/// ORCH-832: a question's one-time picture: its "One-time" mark with Keep (check pictures too), gone once kept.
struct QuestionPictureMark: View {
    @ObservedObject var pictures: PaymentPictures
    let approval: DaemonApproval
    /// In a receipt's well: under a hairline, with the well's insets.
    var inWell = false

    var body: some View {
        if pictures.isOneTime(approval) {
            let mark = OneTimeMark(keeping: pictures.keeping.contains(approval.id)) { pictures.keepPicture(approval) }
            if inWell {
                VStack(spacing: 0) {
                    Hairline()
                    mark.padding(.horizontal, Space.m).padding(.vertical, Space.xs)
                }
            } else {
                mark
            }
        }
    }
}
