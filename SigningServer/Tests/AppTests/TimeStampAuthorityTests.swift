// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.

@testable import App
import Crypto
import Foundation
import SwiftASN1
import Testing
import X509

extension ServerTests {

    struct TimeStampAuthorityTests {
        let credential: TimeStampingCredential
        let authority: TimeStampAuthority

        init() throws {
            credential = try CertificateSigningService().issueTimeStampingCredential()
            authority = TimeStampAuthority(credential: credential)
        }

        // MARK: - The certificate

        @Test func theCredentialIsATimeStampingCertificate() throws {
            let certificate = credential.certificate
            let intermediate = credential.chain[1]

            let usage = try #require(certificate.extensions.first { $0.oid == .X509ExtensionID.extendedKeyUsage })
            #expect(usage.critical)
            #expect(try certificate.extensions.extendedKeyUsage.map(Array.init) == [.timeStamping])
            #expect(try certificate.extensions.keyUsage?.digitalSignature == true)
            #expect(try certificate.extensions.basicConstraints == .notCertificateAuthority)
            #expect(
                try certificate.extensions.authorityKeyIdentifier?.keyIdentifier
                    == intermediate.extensions.subjectKeyIdentifier?.keyIdentifier)
            #expect(certificate.issuer == intermediate.subject)
            #expect(credential.chain.count == 3)
            #expect(credential.chain[0] == certificate)
            #expect(certificate.publicKey == Certificate.PublicKey(credential.privateKey.publicKey))
        }

        // MARK: - Granted tokens

        @Test func grantsASHA256RequestWithTheImprintNonceAndPolicy() throws {
            let digest = Array(SHA256.hash(data: Data("asset".utf8)))
            let time = Date(timeIntervalSince1970: 1_800_000_000)

            let reply = try TokenReader(
                authority.respond(to: query(digest: digest, nonce: [0x00, 0x9A, 0x01]), at: time))

            #expect(reply.status == 0)
            #expect(reply.contentType == TimeStampOID.signedData)
            #expect(reply.encapsulatedContentType == TimeStampOID.tstInfo)
            let info = try reply.tstInfo
            #expect(info.policy == TimeStampOID.testPolicy)
            #expect(info.hashAlgorithm == TimeStampOID.sha256)
            #expect(info.hashedMessage == digest)
            #expect(info.nonce == [0x00, 0x9A, 0x01])
            #expect(info.genTime == (try GeneralizedTime(time)))
            #expect(info.serialNumber.first.map { $0 & 0x80 == 0 } == true, "the serial number is positive")
        }

        @Test func grantsARequestThatNamesTheTestPolicy() throws {
            let reply = try TokenReader(authority.respond(to: query(policy: TimeStampOID.testPolicy)))
            #expect(reply.status == 0)
        }

        @Test(arguments: [(TimeStampOID.sha384, 48), (TimeStampOID.sha512, 64)])
        func grantsTheLongerSHA2Digests(algorithm: ASN1ObjectIdentifier, length: Int) throws {
            let reply = try TokenReader(
                authority.respond(to: query(algorithm: algorithm, digest: [UInt8](repeating: 7, count: length))))
            #expect(reply.status == 0)
            #expect(try reply.tstInfo.hashAlgorithm == algorithm)
        }

        @Test func theSignatureVerifiesWithTheAuthorityKey() throws {
            let reply = try TokenReader(authority.respond(to: query(certificateRequested: true)))

            #expect(reply.digestAlgorithm == TimeStampOID.sha256)
            #expect(reply.signatureAlgorithm == TimeStampOID.ecdsaWithSHA256)
            let signature = try P256.Signing.ECDSASignature(derRepresentation: reply.signature)
            #expect(credential.privateKey.publicKey.isValidSignature(signature, for: reply.signedAttributes))

            let contentType = try #require(reply.attributeValues[TimeStampOID.contentType])
            #expect(try ASN1ObjectIdentifier(derEncoded: contentType) == TimeStampOID.tstInfo)
            let digest = try #require(reply.attributeValues[TimeStampOID.messageDigest])
            #expect(
                try Array(ASN1OctetString(derEncoded: digest).bytes)
                    == Array(SHA256.hash(data: reply.encapsulatedContent)))
            let signingCertificate = try #require(reply.attributeValues[TimeStampOID.signingCertificateV2])
            var leaf = DER.Serializer()
            try leaf.serialize(credential.certificate)
            #expect(try TokenReader.certificateHash(signingCertificate) == Array(SHA256.hash(data: leaf.serializedBytes)))

