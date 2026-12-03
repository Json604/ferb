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

    public init(title: String, text: String, google: String, apple: String, footnote: String, line: String? = nil,
                working: Bool = false, insets: PhoneInsets = .lab, onGoogle: (() -> Void)? = nil, onApple: (() -> Void)? = nil,
                notice: Bool = false, googlePhase: ActionPhase = .idle, applePhase: ActionPhase = .idle) {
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
            if let line, !busy { PaperLine(line, working ? .working : (notice ? .info : .problem)) }
            // each provider's own logo (owner kb APP-1140), the same on every app
            SignInButton(provider: .google, title: google, phase: googlePhase, onClick: working ? nil : onGoogle)
                .unavailable(applePhase != .idle)
            SignInButton(provider: .apple, title: apple, phase: applePhase, onClick: working ? nil : onApple)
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
