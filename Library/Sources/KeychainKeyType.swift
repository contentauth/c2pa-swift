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
//  KeychainKeyType.swift
//

import Crypto
import CryptoExtras
import Foundation
import Security
import X509

/// The type of a keychain key: an elliptic curve key on one of the NIST curves, or an RSA key
/// with its size in bits.
///
/// Every keychain path (the keychain signer, public key export, certificate requests and
/// self-signed chains) describes a key through this type instead of switching on curve sizes
/// itself, so supporting another key type means extending this one file.
enum KeychainKeyType: Hashable, Sendable {
    /// The NIST curves a keychain elliptic curve key can use.
    enum Curve: Hashable, Sendable {
        case p256
        case p384
        case p521

        /// The size in bits the keychain reports for a key on this curve.
        fileprivate var sizeInBits: Int {
            switch self {
            case .p256: return 256
            case .p384: return 384
            case .p521: return 521
            }
        }
    }

    /// The smallest RSA modulus the C2PA certificate profile accepts.
    private static let minimumRSABits = 2048

    case ellipticCurve(Curve)
    case rsa(bits: Int)

    /// Reads the type of a keychain key from its attributes.
    ///
    /// Works on public and private keys. Returns nil for a key that is neither elliptic curve
    /// on P-256, P-384 or P-521 nor RSA. An RSA key of any size is accepted here; ``canSign(with:)``
    /// is what refuses one under 2048 bits.
    init?(of key: SecKey) {
        guard let attributes = SecKeyCopyAttributes(key) as? [String: Any],
            let type = attributes[kSecAttrKeyType as String] as? String,
            let bits = attributes[kSecAttrKeySizeInBits as String] as? Int
        else {
            return nil
        }

        if type == (kSecAttrKeyTypeECSECPrimeRandom as String) {
            switch bits {
            case Curve.p256.sizeInBits: self = .ellipticCurve(.p256)
            case Curve.p384.sizeInBits: self = .ellipticCurve(.p384)
            case Curve.p521.sizeInBits: self = .ellipticCurve(.p521)
            default: return nil
            }
        } else if type == (kSecAttrKeyTypeRSA as String) {
            self = .rsa(bits: bits)
        } else {
            return nil
        }
    }

    /// The `kSecAttrKeyType` a keychain key needs to sign with an algorithm.
    ///
    /// Returns nil for ``SigningAlgorithm/ed25519``, which the keychain cannot store.
    static func keychainKeyType(for algorithm: SigningAlgorithm) -> CFString? {
        switch algorithm {
        case .es256, .es384, .es512: return kSecAttrKeyTypeECSECPrimeRandom
        case .ps256, .ps384, .ps512: return kSecAttrKeyTypeRSA
        case .ed25519: return nil
        }
    }

    /// Whether a key of this type can sign with an algorithm.
    ///
    /// ES256 needs P-256, ES384 needs P-384 and ES512 needs P-521. PS256, PS384 and PS512 need
    /// RSA of at least 2048 bits, which is what c2pa accepts. Ed25519 is never possible.
    func canSign(with algorithm: SigningAlgorithm) -> Bool {
        switch (self, algorithm) {
        case (.ellipticCurve(.p256), .es256),
            (.ellipticCurve(.p384), .es384),
            (.ellipticCurve(.p521), .es512):
            return true
        case (.rsa(let bits), .ps256), (.rsa(let bits), .ps384), (.rsa(let bits), .ps512):
            return bits >= Self.minimumRSABits
        default:
            return false
        }
    }

    /// Whether a key of this type can sign with at least one algorithm, which an RSA key under
    /// 2048 bits cannot.
    var canSignWithAnyAlgorithm: Bool {
        SigningAlgorithm.allCases.contains(where: canSign(with:))
    }

    /// The signature algorithm a certificate or request signed by a key of this type uses.
    var signatureAlgorithm: Certificate.SignatureAlgorithm {
        switch self {
        case .ellipticCurve(.p256): return .ecdsaWithSHA256
        case .ellipticCurve(.p384): return .ecdsaWithSHA384
        case .ellipticCurve(.p521): return .ecdsaWithSHA512
        case .rsa: return .sha256WithRSAEncryption
        }
    }

    /// Converts the public key of a key of this type into a certificate public key.
    ///
    /// The keychain exports an elliptic curve key as an X9.63 point and an RSA key as PKCS#1.
    ///
    /// - Throws: ``CertificateManager/CertificateError/unsupportedKeyFormat`` when the key
    ///   cannot be exported, ``CertificateManager/CertificateError/invalidKeyData`` when its bytes
    ///   do not parse as this type, which is also how an RSA key under 2048 bits is refused.
    func certificatePublicKey(of publicKey: SecKey) throws -> Certificate.PublicKey {
        var error: Unmanaged<CFError>?
        guard let data = unsafe SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            unsafe _ = error?.takeRetainedValue()
            throw CertificateManager.CertificateError.unsupportedKeyFormat
        }

