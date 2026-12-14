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
//  KeychainSignerTests.swift
//

import C2PA
import Foundation
import Security
import Testing

@Suite struct KeychainSignerTests {

    @Test func ed25519RejectedByKeychainSigner() throws {
        let certs = try Fixtures.certsPEM()
        let error = #expect(throws: C2PAError.self) {
            try Signer(algorithm: .ed25519, certificateChainPEM: certs, tsa: nil, keychainKeyTag: Fixtures.uniqueKeyTag("ed25519"))
        }
        guard case .ed25519NotSupported = error else {
            Issue.record("expected .ed25519NotSupported, got \(String(describing: error))")
            return
        }
    }

    /// A tag with no key under it is refused when the signer is created, not when it first signs.
    @Test func nonExistentKeyFailure() throws {
        let tag = Fixtures.uniqueKeyTag("missing")
        let certs = try Fixtures.certsPEM()
        let error = #expect(throws: C2PAError.self) {
            try Signer(algorithm: .es256, certificateChainPEM: certs, tsa: nil, keychainKeyTag: tag)
        }
        guard case .keySearchFailed(let searched, _, _) = error else {
            Issue.record("expected .keySearchFailed, got \(String(describing: error))")
            return
        }
        #expect(searched == tag)
    }

    /// Suites that create persistent keys: serialized, and only where a
    /// permanent key can be created (always on a device).
    @Suite(.serialized, .requiresKeychain) struct WithKeychain {

        private let config = CertificateManager.CertificateConfig(
            commonName: "Keychain Test Signer",
            organization: "Keychain Test Org",
            organizationalUnit: "Testing",
            country: "US",
            state: "CA",
            locality: "SF")

        /// A keychain key with a self-signed chain for it; the caller deletes
        /// `tag`. A failure here deletes the key itself, since the caller never
        /// gets a tag to delete.
        private func keyWithChain(_ prefix: String, type: TestKeyType = .p256) throws -> (tag: String, chain: String) {
            let tag = Fixtures.uniqueKeyTag(prefix)
            do {
                let key = try TestKeychain.createKey(tag: tag, type: type)
                let publicKey = try #require(SecKeyCopyPublicKey(key))
                return (tag, try CertificateManager.createSelfSignedCertificateChain(for: publicKey, config: config))
            } catch {
                TestKeychain.deleteKey(tag: tag)
                throw error
            }
        }

        @Test func es256WithKeychainKey() throws {
            let (tag, chain) = try keyWithChain("es256")
            defer { TestKeychain.deleteKey(tag: tag) }
            let signer = try Signer(algorithm: .es256, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
            #expect(try signer.reserveSize() > 0)
            let signature = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: signer).signatureInfo()
            #expect(signature["alg"] as? String == "Es256")
            #expect(signature["common_name"] as? String == config.commonName)
        }

        /// The whole flow: keychain key, self-signed chain, sign, read back Valid.
        @Test func keychainSigningWorkflow() throws {
            let (tag, chain) = try keyWithChain("workflow")
            defer { TestKeychain.deleteKey(tag: tag) }
            let signer = try Signer(algorithm: .es256, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
            let store = try Fixtures.signAndRead(
                Builder(manifestJSON: Fixtures.createdManifestJSON(claimGenerator: "keychain_test/1.0")), signer: signer)
            #expect(try store.assertionLabels().contains("c2pa.test"))
            #expect(store.validationState == "Valid", "validation status: \(store.validationCodes)")
        }

        /// Every pairing of key type and algorithm the keychain signer serves signs a manifest that
        /// reads back Valid, which also shows c2pa accepts the chain issued for the key.
        @Test(arguments: [
            (SigningAlgorithm.es256, TestKeyType.p256, "Es256"),
            (.es384, .p384, "Es384"),
            (.es512, .p521, "Es512"),
            (.ps256, .rsa(2048), "Ps256"),
            (.ps384, .rsa(2048), "Ps384"),
            (.ps512, .rsa(2048), "Ps512")
        ])
        func signsWithEachKeyType(algorithm: SigningAlgorithm, keyType: TestKeyType, expectedAlg: String) throws {
            let (tag, chain) = try keyWithChain("each", type: keyType)
            defer { TestKeychain.deleteKey(tag: tag) }
            let signer = try Signer(algorithm: algorithm, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
            let store = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: signer)
            #expect(store.validationState == "Valid", "validation status: \(store.validationCodes)")
            #expect(try store.signatureInfo()["alg"] as? String == expectedAlg)
        }

        /// An RSA key cannot serve an ECDSA algorithm.
        @Test func rsaKeyRefusedForECDSA() throws {
            let (tag, chain) = try keyWithChain("rsa-ecdsa", type: .rsa(2048))
            defer { TestKeychain.deleteKey(tag: tag) }
            let error = #expect(throws: C2PAError.self) {
                try Signer(algorithm: .es256, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
            }
            guard case .unsupportedAlgorithm(let refused, _) = error else {
                Issue.record("expected .unsupportedAlgorithm, got \(String(describing: error))")
                return
            }
            #expect(refused == .es256)
        }

        /// c2pa rejects RSA keys under 2048 bits, so the signer refuses one rather than sign a
        /// manifest that cannot validate. No chain can be issued for such a key.
        @Test func smallRSAKeyRefused() throws {
            let tag = Fixtures.uniqueKeyTag("rsa-small")
            defer { TestKeychain.deleteKey(tag: tag) }
            try TestKeychain.createKey(tag: tag, type: .rsa(1024))
            let certs = try Fixtures.certsPEM()
            let error = #expect(throws: C2PAError.self) {
                try Signer(algorithm: .ps256, certificateChainPEM: certs, tsa: nil, keychainKeyTag: tag)
            }
            guard case .unsupportedAlgorithm(let refused, _) = error else {
                Issue.record("expected .unsupportedAlgorithm, got \(String(describing: error))")
                return
            }
            #expect(refused == .ps256)
        }

        /// A tag holding a P-256 and an RSA key resolves to the one the algorithm implies.
        @Test func tagWithTwoKeyTypes() throws {
            let tag = Fixtures.uniqueKeyTag("two-types")
            defer { TestKeychain.deleteKey(tag: tag) }
            let ecKey = try TestKeychain.createKey(tag: tag, type: .p256)
            let rsaKey = try TestKeychain.createKey(tag: tag, type: .rsa(2048))
            let ecChain = try CertificateManager.createSelfSignedCertificateChain(
                for: #require(SecKeyCopyPublicKey(ecKey)), config: config)
            let rsaChain = try CertificateManager.createSelfSignedCertificateChain(
                for: #require(SecKeyCopyPublicKey(rsaKey)), config: config)

            for (algorithm, chain) in [(SigningAlgorithm.es256, ecChain), (.ps256, rsaChain)] {
                let signer = try Signer(algorithm: algorithm, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
                let store = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: signer)
                #expect(store.validationState == "Valid", "\(algorithm): \(store.validationCodes)")
            }
        }

        /// A tag holding two keys on the same curve family resolves to the one the algorithm
        /// needs. Both directions are signed because the keychain picks which key a tag resolves
        /// to, so only trying one of them would pass whenever it picked that one.
        @Test func tagWithTwoCurves() throws {
            let tag = Fixtures.uniqueKeyTag("two-curves")
            defer { TestKeychain.deleteKey(tag: tag) }
            let shortKey = try TestKeychain.createKey(tag: tag, type: .p256)
            let longKey = try TestKeychain.createKey(tag: tag, type: .p384)
            let shortChain = try CertificateManager.createSelfSignedCertificateChain(
                for: #require(SecKeyCopyPublicKey(shortKey)), config: config)
            let longChain = try CertificateManager.createSelfSignedCertificateChain(
                for: #require(SecKeyCopyPublicKey(longKey)), config: config)

            for (algorithm, chain) in [(SigningAlgorithm.es256, shortChain), (.es384, longChain)] {
                let signer = try Signer(algorithm: algorithm, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
                let store = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: signer)
                #expect(store.validationState == "Valid", "\(algorithm): \(store.validationCodes)")
            }
        }

        /// A tag holding an RSA key too small for c2pa and one large enough resolves to the large
        /// one, which no key type alone can tell apart: both are RSA.
        @Test func tagWithTwoRSASizes() throws {
            let tag = Fixtures.uniqueKeyTag("two-rsa")
            defer { TestKeychain.deleteKey(tag: tag) }
            try TestKeychain.createKey(tag: tag, type: .rsa(1024))
            let usableKey = try TestKeychain.createKey(tag: tag, type: .rsa(2048))
            let chain = try CertificateManager.createSelfSignedCertificateChain(
                for: #require(SecKeyCopyPublicKey(usableKey)), config: config)

            let signer = try Signer(algorithm: .ps256, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
            let store = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: signer)
            #expect(store.validationState == "Valid", "validation status: \(store.validationCodes)")
        }

        /// A P-256 key cannot serve these algorithms, so creating the signer fails. That includes
        /// ES384 and ES512, whose digests the keychain would sign with a P-256 key if asked.
        @Test(arguments: [SigningAlgorithm.es384, .es512, .ps256, .ps384, .ps512])
        func algorithmMismatchDetection(algorithm: SigningAlgorithm) throws {
            let (tag, chain) = try keyWithChain("mismatch")
            defer { TestKeychain.deleteKey(tag: tag) }
            let error = #expect(throws: C2PAError.self) {
                try Signer(algorithm: algorithm, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
            }
            guard case .unsupportedAlgorithm(let refused, _) = error else {
                Issue.record("expected .unsupportedAlgorithm, got \(String(describing: error))")
                return
            }
            #expect(refused == algorithm)
        }

        /// A key created under a unique tag is gone once its test's defer runs.
        @Test func keyTagsAreUnique() throws {
            let first = Fixtures.uniqueKeyTag("k")
            let second = Fixtures.uniqueKeyTag("k")
            #expect(first != second)
            do {
                defer { TestKeychain.deleteKey(tag: first) }
                try TestKeychain.createKey(tag: first)
                #expect(TestKeychain.keyExists(tag: first))
                #expect(!TestKeychain.keyExists(tag: second))
            }
            #expect(!TestKeychain.keyExists(tag: first))
        }
    }
}
