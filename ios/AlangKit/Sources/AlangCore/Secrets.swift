// Secrets of the Keychain and files kept out of backups, for an app and
// its extensions: ios_secret_set, ios_secret, ios_secret_drop,
// ios_secret_guard, ios_secret_ask and ios_keep_here of lib/ios.al.  They
// may be called from any thread.
//
// A secret is a generic password of the Keychain, of the service "alang"
// and the account of its name, that this device alone opens and only
// after its first unlock (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly):
// it is in no backup and goes to no other device.  A group is a keychain
// access group of the app's entitlements (keychain-access-groups), which
// the app shares with its extensions; "" is the app's own.
//
// A guarded secret (ios_secret_guard) is one of the app's own that iOS
// gives only after it asked the person (Face ID, Touch ID or the code of
// the device: an access control of userPresence), only while the device
// has a code (WhenPasscodeSetThisDeviceOnly: iOS deletes it when the code
// is taken away).  It carries the label "alang guarded": ios_secret
// never gives its bytes (IOS_GUARDED), and ios_secret_ask has iOS ask
// the person first, with a context of LocalAuthentication that the
// Keychain then takes as the answer to its access control.  The simulator
// does not hold its Keychain to access controls, so there the label and
// the question are all that guard it.

import Foundation
import LocalAuthentication
import Security

#if canImport(CAlang)
import CAlang
#endif

/// The query of the secret name of group.
private func secretQuery(_ name: String, _ group: String) -> [String: Any] {
    var q: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "alang",
        kSecAttrAccount as String: name,
        kSecAttrSynchronizable as String: false,
        kSecUseDataProtectionKeychain as String: true,
    ]
    if !group.isEmpty { q[kSecAttrAccessGroup as String] = group }
    return q
}

@_cdecl("ios_secret_set")
public func ios_secret_set(
    _ name: UnsafePointer<CChar>?, _ data: UnsafePointer<UInt8>?, _ count: Int64, _ group: UnsafePointer<CChar>?
) -> Bool {
    let n = AlangHost.string(name)
    let g = AlangHost.string(group)
    guard !n.isEmpty, count >= 0 else { return false }
    let bytes = data.map { Data(bytes: $0, count: Int(count)) } ?? Data()
    let query = secretQuery(n, g)
    let values: [String: Any] = [
        kSecValueData as String: bytes,
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
        status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
    }
    if status != errSecSuccess { NSLog("alang: ios_secret_set %@: %d", n, status) }
    return status == errSecSuccess
}

/// The label of a guarded secret.
private let guardedLabel = "alang guarded"

/// A context of LocalAuthentication that never asks the person.
private func noQuestion() -> LAContext {
    let c = LAContext()
    c.interactionNotAllowed = true
    return c
}

