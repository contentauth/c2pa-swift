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
//  SignerExtendedTests.swift
//

import C2PA
import Foundation
import Security
import Testing
import X509

private final class CallRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var sizes: [Int] = []

    func record(_ size: Int) {
        lock.lock()
        defer { lock.unlock() }
        sizes.append(size)
    }

    var recorded: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return sizes
    }
}

@Suite struct SignerExtendedTests {

    private func plainSigner(tsa: URL? = nil) throws -> Signer {
        try Signer(certsPEM: Fixtures.certsPEM(), privateKeyPEM: Fixtures.privateKeyPEM(), algorithm: .es256, tsa: tsa)
    }

    // MARK: - Reserve size

    @Test func reserveSizeES256() throws {
        #expect(try plainSigner().reserveSize() > 0)
    }

    /// The doc only ties the size to the algorithm; a TSA must not shrink it.
    @Test func reserveSizeWithTSA() throws {
        let without = try plainSigner().reserveSize()
        let with = try plainSigner(tsa: URL(string: "http://timestamp.digicert.com")).reserveSize()
        #expect(with > 0)
        #expect(with >= without, "with TSA \(with), without \(without)")
    }

    @Test func reserveSizeWithCallback() throws {
        let signer = try Signer(algorithm: .es256, certificateChainPEM: Fixtures.certsPEM(), tsa: nil) { _ in Data(count: 64) }
        #expect(try signer.reserveSize() > 0)
    }

    // MARK: - SignerInfo

