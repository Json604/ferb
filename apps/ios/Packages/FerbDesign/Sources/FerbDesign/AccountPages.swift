import SwiftUI

// Not from the lab: FERB's account on the phone (owner 2026-11-24, kb PHN-827, PHN-829), built from the pages that are
// (MessagePage's mark and title over the sky, the pairing page's white card at the bottom, its pills and LinkPicture).
// Stateless: the app passes its words and what to do.

/// The sign-in, first after the lock (the redesign's phone.signin): FERB's mark and the welcome on the sky, in one place
/// whatever the card says; in the card the words, the line (a problem in red on its faint wash where the buttons are, a
/// notice in plain grey), Continue with Google and Continue with Apple (the one pressed becomes its own progress with the
/// spinner after its words; the other fades and stops taking taps), and the footnote.
public struct SignInPage: View {
    let title: String
    let text: String
    let google: String
    let apple: String
    let footnote: String
    let line: String?
    let working: Bool
    var insets: PhoneInsets
    var onGoogle: (() -> Void)?
    var onApple: (() -> Void)?
    /// The line is a notice (cancelled, the sign-in ended), not a problem.
    var notice: Bool
    /// Which button's work is under way, and its words.
    var googlePhase: ActionPhase
    var applePhase: ActionPhase
    /// Signed in: "You're signed in as …" as the card's done line, for the moment before the next page.
    var done: String?

    public init(title: String, text: String, google: String, apple: String, footnote: String, line: String? = nil,
                working: Bool = false, insets: PhoneInsets = .lab, onGoogle: (() -> Void)? = nil, onApple: (() -> Void)? = nil,
                notice: Bool = false, googlePhase: ActionPhase = .idle, applePhase: ActionPhase = .idle, done: String? = nil) {
        self.done = done
        self.title = title
        self.text = text
        self.google = google
        self.apple = apple
        self.footnote = footnote
        self.line = line
        self.working = working
        self.insets = insets
        self.onGoogle = onGoogle
        self.onApple = onApple
        self.notice = notice
        self.googlePhase = googlePhase
        self.applePhase = applePhase
    }