@_cdecl("ios_secret")
public func ios_secret(
    _ name: UnsafePointer<CChar>?, _ group: UnsafePointer<CChar>?, _ out: UnsafeMutablePointer<UInt8>?,
    _ room: Int64
) -> Int64 {
    let base = secretQuery(AlangHost.string(name), AlangHost.string(group))
    var query = base
    query[kSecReturnData as String] = true
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    // a guarded secret is not asked for here
    query[kSecUseAuthenticationContext as String] = noQuestion()
    var found: CFTypeRef?
    var status = SecItemCopyMatching(query as CFDictionary, &found)
    if status == errSecSuccess, let a = found as? [String: Any] {
        // where the Keychain gave it all the same (the simulator)
        if a[kSecAttrLabel as String] as? String == guardedLabel { return -4 }
        found = a[kSecValueData as String] as CFTypeRef?
        if found == nil { status = errSecItemNotFound }
    }
    if status == errSecInteractionNotAllowed || status == errSecAuthFailed {
        // a guarded one (its label is there without a question), or the
        // device was not unlocked since it started
        var attributes = base
        attributes[kSecReturnAttributes as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        attributes[kSecUseAuthenticationContext as String] = noQuestion()
        var seen: CFTypeRef?
        if SecItemCopyMatching(attributes as CFDictionary, &seen) == errSecSuccess,
            let a = seen as? [String: Any], a[kSecAttrLabel as String] as? String == guardedLabel
        {
            return -4
        }
    }
    switch status {
    case errSecSuccess:
        guard let data = found as? Data else { return -3 }
        if let out, room > 0 {
            data.copyBytes(to: out, count: min(data.count, Int(room)))
        }
        return Int64(data.count)
    case errSecItemNotFound:
        return -1
    case errSecInteractionNotAllowed:
        // before the first unlock after a start of the device
        return -2
    default:
        NSLog("alang: ios_secret: %d", status)
        return -3
    }
}

@_cdecl("ios_secret_guard")
public func ios_secret_guard(_ name: UnsafePointer<CChar>?, _ data: UnsafePointer<UInt8>?, _ count: Int64) -> Bool {
    let n = AlangHost.string(name)
    guard !n.isEmpty, count >= 0 else { return false }
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, &error)
    else {
        NSLog("alang: ios_secret_guard %@: %@", n, "\(error?.takeRetainedValue() as Error?)")
        return false
    }
    let bytes = data.map { Data(bytes: $0, count: Int(count)) } ?? Data()
    let query = secretQuery(n, "")
    // the access control of an item is not changed: a new one
    _ = SecItemDelete(query as CFDictionary)
    var values = query
    values[kSecValueData as String] = bytes
    values[kSecAttrAccessControl as String] = access
    values[kSecAttrLabel as String] = guardedLabel
    let status = SecItemAdd(values as CFDictionary, nil)
    if status != errSecSuccess { NSLog("alang: ios_secret_guard %@: %d", n, status) }
    return status == errSecSuccess
}

@_cdecl("ios_secret_ask")
public func ios_secret_ask(_ name: UnsafePointer<CChar>?, _ reason: UnsafePointer<CChar>?, _ f: Int64) {
    let n = AlangHost.string(name)
    let why = AlangHost.string(reason)
    let answer = { (result: Int64, data: Data?) in
        AlangHost.onMain {
            AlangHost.lend(data ?? Data(), wipe: true) { ios_call(f, result) }
        }
    }
    var query = secretQuery(n, "")
    query[kSecAttrLabel as String] = guardedLabel
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    // is there one?  Its attributes come without a question
    var attributes = query
    attributes[kSecReturnAttributes as String] = true
    attributes[kSecUseAuthenticationContext as String] = noQuestion()
    var seen: CFTypeRef?
    guard !n.isEmpty, SecItemCopyMatching(attributes as CFDictionary, &seen) == errSecSuccess else {
        answer(-1, nil)
        return
    }
    // iOS asks the person; the Keychain takes the context that they
    // answered in, and asks no more
    let context = LAContext()
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why.isEmpty ? " " : why) { ok, failure in
        guard ok else {
            // no code on the device: none is kept either
            answer((failure as? LAError)?.code == .passcodeNotSet ? -1 : 0, nil)
            return
        }
        query[kSecReturnData as String] = true
        query[kSecUseAuthenticationContext as String] = context
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data {
            answer(1, data)
        } else if status == errSecItemNotFound {
            answer(-1, nil)
        } else {
            NSLog("alang: ios_secret_ask %@: %d", n, status)
            answer(0, nil)
        }
    }
}

@_cdecl("ios_secret_drop")
public func ios_secret_drop(_ name: UnsafePointer<CChar>?, _ group: UnsafePointer<CChar>?) -> Bool {
    let status = SecItemDelete(secretQuery(AlangHost.string(name), AlangHost.string(group)) as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
}

@_cdecl("ios_keep_here")
public func ios_keep_here(_ path: UnsafePointer<CChar>?) -> Bool {
    let p = AlangHost.string(path)
    guard !p.isEmpty, FileManager.default.fileExists(atPath: p) else { return false }
    var url = URL(fileURLWithPath: p)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    do {
        try url.setResourceValues(values)
        // what is made in a folder later has the protection of the folder
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: p)
        return true
    } catch {
        NSLog("alang: ios_keep_here %@: %@", p, "\(error)")
        return false
    }
}