    @Test func signerFromSignerInfo() throws {
        let signer = try Signer(info: Fixtures.signerInfo())
        let store = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: signer)
        #expect(try store.signatureInfo()["alg"] as? String == "Es256")
    }

    /// Through the signing server's timestamp authority.
    @Test(.requiresSigningServer) func signerFromSignerInfoWithTSA() async throws {
        try await TestEnvironment.requireSigningServer()
        let base = try Fixtures.signerInfo()
        let info = SignerInfo(
            algorithm: base.algorithm, certificatePEM: base.certificatePEM, privateKeyPEM: base.privateKeyPEM,
            tsa: TestEnvironment.localTimestampAuthorityURL)
        let store = try Fixtures.signAndRead(
            Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: Signer(info: info))
        #expect(try store.signatureInfo()["time"] != nil)
        #expect(store.validationState == "Valid", "validation status: \(store.validationCodes)")
    }

    // MARK: - Callbacks

    /// A callback returning garbage must not yield a manifest: with
    /// verify-after-sign on, signing fails after the callback has run.
    @Test func signerCallbackInvocation() throws {
        let calls = CallRecorder()
        let signer = try Signer(algorithm: .es256, certificateChainPEM: Fixtures.certsPEM(), tsa: nil) { data in
            calls.record(data.count)
            return Data(repeating: 0x30, count: 64)
        }
        let settings = try C2PASettings(json: #"{"version": 1, "verify": {"verify_after_sign": true}}"#)
        let builder = try Builder(context: C2PAContext(settings: settings), manifestJSON: Fixtures.createdManifestJSON())
        #expect(throws: C2PAError.self) {
            try Fixtures.signAndRead(builder, signer: signer)
        }
        #expect(calls.recorded.count == 1)
        #expect(calls.recorded.first.map { $0 > 0 } == true, "the callback received no bytes to sign")
    }

    @Test func signerCallbackErrorPropagation() throws {
        let calls = CallRecorder()
        let signer = try Signer(algorithm: .es256, certificateChainPEM: Fixtures.certsPEM(), tsa: nil) { data in
            calls.record(data.count)
            throw C2PAError.api("Callback intentionally failed")
        }
        let builder = try Builder(manifestJSON: Fixtures.createdManifestJSON())
        #expect(throws: C2PAError.self) {
            try Fixtures.signAndRead(builder, signer: signer)
        }
        #expect(calls.recorded.count == 1, "the error must come from the callback, not from setup")
    }

    /// A chain in which the native library finds no PEM block is refused when the signer is
    /// created. Left alone, the library would take it for an empty chain and only signing would fail.
    @Test(arguments: ["", "this is definitely not a certificate", "see -----BEGIN CERTIFICATE-----"])
    func callbackSignerRejectsAChainWithoutPEM(chain: String) {
        #expect(throws: C2PAError.self) {
            try Signer(algorithm: .es256, certificateChainPEM: chain) { $0 }
        }
    }

    /// The same check reaches the signers built on a callback.
    @Test func asyncSignerRejectsAChainWithoutPEM() {
        #expect(throws: C2PAError.self) {
            try Signer(algorithm: .es256, certificateChainPEM: "", asyncSigner: { $0 })
        }
    }

    /// The C API rejects strings over 1 MiB, so creation fails after the
    /// callback has been retained for the signer; the failure must release it.
    /// The chain opens with a PEM marker so that it is the C API that refuses it.
    @Test func failedSignerCreationReleasesCallback() {
        final class Captured: Sendable {}

        weak var weakCaptured: Captured?
        do {
            let captured = Captured()
            weakCaptured = captured
            let oversizedChain = "-----BEGIN CERTIFICATE-----\n" + String(repeating: "A", count: 1_048_577)
            #expect(throws: C2PAError.self, "created a signer over an oversized certificate chain") {
                try Signer(algorithm: .es256, certificateChainPEM: oversizedChain) { data in
                    withExtendedLifetime(captured) { data }
                }
            }
        }
        #expect(weakCaptured == nil, "the callback was retained after signer creation failed")
    }

    // MARK: - Keychain public keys

    @Test(.requiresKeychain, arguments: [TestKeyType.p256, .p384, .p521, .rsa(2048)])
    func exportPublicKeyPEM(keyType: TestKeyType) throws {
        let tag = Fixtures.uniqueKeyTag("exportpubkey")
        defer { TestKeychain.deleteKey(tag: tag) }
        let key = try TestKeychain.createKey(tag: tag, type: keyType)

        let pem = try Signer.exportPublicKeyPEM(fromKeychainTag: tag)
        #expect(pem.hasPrefix("-----BEGIN PUBLIC KEY-----"))
        #expect(pem.hasSuffix("-----END PUBLIC KEY-----"))

        let parsed = try Certificate.PublicKey(pemEncoded: pem)
        let expected = try Certificate.PrivateKey(key).publicKey
        #expect(parsed == expected)
    }

    @Test(.requiresKeychain) func exportPublicKeyPEMSmallRSA() throws {
        let tag = Fixtures.uniqueKeyTag("exportsmallrsa")
        defer { TestKeychain.deleteKey(tag: tag) }
        _ = try TestKeychain.createKey(tag: tag, type: .rsa(1024))

        let error = #expect(throws: C2PAError.self) { try Signer.exportPublicKeyPEM(fromKeychainTag: tag) }
        guard case .publicKeyExportFailed = error else {
            Issue.record("expected .publicKeyExportFailed, got \(String(describing: error))")
            return
        }
    }

    /// A tag holding an RSA key too small to sign and one large enough exports the large one,
    /// whichever the keychain returns first.
    @Test(.requiresKeychain) func exportPublicKeyPEMPassesOverSmallRSA() throws {
        let tag = Fixtures.uniqueKeyTag("exporttworsa")
        defer { TestKeychain.deleteKey(tag: tag) }
        _ = try TestKeychain.createKey(tag: tag, type: .rsa(1024))
        let usableKey = try TestKeychain.createKey(tag: tag, type: .rsa(2048))

        let pem = try Signer.exportPublicKeyPEM(fromKeychainTag: tag)
        #expect(try Certificate.PublicKey(pemEncoded: pem) == Certificate.PrivateKey(usableKey).publicKey)
    }

    @Test func exportPublicKeyPEMNonExistentKey() {
        let tag = Fixtures.uniqueKeyTag("missing")
        let error = #expect(throws: C2PAError.self) { try Signer.exportPublicKeyPEM(fromKeychainTag: tag) }
        guard case .keySearchFailed(let searched, _, _) = error else {
            Issue.record("expected .keySearchFailed, got \(String(describing: error))")
            return
        }
        #expect(searched == tag)
    }

    // MARK: - CAWG identity

    @Test func cawgIdentitySigner() throws {
        let combined = try Signer.withCawgIdentity(
            Fixtures.signer(), identity: Fixtures.signer(), referencedAssertions: ["c2pa.actions"])
        let store = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON()), signer: combined)
        #expect(try store.assertionLabels().contains("cawg.identity"))
    }

    /// The combined signer reserves at least what its claim signer does.
    @Test func cawgIdentitySignerReserveSize() throws {
        let plain = try plainSigner().reserveSize()
        let combined = try Signer.withCawgIdentity(Fixtures.signer(), identity: Fixtures.signer())
        #expect(try combined.reserveSize() >= plain)
    }

    /// Both inputs are consumed by the combine; reusing either through an
    /// alias must throw rather than dereference a pointer the combined signer owns.
    @Test func consumedSignerIsGuarded() throws {
        let claim = try Fixtures.signer()
        let identity = try Fixtures.signer()
        let claimAlias = SignerAlias(claim)
        let identityAlias = SignerAlias(identity)
        _ = try Signer.withCawgIdentity(claim, identity: identity)

        #expect(throws: C2PAError.self, "reserveSize on a consumed signer") {
            try claimAlias.signer.reserveSize()
        }
        #expect(throws: C2PAError.self, "re-combining consumed signers") {
            try Signer.withCawgIdentity(claimAlias.signer, identity: identityAlias.signer)
        }
    }

    @Test func cawgSameInstanceRejected() throws {
        let alias = SignerAlias(try Fixtures.signer())
        let error = #expect(throws: C2PAError.self) {
            try Signer.withCawgIdentity(alias.signer, identity: alias.signer)
        }
        #expect(error?.localizedDescription.contains("distinct") == true, "error: \(String(describing: error))")
        #expect(try alias.signer.reserveSize() > 0, "the signer stays usable after a rejected combine")
    }
}