    public var body: some View {
        let busy = googlePhase != .idle || applePhase != .idle
        GatePage(insets: insets) {
            SkyHero(title)
        } card: {
            Text(text).phone(.body, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
            // while a button carries the work its words are the line's; otherwise the line stands above the buttons
            if let done { PaperLine(done, .done) } else if let line, !busy { PaperLine(line, working ? .working : (notice ? .info : .problem)) }
            // FERB's black pills with a plain G and a plain apple in the button's own ink (the redesign's phone.signin,
            // kb APP-1192 over APP-1140's logos on the phones)
            MarkPill(title: google, phase: googlePhase, action: working ? nil : onGoogle) { GoogleMark() }
                .unavailable(applePhase != .idle)
            MarkPill(title: apple, phase: applePhase, action: working ? nil : onApple) { AppleMark() }
                .unavailable(googlePhase != .idle)
            Text(footnote).phone(.caption, PhoneTone.onPaperFaint).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Phone first (the redesign's phone.macfirst): signed in, no Mac paired yet. The phone and the Mac as the pairing page
/// draws them; in the card why, the Mac app's address as a row that opens the site, the way on to pairing, who is signed
/// in (a tap opens the account) and "Use another account" (kb PHN-842) as a grey pill that becomes its own progress while
/// it signs out, the pair button fading meanwhile.
public struct MacFirstPage: View {
    let title: String
    let text: String
    let address: String
    let pairTitle: String
    let signedInAs: String?
    let otherTitle: String
    let signingOut: String?
    var insets: PhoneInsets
    var onPair: (() -> Void)?
    var onAccount: (() -> Void)?
    var onOther: (() -> Void)?
    var onAddress: (() -> Void)?

    public init(title: String, text: String, address: String, pairTitle: String, signedInAs: String? = nil, otherTitle: String,
                signingOut: String? = nil, insets: PhoneInsets = .lab, onPair: (() -> Void)? = nil,
                onAccount: (() -> Void)? = nil, onOther: (() -> Void)? = nil, onAddress: (() -> Void)? = nil) {
        self.title = title
        self.text = text
        self.address = address
        self.pairTitle = pairTitle
        self.signedInAs = signedInAs
        self.otherTitle = otherTitle
        self.signingOut = signingOut
        self.insets = insets
        self.onPair = onPair
        self.onAccount = onAccount
        self.onOther = onOther
        self.onAddress = onAddress
    }

    public var body: some View {
        let waiting = signingOut != nil
        GatePage(insets: insets) {
            LinkPicture(kind: .search).padding(.top, 72)
        } card: {
            Text(title).phone(.heading, .black).accessibilityAddTraits(.isHeader)
            Text(text).phone(.body, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer").font(.system(size: 15, weight: .medium))
                Text(address).phone(.strong, .black).textSelection(.enabled)
                Spacer()
                if onAddress != nil {
                    Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .bold)).foregroundStyle(PhoneTone.onPaperDim)
                }
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(PhoneTone.paperFill, in: Capsule())
            .contentShape(Capsule())
            .pressable(onAddress, label: address)
            PhonePill(pairTitle, action: onPair).unavailable(waiting)
            Rectangle().fill(PhoneTone.paperLine).frame(height: 1).padding(.top, 2)
            if let signedInAs {
                Text(signedInAs).phone(.note, PhoneTone.onPaperDim).pressable(waiting ? nil : onAccount, label: signedInAs)
            }
            PhonePill(otherTitle, look: .grey, phase: signingOut.map { .working($0) } ?? .idle, height: PhoneMetric.hitTarget, action: onOther)
        }
    }
}

/// Who is signed in and, under it, "Use another account" (kb PHN-842), centred; while signing out the second line is
/// its pending state (FERB's running mark and `signingOut`). Android's AccountLines.
public struct AccountLines: View {
    let signedInAs: String?
    let other: String
    let signingOut: String?
    var onAccount: (() -> Void)?
    var onOther: (() -> Void)?

    public init(signedInAs: String?, other: String, signingOut: String?, onAccount: (() -> Void)?, onOther: (() -> Void)?) {
        self.signedInAs = signedInAs
        self.other = other
        self.signingOut = signingOut
        self.onAccount = onAccount
        self.onOther = onOther
    }

    public var body: some View {
        VStack(spacing: 2) {
            if let signedInAs {
                Text(signedInAs).phone(.note, Ink.detail).multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .pressable(onAccount, label: signedInAs)
            }
            if let signingOut {
                HStack(spacing: 8) {
                    Mark(kind: .running, size: 16)
                    Text(signingOut).phone(.strong, Ink.detail)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                Text(other).phone(.strong, Ink.black).multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .pressable(onOther, label: other)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A pill with a mark before its words (the lab's MarkPill, ExhibitsPhone/Kit+Phone.swift): the sign-in's Continue with
/// Google / Apple. The pressed one becomes its own progress ("Finishing in your browser" with the spinner after), and
/// "Signed in" with its tick when done.
public struct MarkPill<Mark: View>: View {
    let title: String
    var look: PillLook
    var phase: ActionPhase
    var action: (() -> Void)?
    let mark: Mark

    public init(title: String, look: PillLook = .black, phase: ActionPhase = .idle, action: (() -> Void)? = nil,
                @ViewBuilder mark: () -> Mark) {
        self.title = title
        self.look = look
        self.phase = phase
        self.action = action
        self.mark = mark()
    }

    public var body: some View {
        ZStack {
            switch phase {
            case .idle:
                HStack(spacing: 10) { mark.frame(width: 22, height: 22).accessibilityHidden(true); Text(title) }.transition(.opacity)
            case .working(let words):
                HStack(spacing: 8) { Text(words); Spin(size: 14, color: ink) }.transition(.opacity)
            case .done(let words):
                HStack(spacing: 7) { Tick(size: 14, color: ink); Text(words) }.transition(.opacity)
            case .failed(let words):
                Text(words).transition(.opacity)
            }
        }
        .font(PhoneInk.strong.font)
        .foregroundStyle(ink)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(look == .white ? Color.white : (look == .grey ? PhoneTone.paperFill : Color.black), in: Capsule())
        .animation(KitMotion.quick, value: phase)
        .contentShape(Capsule())
        .pressable(phase == .idle ? action : nil)
        .accessibilityElement(children: .combine)
    }

    private var ink: Color { look == .black ? .white : .black }
}

/// A plain G, for "Continue with Google". Not Google's artwork: a neutral letter in the button's own ink (the lab's
/// GoogleMark).
public struct GoogleMark: View {
    public init() {}
    public var body: some View {
        Text("G").font(.system(size: 19, weight: .bold, design: .rounded))
    }
}

/// A plain apple, for "Continue with Apple". Not Apple's artwork: a whole fruit with a leaf, in the button's ink (the
/// lab's AppleMark).
public struct AppleMark: View {
    public init() {}
    public var body: some View {
        AppleShape().fill(.foreground).padding(1)
    }
}

struct AppleShape: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * w, y: r.minY + y * h) }
        var path = Path()
        path.move(to: p(0.5, 0.34))
        path.addCurve(to: p(0.08, 0.58), control1: p(0.30, 0.22), control2: p(0.06, 0.32))
        path.addCurve(to: p(0.32, 0.98), control1: p(0.10, 0.82), control2: p(0.22, 0.98))
        path.addCurve(to: p(0.5, 0.94), control1: p(0.40, 0.98), control2: p(0.44, 0.94))
        path.addCurve(to: p(0.68, 0.98), control1: p(0.56, 0.94), control2: p(0.60, 0.98))
        path.addCurve(to: p(0.92, 0.58), control1: p(0.78, 0.98), control2: p(0.90, 0.82))
        path.addCurve(to: p(0.5, 0.34), control1: p(0.94, 0.32), control2: p(0.70, 0.22))
        path.closeSubpath()
        var leaf = Path()
        leaf.move(to: p(0.52, 0.28))
        leaf.addQuadCurve(to: p(0.78, 0.02), control: p(0.56, 0.06))
        leaf.addQuadCurve(to: p(0.52, 0.28), control: p(0.76, 0.24))
        path.addPath(leaf)
        return path
    }
}
