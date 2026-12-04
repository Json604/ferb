import AuthenticationServices
import FerbAppModel
import FerbDesign
import SwiftUI
import UIKit

/// The system's web sign-in sheet (kb PHN-841): ASWebAuthenticationSession on the site's start page, its
/// callback `ferb-auth://callback` caught by the session (no URL scheme registered by the app), Safari's own sign-ins
/// shared (prefersEphemeralWebBrowserSession = false: Google's page lists the accounts already signed in, as the owner
/// asked). iOS asks "FERB wants to use … to sign in" first for a sheet that shares Safari's sign-ins; that alert is the
/// system's and can't be left out of a shared sheet (SFSafariViewController hasn't shared Safari's cookies since iOS
/// 11). Shown over the key window. Apple uses it only when the system's own Sign in with Apple can't show.
@MainActor
final class SystemWebSignIn: NSObject, WebSignIn, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL, callbackScheme: String) async -> WebSignInResult {
        await withCheckedContinuation { (cont: CheckedContinuation<WebSignInResult, Never>) in
            let done: (URL?, Error?) -> Void = { [weak self] callback, error in
                Task { @MainActor in self?.session = nil }
                if let callback { cont.resume(returning: .callback(callback)); return }
                if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    cont.resume(returning: .cancelled)
                } else {
                    cont.resume(returning: .failed)
                }
            }
            let s: ASWebAuthenticationSession
            if #available(iOS 17.4, *) {
                s = ASWebAuthenticationSession(url: url, callback: .customScheme(callbackScheme), completionHandler: done)
            } else {
                s = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme, completionHandler: done)
            }
            s.prefersEphemeralWebBrowserSession = false
            s.presentationContextProvider = self
            session = s
            if !s.start() {
                session = nil
                cont.resume(returning: .failed)
            }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
        }
    }
}

/// The system's own Sign in with Apple (kb PHN-841): Apple's sheet with Face ID, no web page and no alert. The request
/// asks for the name and email and carries the nonce's SHA-256; Apple's identity token comes back for the site to check
/// (/api/app/apple). Cancel is `.cancelled`; anything else the system can't do is `.failed`, and the web sheet is used.
@MainActor
final class SystemAppleSignIn: NSObject, AppleSignIn, ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding {
    private var pending: CheckedContinuation<AppleSignInResult, Never>?
    private var controller: ASAuthorizationController?

    func authorize(nonceHash: String) async -> AppleSignInResult {
        settle(.cancelled)
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = nonceHash
        let c = ASAuthorizationController(authorizationRequests: [request])
        c.delegate = self
        c.presentationContextProvider = self
        controller = c
        return await withCheckedContinuation { (cont: CheckedContinuation<AppleSignInResult, Never>) in
            pending = cont
            c.performRequests()
        }
    }

    private func settle(_ result: AppleSignInResult) {
        controller = nil
        pending?.resume(returning: result)
        pending = nil
    }

    nonisolated func authorizationController(controller: ASAuthorizationController,
                                             didCompleteWithAuthorization authorization: ASAuthorization) {
        let credential = authorization.credential as? ASAuthorizationAppleIDCredential
        let token = credential?.identityToken.flatMap { String(data: $0, encoding: .utf8) }
        let name = credential?.fullName.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
        MainActor.assumeIsolated {
            guard let token, !token.isEmpty else { return settle(.failed) }
            settle(.credential(identityToken: token, name: name?.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        let cancelled = (error as? ASAuthorizationError)?.code == .canceled
        MainActor.assumeIsolated { settle(cancelled ? .cancelled : .failed) }
    }

    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
        }
    }
}

/// The sign-in page with the app's words (kb PHN-839).
struct SignInView: View {
    let account: AccountModel
    let insets: PhoneInsets

