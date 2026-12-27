// AlangKit: passkeys, the functions ios_passkey_* of lib/ios.al, with
// AuthenticationServices.  The options come from the server as the JSON of
// WebAuthn Level 3 that lib/passkey.al writes (passkey_register_options,
// passkey_login_options), and the answer goes back to it in the JSON that
// a browser writes (RegistrationResponseJSON, AuthenticationResponseJSON),
// so one server takes the web app and the iOS app alike.
//
// iOS asks for the passkeys of a domain only for an app that the domain
// names: the app has the entitlement com.apple.developer.associated-domains
// with webcredentials:DOMAIN (DOMAIN the RP ID of the options), and the
// site serves /.well-known/apple-app-site-association with the app's
// TEAMID.BUNDLE_ID (passkey_apple_site).  iOS writes the origin
// "https://" + the RP ID into the client data.

import AuthenticationServices
import Foundation
import LocalAuthentication
import UIKit

#if canImport(CAlang)
import CAlang
#endif

/// The JSON of WebAuthn Level 3 for the requests of iOS.
enum AlangPasskeyJSON {
    static func fromB64u(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }

    static func b64u(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// The options of a new passkey (PublicKeyCredentialCreationOptionsJSON).
    struct Creation {
        var rp = ""
        var challenge = Data()
        var user = Data()
        var name = ""
        var display = ""
        var exclude: [Data] = []
        var verification = "preferred"
        var attestation = "none"
    }

    /// The options of a sign-in (PublicKeyCredentialRequestOptionsJSON).
    struct Request {
        var rp = ""
        var challenge = Data()
        var allow: [Data] = []
        var verification = "preferred"
    }

    static func object(_ json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func ids(_ list: Any?) -> [Data]? {
        guard let list = list as? [[String: Any]] else { return list == nil ? [] : nil }
        var out: [Data] = []
        for c in list {
            guard let id = (c["id"] as? String).flatMap(fromB64u) else { return nil }
            out.append(id)
        }
        return out
    }

    static func creation(_ json: String) -> Creation? {
        guard let o = object(json), let rp = o["rp"] as? [String: Any], let user = o["user"] as? [String: Any],
            let id = rp["id"] as? String, let challenge = (o["challenge"] as? String).flatMap(fromB64u),
            let uid = (user["id"] as? String).flatMap(fromB64u), let exclude = ids(o["excludeCredentials"])
        else { return nil }
        var c = Creation()
        c.rp = id
        c.challenge = challenge
        c.user = uid
        c.name = user["name"] as? String ?? ""
        c.display = user["displayName"] as? String ?? c.name
        c.exclude = exclude
        if let sel = o["authenticatorSelection"] as? [String: Any], let v = sel["userVerification"] as? String {
            c.verification = v
        }
        if let a = o["attestation"] as? String { c.attestation = a }
        return c
    }

    static func request(_ json: String) -> Request? {
        guard let o = object(json), let id = o["rpId"] as? String,
            let challenge = (o["challenge"] as? String).flatMap(fromB64u), let allow = ids(o["allowCredentials"])
        else { return nil }
        var r = Request()
        r.rp = id
        r.challenge = challenge
        r.allow = allow
        if let v = o["userVerification"] as? String { r.verification = v }
        return r
    }

    static func text(_ o: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// RegistrationResponseJSON.
    static func registration(id: Data, clientData: Data, attestationObject: Data, attachment: String) -> String {
        var response: [String: Any] = [
            "clientDataJSON": b64u(clientData),
            "attestationObject": b64u(attestationObject),
        ]
        response["transports"] = attachment == "platform" ? ["internal", "hybrid"] : [String]()
        return text([
            "id": b64u(id), "rawId": b64u(id), "type": "public-key", "authenticatorAttachment": attachment,
            "response": response, "clientExtensionResults": [String: Any](),
        ])
    }

    /// AuthenticationResponseJSON.
    static func assertion(id: Data, clientData: Data, authenticatorData: Data, signature: Data, user: Data?, attachment: String) -> String {
        var response: [String: Any] = [
            "clientDataJSON": b64u(clientData),
            "authenticatorData": b64u(authenticatorData),
            "signature": b64u(signature),
        ]
        if let user, !user.isEmpty { response["userHandle"] = b64u(user) }
        return text([
            "id": b64u(id), "rawId": b64u(id), "type": "public-key", "authenticatorAttachment": attachment,
            "response": response, "clientExtensionResults": [String: Any](),
        ])
    }
}

/// The request of a passkey that waits for the user, one at a time.
final class AlangPasskeys: NSObject, ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding
{
    static let shared = AlangPasskeys()
    var controller: ASAuthorizationController?
    var f: Int64 = 0

    /// Its end: f(ok) with text as ios_answer(), once.
    func done(_ ok: Int64, _ text: String) {
        let f = self.f
        self.f = 0
        controller = nil
        if f == 0 { return }
        AlangHost.answerText = text
        ios_call(f, ok)
        AlangHost.answerText = ""
    }

    func begin(_ request: ASAuthorizationRequest?, _ f: Int64, autofill: Bool) {
        // a new request ends the one that waits
        if self.f != 0 {
            controller?.cancel()
            done(0, "AbortError: another passkey request came")
        }
        self.f = f
        guard let request else {
            controller = nil
            DispatchQueue.main.async {
                // unless another request came in the meantime
                if self.f == f && self.controller == nil { self.done(0, "TypeError: the options are not JSON of WebAuthn") }
            }
            return
        }
        let c = ASAuthorizationController(authorizationRequests: [request])
        c.delegate = self
        c.presentationContextProvider = self
        controller = c
        if autofill { c.performAutoFillAssistedRequests() } else { c.performRequests() }
    }

    func cancel() {
        guard f != 0 else { return }
        controller?.cancel()
        done(0, "AbortError: the request was ended")
    }

    static func attachment(_ a: ASAuthorizationPublicKeyCredentialAttachment) -> String {
        a == .crossPlatform ? "cross-platform" : "platform"
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard controller === self.controller else { return }
        if let r = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialRegistration {
            guard let ao = r.rawAttestationObject else {
                done(0, "UnknownError: iOS gave no attestation object")
                return
            }
            done(1, AlangPasskeyJSON.registration(
                id: r.credentialID, clientData: r.rawClientDataJSON, attestationObject: ao,
                attachment: Self.attachment(r.attachment)))
        } else if let a = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion {
            done(1, AlangPasskeyJSON.assertion(
                id: a.credentialID, clientData: a.rawClientDataJSON, authenticatorData: a.rawAuthenticatorData,
                signature: a.signature, user: a.userID, attachment: Self.attachment(a.attachment)))
        } else {
            done(0, "UnknownError: iOS gave a credential that is not a passkey")
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        guard controller === self.controller else { return }
        var name = "UnknownError"
        if let e = error as? ASAuthorizationError {
            switch e.code {
            case .canceled: name = "NotAllowedError"
            case .matchedExcludedCredential: name = "InvalidStateError"
            case .notInteractive: name = "NotAllowedError"
            default: name = "UnknownError"
            }
        }
        done(0, name + ": " + error.localizedDescription)
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        return windows.first { $0.isKeyWindow } ?? windows.first ?? ASPresentationAnchor()
    }
}

private func verification(_ v: String) -> ASAuthorizationPublicKeyCredentialUserVerificationPreference {
    ASAuthorizationPublicKeyCredentialUserVerificationPreference(rawValue: v)
}

@_cdecl("ios_passkey_create")
public func ios_passkey_create(_ options: UnsafePointer<CChar>?, _ f: Int64) {
    var request: ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest?
    if let o = AlangPasskeyJSON.creation(AlangHost.string(options)) {
        let p = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: o.rp)
        let r = p.createCredentialRegistrationRequest(challenge: o.challenge, name: o.name, userID: o.user)
        r.displayName = o.display
        r.userVerificationPreference = verification(o.verification)
        r.attestationPreference = ASAuthorizationPublicKeyCredentialAttestationKind(rawValue: o.attestation)
        r.excludedCredentials = o.exclude.map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0) }
        request = r
    }
    AlangPasskeys.shared.begin(request, f, autofill: false)
}

@_cdecl("ios_passkey_get")
public func ios_passkey_get(_ options: UnsafePointer<CChar>?, _ autofill: Bool, _ f: Int64) {
    var request: ASAuthorizationPlatformPublicKeyCredentialAssertionRequest?
    if let o = AlangPasskeyJSON.request(AlangHost.string(options)) {
        let p = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: o.rp)
        let r = p.createCredentialAssertionRequest(challenge: o.challenge)
        r.userVerificationPreference = verification(o.verification)
        r.allowedCredentials = o.allow.map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0) }
        request = r
    }
    AlangPasskeys.shared.begin(request, f, autofill: autofill)
}

@_cdecl("ios_passkey_cancel")
public func ios_passkey_cancel() {
    AlangPasskeys.shared.cancel()
}

@_cdecl("ios_passkey_ready")
public func ios_passkey_ready(_ f: Int64) {
    // passkeys are there on every iOS of AlangKit; they need a passcode
    // (Face ID, Touch ID or the code alone) to be made
    let locked = LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    DispatchQueue.main.async { ios_call(f, 1 | (locked ? 2 : 0) | 4) }
}
