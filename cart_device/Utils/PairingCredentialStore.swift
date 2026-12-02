//
//  PairingCredentialStore.swift
//  cart_device
//

import Foundation
import Security
import SharedLogic

/// Typed Keychain failures for the pairing credential. The secret itself is never logged or described.
enum PairingCredentialStoreError: Error {
    case encodeFailed(Error)
    case saveFailed(OSStatus)
    case deleteFailed(OSStatus)
}

/// Keeps the cart's one bound phone's long-lived pairing secret in the Keychain.
/// This is app plumbing, not package logic: the shared package owns the proof, not the storage.
struct PairingCredentialStore {
    private let service = "com.smartcart.pairing"
    private let account = "bound-peer"

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// The stored credential, or nil when there is nothing usable. A missing or unreadable item
    /// fails closed: the cart falls back to requiring a fresh QR confirmation.
    func load() -> PairingCredential? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(PairingCredential.self, from: data)
    }

    /// Replaces the stored credential; call again after pairing a different phone.
    func save(_ credential: PairingCredential) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(credential)
        } catch {
            throw PairingCredentialStoreError.encodeFailed(error)
        }
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update: [String: Any] = [kSecValueData as String: data]
            let updateStatus = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
            guard updateStatus == errSecSuccess else { throw PairingCredentialStoreError.saveFailed(updateStatus) }
            return
        }
        guard status == errSecSuccess else { throw PairingCredentialStoreError.saveFailed(status) }
    }

    /// Removes the credential. Deleting an absent credential is not an error.
    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PairingCredentialStoreError.deleteFailed(status)
        }
    }
}
