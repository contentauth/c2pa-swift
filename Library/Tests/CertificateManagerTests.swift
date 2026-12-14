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
//  CertificateManagerTests.swift
//

@testable import C2PA
import Crypto
import CryptoExtras
import Foundation
import Security
import Testing
import X509

@Suite struct CertificateManagerTests {

    private static func config(_ commonName: String) -> CertificateManager.CertificateConfig {
        CertificateManager.CertificateConfig(
            commonName: commonName,
            organization: "Test Organization",
            organizationalUnit: "Certificate Tests",
            country: "US",
            state: "California",
            locality: "San Francisco",
            emailAddress: "test@example.com",
            validityDays: 365)
    }

    private static func ephemeralPublicKey() throws -> SecKey {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrIsPermanent as String: false
        ]
        var error: Unmanaged<CFError>?
        let key = try #require(SecKeyCreateRandomKey(attributes as CFDictionary, &error))
        return try #require(SecKeyCopyPublicKey(key))
    }

    /// Three certificates (leaf, intermediate, root), each parseable, the leaf
    /// naming the configured subject.
    private static func expectChain(_ chain: String, leafCommonName: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let certificates = PEM.certificates(in: chain)
        #expect(PEM.blocks("CERTIFICATE", in: chain).count == 3, sourceLocation: sourceLocation)
        #expect(certificates.count == 3, "every certificate in the chain parses", sourceLocation: sourceLocation)
        #expect(
            certificates.first.flatMap { SecCertificateCopySubjectSummary($0) as String? } == leafCommonName,
            sourceLocation: sourceLocation)
    }

    /// One DER CertificationRequest whose subject carries the common name.
    private static func expectCSR(_ csr: String, commonName: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let blocks = PEM.blocks("CERTIFICATE REQUEST", in: csr)
        #expect(blocks.count == 1, sourceLocation: sourceLocation)
        #expect(blocks.first?.first == 0x30, "a DER SEQUENCE", sourceLocation: sourceLocation)
        #expect(blocks.first?.range(of: Data(commonName.utf8)) != nil, "the subject names \(commonName)", sourceLocation: sourceLocation)
    }

    // MARK: - No keychain needed

    @Test func selfSignedChainDirectCall() throws {
        let chain = try CertificateManager.createSelfSignedCertificateChain(
            for: Self.ephemeralPublicKey(), config: Self.config("Direct Chain Test"))
        Self.expectChain(chain, leafCommonName: "Direct Chain Test")
    }

    /// The CA keys share the leaf key's type and size, each issued certificate verifies against
    /// its issuer, and its authority key identifier is the issuer's subject key identifier.
    @Test(arguments: [TestKeyType.p256, .p384, .p521, .rsa(2048), .rsa(3072)])
    func selfSignedChainForEachKeyType(keyType: TestKeyType) throws {
        let key = try TestKeychain.ephemeralKey(keyType)
        let publicKey = try #require(SecKeyCopyPublicKey(key))
        let commonName = "Chain \(keyType.testDescription)"

        let chain = try CertificateManager.createSelfSignedCertificateChain(for: publicKey, config: Self.config(commonName))
        let endMarker = "-----END CERTIFICATE-----"
        let certificates = try chain.components(separatedBy: endMarker)
            .filter { $0.contains("-----BEGIN CERTIFICATE-----") }
            .map { try Certificate(pemEncoded: $0 + endMarker) }
        try #require(certificates.count == 3)
        let (leaf, intermediate, root) = (certificates[0], certificates[1], certificates[2])

        #expect(try leaf.publicKey == Certificate.PrivateKey(key).publicKey)

        for certificate in certificates {
            switch keyType {
            case .p256:
                #expect(P256.Signing.PublicKey(certificate.publicKey) != nil)
            case .p384:
                #expect(P384.Signing.PublicKey(certificate.publicKey) != nil)
            case .p521:
                #expect(P521.Signing.PublicKey(certificate.publicKey) != nil)
            case .rsa(let bits):
                #expect(_RSA.Signing.PublicKey(certificate.publicKey)?.keySizeInBits == bits)
            }
            if case .p256 = keyType {
                continue
            }
            #expect(P256.Signing.PublicKey(certificate.publicKey) == nil, "no P-256 key in a \(keyType.testDescription) chain")
        }

        for (certificate, issuer) in [(leaf, intermediate), (intermediate, root)] {
            #expect(issuer.publicKey.isValidSignature(certificate.signature, for: certificate))
            let authorityKeyIdentifier = try #require(certificate.extensions.authorityKeyIdentifier?.keyIdentifier)
            let issuerKeyIdentifier = try #require(issuer.extensions.subjectKeyIdentifier?.keyIdentifier)
            #expect(authorityKeyIdentifier == issuerKeyIdentifier)
        }

        Self.expectChain(chain, leafCommonName: commonName)
    }

    /// swift-crypto refuses RSA keys under 2048 bits, so no chain can carry one.
    @Test func selfSignedChainRejectsSmallRSA() throws {
        let publicKey = try #require(SecKeyCopyPublicKey(TestKeychain.ephemeralKey(.rsa(1024))))
        let error = #expect(throws: CertificateManager.CertificateError.self) {
            try CertificateManager.createSelfSignedCertificateChain(for: publicKey, config: Self.config("Small RSA Chain"))
        }
        guard case .unsupportedKeyFormat = error else {
            Issue.record("expected .unsupportedKeyFormat, got \(String(describing: error))")
            return
        }
    }

    /// A CSR is signed with the private key, which must be in the keychain.
    @Test func csrCreationRejectsEphemeralKeys() throws {
        let publicKey = try Self.ephemeralPublicKey()
        let error = #expect(throws: CertificateManager.CertificateError.self) {
            try CertificateManager.createCSR(for: publicKey, config: Self.config("CSR Direct Test"))
        }
        guard case .invalidKeyData = error else {
            Issue.record("expected .invalidKeyData, got \(String(describing: error))")
            return
        }
    }

    /// An RSA public key not in the keychain has no private key to sign with.
    @Test func csrCreationRejectsEphemeralRSAKey() throws {
        let publicKey = try #require(SecKeyCopyPublicKey(TestKeychain.ephemeralKey(.rsa(2048))))
        let error = #expect(throws: CertificateManager.CertificateError.self) {
            try CertificateManager.createCSR(for: publicKey, config: Self.config("RSA CSR Direct Test"))
        }
        guard case .invalidKeyData = error else {
            Issue.record("expected .invalidKeyData, got \(String(describing: error))")
            return
        }
    }

    @Test func csrCreationWithInvalidKeyTag() {
        let error = #expect(throws: CertificateManager.CertificateError.self) {
            try CertificateManager.createCSR(keyTag: Fixtures.uniqueKeyTag("missing"), config: Self.config("Invalid Key Test"))
        }
        guard case .invalidKeyData = error else {
            Issue.record("expected .invalidKeyData, got \(String(describing: error))")
            return
        }
    }

    // MARK: - Keychain

    @Suite(.serialized, .requiresKeychain) struct WithKeychain {

        @Test func selfSignedCertificateChainCreation() throws {
            let tag = Fixtures.uniqueKeyTag("selfcert")
            defer { TestKeychain.deleteKey(tag: tag) }
            let publicKey = try #require(SecKeyCopyPublicKey(TestKeychain.createKey(tag: tag)))
            let chain = try CertificateManager.createSelfSignedCertificateChain(for: publicKey, config: config("Test Signer"))
            expectChain(chain, leafCommonName: "Test Signer")
            let signer = try Signer(algorithm: .es256, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
            #expect(try signer.reserveSize() > 0)
        }

        @Test func selfSignedChainWithPersistentKey() throws {
            let tag = Fixtures.uniqueKeyTag("chain")
            defer { TestKeychain.deleteKey(tag: tag) }
            let publicKey = try #require(SecKeyCopyPublicKey(TestKeychain.createKey(tag: tag)))
            let chain = try CertificateManager.createSelfSignedCertificateChain(for: publicKey, config: config("Persistent Chain Test"))
            expectChain(chain, leafCommonName: "Persistent Chain Test")
            let signer = try Signer(algorithm: .es256, certificateChainPEM: chain, tsa: nil, keychainKeyTag: tag)
            let store = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: signer)
            #expect(try store.signatureInfo()["common_name"] as? String == "Persistent Chain Test")
        }

        @Test func csrCreationWithPublicKey() throws {
            let tag = Fixtures.uniqueKeyTag("csr")
            defer { TestKeychain.deleteKey(tag: tag) }
            let publicKey = try #require(SecKeyCopyPublicKey(TestKeychain.createKey(tag: tag)))
            expectCSR(try CertificateManager.createCSR(for: publicKey, config: config("CSR Test Subject")), commonName: "CSR Test Subject")
        }

        /// swift-crypto refuses RSA keys under 2048 bits, so both overloads report the key format.
        @Test func csrRejectsSmallRSA() throws {
            let tag = Fixtures.uniqueKeyTag("csrsmallrsa")
            defer { TestKeychain.deleteKey(tag: tag) }
            let privateKey = try TestKeychain.createKey(tag: tag, type: .rsa(1024))
            let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
            let byTag = #expect(throws: CertificateManager.CertificateError.self) {
                try CertificateManager.createCSR(keyTag: tag, config: config("Small RSA CSR Tag"))
            }
            guard case .unsupportedKeyFormat = byTag else {
                Issue.record("expected .unsupportedKeyFormat, got \(String(describing: byTag))")
                return
            }
            let byKey = #expect(throws: CertificateManager.CertificateError.self) {
                try CertificateManager.createCSR(for: publicKey, config: config("Small RSA CSR Key"))
            }
            guard case .unsupportedKeyFormat = byKey else {
                Issue.record("expected .unsupportedKeyFormat, got \(String(describing: byKey))")
                return
            }
        }

        /// A tag holding an RSA key too small to sign and one large enough requests a
        /// certificate for the large one, whichever the keychain returns first.
        @Test func csrByTagPassesOverSmallRSA() throws {
            let tag = Fixtures.uniqueKeyTag("csrtworsa")
            defer { TestKeychain.deleteKey(tag: tag) }
            try TestKeychain.createKey(tag: tag, type: .rsa(1024))
            let usableKey = try TestKeychain.createKey(tag: tag, type: .rsa(2048))

            let csr = try CertificateSigningRequest(
                pemEncoded: CertificateManager.createCSR(keyTag: tag, config: config("Two RSA CSR")))
            #expect(try csr.publicKey == Certificate.PrivateKey(usableKey).publicKey)
            #expect(csr.publicKey.isValidSignature(csr.signature, for: csr))
        }

        @Test func csrCreationWithKeyTag() throws {
            let tag = Fixtures.uniqueKeyTag("csrkeytag")
            defer { TestKeychain.deleteKey(tag: tag) }
            try TestKeychain.createKey(tag: tag)
            expectCSR(try CertificateManager.createCSR(keyTag: tag, config: config("KeyTag CSR Test")), commonName: "KeyTag CSR Test")
        }

        /// Both overloads produce a request that parses, names the key, verifies its own
        /// signature and uses the signature algorithm of the key type.
        @Test(arguments: [TestKeyType.p256, .p384, .p521, .rsa(2048)])
        func csrForEachKeyType(keyType: TestKeyType) throws {
            let tag = Fixtures.uniqueKeyTag("csrtype")
            defer { TestKeychain.deleteKey(tag: tag) }
            let privateKey = try TestKeychain.createKey(tag: tag, type: keyType)
            let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
            let expectedKey = try Certificate.PrivateKey(privateKey).publicKey
            let expectedAlgorithm = try #require(KeychainKeyType(of: privateKey)).signatureAlgorithm

            let requests = [
                try CertificateManager.createCSR(for: publicKey, config: config("CSR \(keyType.testDescription)")),
                try CertificateManager.createCSR(keyTag: tag, config: config("CSR \(keyType.testDescription)"))
            ]
            for pem in requests {
                let csr = try CertificateSigningRequest(pemEncoded: pem)
                #expect(csr.publicKey == expectedKey)
                #expect(csr.publicKey.isValidSignature(csr.signature, for: csr))
                #expect(csr.signatureAlgorithm == expectedAlgorithm)
                expectCSR(pem, commonName: "CSR \(keyType.testDescription)")
            }
        }

        @Test func persistentKeychainKey() throws {
            let tag = Fixtures.uniqueKeyTag("persistent")
            defer { TestKeychain.deleteKey(tag: tag) }
            try TestKeychain.createKey(tag: tag)
            #expect(TestKeychain.keyExists(tag: tag), "the key is retrievable by its tag")
            expectCSR(try CertificateManager.createCSR(keyTag: tag, config: config("Persistent Key Test")), commonName: "Persistent Key Test")
        }
    }
}
