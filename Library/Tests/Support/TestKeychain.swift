// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.
//
//  TestKeychain.swift
//

import Foundation
import Security
import Testing

enum TestKeychainError: Error {
    case keyCreationFailed(OSStatus)
}

/// The key types the keychain suites create.
enum TestKeyType: Sendable, CustomTestStringConvertible {
    case p256
    case p384
    case p521
    case rsa(Int)

    var testDescription: String {
        switch self {
        case .p256: return "P-256"
        case .p384: return "P-384"
        case .p521: return "P-521"
        case .rsa(let bits): return "RSA-\(bits)"
        }
    }

    fileprivate var keychainKeyType: CFString {
        switch self {
        case .p256, .p384, .p521: return kSecAttrKeyTypeECSECPrimeRandom
        case .rsa: return kSecAttrKeyTypeRSA
        }
    }

    fileprivate var sizeInBits: Int {
        switch self {
        case .p256: return 256
        case .p384: return 384
        case .p521: return 521
        case .rsa(let bits): return bits
        }
    }
}

/// Keys for the keychain suites, P-256 unless a test asks for another type. Callers use a tag
/// from Fixtures.uniqueKeyTag and delete it in a defer, so an aborted run leaves
/// nothing a later run trips over.
enum TestKeychain {

    @discardableResult
    static func createKey(tag: String, type: TestKeyType = .p256) throws -> SecKey {
        try makeKey(type, privateAttributes: [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: tag,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ])
    }

    /// A private key that never enters the keychain, for tests that need only a key's type.
    static func ephemeralKey(_ type: TestKeyType) throws -> SecKey {
        try makeKey(type, privateAttributes: [kSecAttrIsPermanent as String: false])
    }

    private static func makeKey(_ type: TestKeyType, privateAttributes: [String: Any]) throws -> SecKey {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: type.keychainKeyType,
            kSecAttrKeySizeInBits as String: type.sizeInBits,
            kSecPrivateKeyAttrs as String: privateAttributes
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            let status = error.map { OSStatus(truncatingIfNeeded: ($0.takeRetainedValue() as Error as NSError).code) }
            throw TestKeychainError.keyCreationFailed(status ?? errSecParam)
        }
        return key
    }

    static func deleteKey(tag: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag
        ]
        // The macOS legacy keychain removes one item per call and iOS rejects a match limit on
        // delete, so repeat until nothing is left.
        while SecItemDelete(query as CFDictionary) == errSecSuccess {}
    }

    static func keyExists(tag: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecReturnRef as String: true
        ]
        var item: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
    }
}