            let signer = try TokenReader.issuerAndSerialNumber(of: credential.certificate)
            #expect(reply.signerIssuer == signer.issuer)
            #expect(reply.signerSerialNumber == signer.serialNumber)
        }

        /// A verifier finds the signing certificate by its issuer and serial
        /// number, compared as the certificate encodes them. A serial number
        /// whose first byte has its top bit set takes a leading zero byte to stay
        /// positive, and `Certificate.SerialNumber()` draws one about half the time.
        @Test(arguments: [[0x1A, 0x2B, 0x3C], [0x9A, 0x2B, 0x3C]] as [[UInt8]])
        func identifiesTheSignerAsItsCertificateDoes(serialNumber: [UInt8]) throws {
            let credential = try Self.credential(serialNumber: serialNumber)
            let reply = try TokenReader(TimeStampAuthority(credential: credential).respond(to: query()))

            let signer = try TokenReader.issuerAndSerialNumber(of: credential.certificate)
            #expect(reply.signerIssuer == signer.issuer)
            #expect(reply.signerSerialNumber == signer.serialNumber)
        }

        @Test func includesTheChainOnlyWhenAsked() throws {
            let with = try TokenReader(authority.respond(to: query(certificateRequested: true)))
            let without = try TokenReader(authority.respond(to: query(certificateRequested: false)))

            #expect(with.certificates?.count == 3)
            #expect(without.certificates == nil)
        }

        @Test func eachTokenHasItsOwnSerialNumber() throws {
            let first = try TokenReader(authority.respond(to: query())).tstInfo.serialNumber
            let second = try TokenReader(authority.respond(to: query())).tstInfo.serialNumber
            #expect(first != second)
        }

        // MARK: - Rejections

        @Test func rejectsAnotherImprintAlgorithm() throws {
            let sha1: ASN1ObjectIdentifier = [1, 3, 14, 3, 2, 26]
            let reply = try TokenReader(authority.respond(to: query(algorithm: sha1, digest: [UInt8](repeating: 1, count: 20))))
            #expect(reply.status == 2)
            #expect(reply.failInfo == PKIFailure.badAlg.bitString)
        }

        @Test func rejectsADigestOfTheWrongLength() throws {
            let reply = try TokenReader(authority.respond(to: query(digest: [UInt8](repeating: 1, count: 20))))
            #expect(reply.status == 2)
            #expect(reply.failInfo == PKIFailure.badDataFormat.bitString)
        }

        @Test func rejectsAnotherPolicy() throws {
            let reply = try TokenReader(authority.respond(to: query(policy: [1, 2, 3, 4, 2])))
            #expect(reply.status == 2)
            #expect(reply.failInfo == PKIFailure.unacceptedPolicy.bitString)
        }

        @Test func rejectsBytesThatAreNotARequest() throws {
            let reply = try TokenReader(authority.respond(to: [0x01, 0x02, 0x03]))
            #expect(reply.status == 2)
            #expect(reply.failInfo == PKIFailure.badDataFormat.bitString)
        }

        // MARK: - Interoperability

        /// A standard verifier accepts the token against the test root, which
        /// checks the CMS structure, the signed attributes and the whole chain.
        @Test(.enabled(
            if: OpenSSL.installedVerifier != nil,
            "No installed openssl verifies signingCertificateV2 (macOS's LibreSSL 3.3.6 does not; brew install openssl@3)"))
        func openSSLVerifiesTheToken() throws {
            let openssl = try #require(OpenSSL.installedVerifier)
            let digest = Array(SHA256.hash(data: Data("asset".utf8)))
            let reply = authority.respond(to: try query(digest: digest, nonce: [0x42], certificateRequested: true))

            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let replyFile = directory.appendingPathComponent("reply.tsr")
            let rootFile = directory.appendingPathComponent("root.pem")
            let untrustedFile = directory.appendingPathComponent("untrusted.pem")
            try Data(reply).write(to: replyFile)
            try credential.chain[2].serializeAsPEM().pemString.write(to: rootFile, atomically: true, encoding: .utf8)
            try credential.chain[0...1].map { try $0.serializeAsPEM().pemString }.joined(separator: "\n")
                .write(to: untrustedFile, atomically: true, encoding: .utf8)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: openssl)
            process.arguments = [
                "ts", "-verify", "-digest", digest.map { String(format: "%02x", $0) }.joined(), "-sha256",
                "-in", replyFile.path, "-CAfile", rootFile.path, "-untrusted", untrustedFile.path
            ]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            try process.run()
            process.waitUntilExit()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)

            #expect(process.terminationStatus == 0, "\(text)")
            #expect(text.contains("Verification: OK"), "\(text)")
        }

        // MARK: - Helpers

        /// A credential with the given serial number. Its certificate issues
        /// itself, since a token takes only its issuer, serial number and key.
        private static func credential(serialNumber: [UInt8]) throws -> TimeStampingCredential {
            let key = P256.Signing.PrivateKey()
            let name = try DistinguishedName { CommonName("Serial Number Test") }
            let certificate = try Certificate(
                version: .v3,
                serialNumber: Certificate.SerialNumber(bytes: serialNumber),
                publicKey: Certificate.PublicKey(key.publicKey),
                notValidBefore: Date(),
                notValidAfter: Date().addingTimeInterval(60 * 60),
                issuer: name,
                subject: name,
                signatureAlgorithm: .ecdsaWithSHA256,
                extensions: Certificate.Extensions(),
                issuerPrivateKey: Certificate.PrivateKey(key)
            )
            return TimeStampingCredential(certificate: certificate, privateKey: key, chain: [certificate])
        }

        private func query(
            algorithm: ASN1ObjectIdentifier = TimeStampOID.sha256, digest: [UInt8] = [UInt8](repeating: 0, count: 32),
            policy: ASN1ObjectIdentifier? = nil, nonce: [UInt8]? = nil, certificateRequested: Bool = false
        ) throws -> [UInt8] {
            try TimeStampQuery(
                algorithm: algorithm, digest: digest, policy: policy, nonce: nonce,
                certificateRequested: certificateRequested
            ).encoded()
        }
    }
}
