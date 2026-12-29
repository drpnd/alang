// Secrets of the Keychain and files kept out of backups, for an app and
// its extensions: ios_secret_set, ios_secret, ios_secret_drop and
// ios_keep_here of lib/ios.al.  They may be called from any thread.
//
// A secret is a generic password of the Keychain, of the service "alang"
// and the account of its name, that this device alone opens and only
// after its first unlock (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly):
// it is in no backup and goes to no other device.  A group is a keychain
// access group of the app's entitlements (keychain-access-groups), which
// the app shares with its extensions; "" is the app's own.

import Foundation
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

@_cdecl("ios_secret")
public func ios_secret(
    _ name: UnsafePointer<CChar>?, _ group: UnsafePointer<CChar>?, _ out: UnsafeMutablePointer<UInt8>?,
    _ room: Int64
) -> Int64 {
    var query = secretQuery(AlangHost.string(name), AlangHost.string(group))
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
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
