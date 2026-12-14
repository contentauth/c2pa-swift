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
//  KeychainKeyTypeTests.swift
//

@testable import C2PA
import Crypto
import CryptoExtras
import Foundation
import Security
import Testing
import X509

/// The key type model, exercised on ephemeral keys so no keychain access is needed.
@Suite struct KeychainKeyTypeTests {

    @Test(arguments: [
        (TestKeyType.p256, KeychainKeyType.ellipticCurve(.p256)),
        (TestKeyType.p384, KeychainKeyType.ellipticCurve(.p384)),
        (TestKeyType.p521, KeychainKeyType.ellipticCurve(.p521)),
        (TestKeyType.rsa(2048), KeychainKeyType.rsa(bits: 2048))
    ])
    func typeOfKey(keyType: TestKeyType, expected: KeychainKeyType) throws {
        let key = try TestKeychain.ephemeralKey(keyType)
        let publicKey = try #require(SecKeyCopyPublicKey(key))

        #expect(KeychainKeyType(of: key) == expected)
        #expect(KeychainKeyType(of: publicKey) == expected)
    }

    @Test(arguments: [
        (KeychainKeyType.ellipticCurve(.p256), [SigningAlgorithm.es256]),
        (KeychainKeyType.ellipticCurve(.p384), [SigningAlgorithm.es384]),
        (KeychainKeyType.ellipticCurve(.p521), [SigningAlgorithm.es512]),
        (KeychainKeyType.rsa(bits: 2048), [SigningAlgorithm.ps256, .ps384, .ps512]),
        (KeychainKeyType.rsa(bits: 1024), [])
    ])
    func signableAlgorithms(keyType: KeychainKeyType, expected: [SigningAlgorithm]) {
        #expect(Set(SigningAlgorithm.allCases.filter(keyType.canSign)) == Set(expected))
        #expect(keyType.canSignWithAnyAlgorithm == !expected.isEmpty)
    }

    @Test func keychainKeyTypeForAlgorithm() {
        for algorithm in [SigningAlgorithm.es256, .es384, .es512] {
            #expect(KeychainKeyType.keychainKeyType(for: algorithm) == kSecAttrKeyTypeECSECPrimeRandom)
        }
        for algorithm in [SigningAlgorithm.ps256, .ps384, .ps512] {
            #expect(KeychainKeyType.keychainKeyType(for: algorithm) == kSecAttrKeyTypeRSA)
        }
        #expect(KeychainKeyType.keychainKeyType(for: .ed25519) == nil)
    }

    @Test func signatureAlgorithms() {
        #expect(KeychainKeyType.ellipticCurve(.p256).signatureAlgorithm == .ecdsaWithSHA256)
        #expect(KeychainKeyType.ellipticCurve(.p384).signatureAlgorithm == .ecdsaWithSHA384)
        #expect(KeychainKeyType.ellipticCurve(.p521).signatureAlgorithm == .ecdsaWithSHA512)
        #expect(KeychainKeyType.rsa(bits: 2048).signatureAlgorithm == .sha256WithRSAEncryption)
    }

    @Test(arguments: [TestKeyType.p256, .p384, .p521, .rsa(2048)])
    func certificatePublicKeyMatchesKey(keyType: TestKeyType) throws {
        let key = try TestKeychain.ephemeralKey(keyType)
        let publicKey = try #require(SecKeyCopyPublicKey(key))
        let type = try #require(KeychainKeyType(of: key))

        #expect(try type.certificatePublicKey(of: publicKey) == Certificate.PrivateKey(key).publicKey)
    }

    @Test func certificatePublicKeyRefusesSmallRSA() throws {
        let key = try TestKeychain.ephemeralKey(.rsa(1024))
        let publicKey = try #require(SecKeyCopyPublicKey(key))
        let type = try #require(KeychainKeyType(of: key))

        let error = #expect(throws: CertificateManager.CertificateError.self) {
            try type.certificatePublicKey(of: publicKey)
        }
        guard case .invalidKeyData = error else {
            Issue.record("expected .invalidKeyData, got \(String(describing: error))")
            return
        }
    }

    @Test(arguments: [TestKeyType.p256, .p384, .p521, .rsa(3072)])
    func madeKeyHasSameType(keyType: TestKeyType) throws {
        let key = try TestKeychain.ephemeralKey(keyType)
        let type = try #require(KeychainKeyType(of: key))
        let made = try type.makePrivateKey().publicKey

        switch type {
        case .ellipticCurve(.p256):
            #expect(P256.Signing.PublicKey(made) != nil)
        case .ellipticCurve(.p384):
            #expect(P384.Signing.PublicKey(made) != nil)
        case .ellipticCurve(.p521):
            #expect(P521.Signing.PublicKey(made) != nil)
        case .rsa(let bits):
            #expect(_RSA.Signing.PublicKey(made)?.keySizeInBits == bits)
        }
    }
}