        do {
            switch self {
            case .ellipticCurve(.p256):
                return Certificate.PublicKey(try P256.Signing.PublicKey(x963Representation: data))
            case .ellipticCurve(.p384):
                return Certificate.PublicKey(try P384.Signing.PublicKey(x963Representation: data))
            case .ellipticCurve(.p521):
                return Certificate.PublicKey(try P521.Signing.PublicKey(x963Representation: data))
            case .rsa:
                return Certificate.PublicKey(try _RSA.Signing.PublicKey(derRepresentation: data))
            }
        } catch {
            throw CertificateManager.CertificateError.invalidKeyData
        }
    }

    /// Generates a fresh in-memory private key of the same curve, or the same RSA size.
    ///
    /// The self-signed chain uses it for its CA keys, so a chain for a non-P-256 key carries no
    /// P-256 key.
    ///
    /// An RSA key is generated at the full size of the key it matches, which takes noticeably
    /// longer than an elliptic curve key, and longer still at 4096 bits or more.
    ///
    /// - Throws: ``CertificateManager/CertificateError/unsupportedKeyFormat`` when the RSA size
    ///   is not supported, or the error RSA key generation reports.
    func makePrivateKey() throws -> Certificate.PrivateKey {
        switch self {
        case .ellipticCurve(.p256):
            return Certificate.PrivateKey(P256.Signing.PrivateKey())
        case .ellipticCurve(.p384):
            return Certificate.PrivateKey(P384.Signing.PrivateKey())
        case .ellipticCurve(.p521):
            return Certificate.PrivateKey(P521.Signing.PrivateKey())
        case .rsa(let bits):
            guard bits >= Self.minimumRSABits, bits % 8 == 0 else {
                throw CertificateManager.CertificateError.unsupportedKeyFormat
            }
            let key = try _RSA.Signing.PrivateKey(keySize: _RSA.Signing.KeySize(bitCount: bits))
            return Certificate.PrivateKey(key)
        }
    }

    /// Looks up a private key in the keychain by tag.
    ///
    /// Filters on the private key class, and on `keyType` when given, so a public key item under
    /// the same tag is never returned, and returns the first match that satisfies `matching`.
    /// A tag can hold more than one key, and `kSecAttrKeyType` separates elliptic curve keys from
    /// RSA ones but tells a P-256 key from a P-384 one no more than it tells an RSA-1024 key from
    /// an RSA-2048 one, so a caller that needs a particular curve or size says so here rather
    /// than inspecting a single arbitrary match.
    ///
    /// Keys found under the tag that all fail `matching` give `errSecItemNotFound`, the same
    /// status as an empty tag; looking the tag up again without a filter tells the two apart.
    static func privateKey(
        tag: String,
        keyType: CFString?,
        matching: (SecKey) -> Bool = { _ in true }
    ) -> (key: SecKey?, status: OSStatus) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag as String: tag,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        if let keyType {
            query[kSecAttrKeyType as String] = keyType
        }

        var items: CFTypeRef?
        let status = unsafe SecItemCopyMatching(query as CFDictionary, &items)
        guard status == errSecSuccess, let keys = items as? [SecKey] else {
            return (nil, status)
        }
        guard let key = keys.first(where: matching) else {
            return (nil, errSecItemNotFound)
        }
        return (key, status)
    }

    /// Looks up the private key under a tag for a caller that has no signing algorithm to
    /// choose by: public key export and certificate requests.
    ///
    /// Takes the first key under the tag that can sign with some algorithm, so a tag that also
    /// holds an RSA key under 2048 bits, or a key of a type this library does not handle,
    /// resolves to the key that can sign. When none can, returns the keychain's first match, so
    /// the caller reports the failure that key gives on its own. Between several keys that can
    /// sign, such as a P-256 and an RSA key, the keychain's order decides.
    ///
    /// Any other keychain failure, such as a locked keychain or a cancelled prompt, is returned
    /// as it is, without looking the tag up a second time.
    static func preferredPrivateKey(tag: String) -> (key: SecKey?, status: OSStatus) {
        let signable = privateKey(tag: tag, keyType: nil) { key in
            KeychainKeyType(of: key)?.canSignWithAnyAlgorithm == true
        }
        guard signable.key == nil, signable.status == errSecItemNotFound else {
            return signable
        }
        return privateKey(tag: tag, keyType: nil)
    }
}