    var body: some View {
        // the button pressed carries the work in its own words (the redesign's phone.signin); a cancelled or ended
        // sign-in is a calm notice, anything else a problem in red
        let notice = account.problem.map { $0.key == "signin_cancelled" || $0.key.hasPrefix("signin_ended") } ?? false
        SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"),
                   apple: L.s("signin_apple"), footnote: L.s("signin_footnote"), line: account.phase == .idle ? account.line : nil,
                   working: account.phase != .idle, insets: insets,
                   onGoogle: { account.signIn(.google) }, onApple: { account.signIn(.apple) }, notice: notice,
                   googlePhase: phase(.google), applePhase: phase(.apple),
                   done: account.signedInAs.map { "You’re signed in as \($0)." })
    }

    /// The pressed pill's own progress, and "Signed in" with its tick the moment it finishes (the redesign's phone.signin).
    private func phase(_ p: FerbAppModel.SignInProvider) -> ActionPhase {
        guard account.provider == p else { return .idle }
        if account.signedInAs != nil { return .done("Signed in") }
        switch account.phase {
        case .idle: return .idle
        case .browser: return .working(L.s("signin_finishing"))
        case .apple: return .working(L.s("signin_finishing_apple"))
        case .finishing: return .working(L.s(p == .apple ? "signin_finishing_apple" : "signin_finishing"))
        }
    }
}

/// "FERB runs on your Mac" with the app's words (kb PHN-841): phone first, signed in, no Mac paired yet. "Use another
/// account" signs out at once, nothing being paired to lose (owner kb PHN-842), with its pending state.
struct MacFirstView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets

    var body: some View {
        let email = model.account.account?.email ?? ""
        MacFirstPage(title: L.s("macfirst_title"), text: L.s("macfirst_text", email),
                     address: L.s("macfirst_site"), pairTitle: L.s("macfirst_pair"),
                     signedInAs: L.s("signin_signed_in_as", email), otherTitle: L.s("account_other"),
                     signingOut: model.signingOut ? L.s("account_signing_out") : nil, insets: insets,
                     onPair: { model.choosePair() }, onAccount: { model.show(.account) }, onOther: { model.signOut() },
                     onAddress: { if let u = URL(string: L.s("mac_app_url")) { UIApplication.shared.open(u) } })
    }
}

/// The account's sheet (This phone → the account's row; the redesign's phonemore.sheet.account): the refresh's calm grey
/// line in a chip above the rows when it couldn't check, who is signed in and how, Sign out (it opens its confirmation),
/// Delete account…; the rows inside the sheet's own margins.
struct AccountSheet: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        let a = model.account
        PaperSheet(L.s("account_title"), insets: insets, onDismiss: close) {
            if a.checkFailed { PaperChipNote(L.s("account_check_failed")) }
            RowStack {
                WrapRow(L.s("account_signed_in_as", a.account?.email ?? ""),
                        detail: AccountModel.providerWords(a.account?.providers ?? []), symbol: "person.crop.circle")
                WrapRow(L.s("account_sign_out"), symbol: "rectangle.portrait.and.arrow.right", onClick: { model.show(.signOut) }) { RowOpens() }
                WrapRow(L.s("account_delete"), symbol: "trash", danger: true, onClick: { model.show(.deleteAccount) })
            }
        }
    }
}

/// Sign out's confirmation (the phone leaves its Mac with it) and Delete account's (the site must delete it first):
/// red pills with their symbols that become "Signing out" / "Deleting your account"; a delete that failed in red above
/// the button to try again (phonemore.sheet.account).
struct SignOutSheet: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        let busy = model.ui.busy.contains("account")
        Confirm(title: L.s("signout_title"), text: L.s("signout_text"), act: L.s("signout_yes"), insets: insets, busy: busy,
                working: L.s("sheet_signing_out"), symbol: "rectangle.portrait.and.arrow.right", close: close) { model.signOut() }
    }
}

struct DeleteAccountSheet: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        let busy = model.ui.busy.contains("account")
        Confirm(title: L.s("delete_title"), text: L.s("delete_text", model.account.account?.email ?? ""), act: L.s("delete_yes"),
                insets: insets, busy: busy, working: L.s("sheet_deleting_account"), symbol: "trash", close: close) {
            if let p = model.ui.accountProblem, !busy { PaperProblem(p.text) }
        } onAct: {
            model.deleteAccount()
        }
        .sensoryFeedback(.error, trigger: model.ui.accountProblem) { _, new in new != nil }
    }
}
