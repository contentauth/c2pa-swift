// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.

import Crypto
import Foundation
import SwiftASN1
import X509

/// The key and certificates a ``TimeStampAuthority`` signs tokens with.
struct TimeStampingCredential: Sendable {
    /// The authority's own certificate, carrying the critical `id-kp-timeStamping` EKU.
    let certificate: Certificate
    /// The private key matching ``certificate``.
    let privateKey: P256.Signing.PrivateKey
    /// The certificates a token includes when the request asks for them, leaf
    /// first: authority, intermediate, root.
    let chain: [Certificate]
}

/// A test-only RFC 3161 time-stamp authority.
///
/// Answers a DER `TimeStampReq` with a DER `TimeStampResp`: a granted token
/// for a well-formed request with an accepted message imprint, and a rejection
/// otherwise. The token is CMS SignedData over a `TSTInfo`, signed with ECDSA
/// P-256 and SHA-256, with the signed attributes RFC 3161 and RFC 5816 call
/// for: content type, message digest and the signing certificate. The
/// certificate is issued by the signing server's test CA, so no trust list
/// trusts the tokens.
final class TimeStampAuthority: Sendable {

    /// The accepted imprint algorithms, with their digest lengths.
    private static let acceptedAlgorithms: [ASN1ObjectIdentifier: Int] = [
        TimeStampOID.sha256: 32, TimeStampOID.sha384: 48, TimeStampOID.sha512: 64
    ]

    private let credential: TimeStampingCredential

    init(credential: TimeStampingCredential) {
        self.credential = credential
    }

    /// Returns the DER `TimeStampResp` for `request`, with `time` as the
    /// token's time. Never throws for bad input: a request that cannot be
    /// parsed, names an imprint algorithm other than SHA-256, SHA-384 or
    /// SHA-512, carries a digest of the wrong length for it, or asks for a
    /// policy other than the test policy gets a rejection.
    func respond(to request: [UInt8], at time: Date = Date()) -> [UInt8] {
        let response: TimeStampResponse
        if let parsed = try? TimeStampRequest(derEncoded: request) {
            response = respond(to: parsed, at: time)
        } else {
            response = .rejected(.badDataFormat, statusString: "The request is not a DER TimeStampReq")
        }
        if let encoded = try? Self.encode(response) { return encoded }
        // Nothing above writes an encoding that can fail, but a reply is owed either way.
        let fallback = TimeStampResponse.rejected(.badRequest, statusString: "The reply could not be encoded")
        return (try? Self.encode(fallback)) ?? []
    }

    private func respond(to request: TimeStampRequest, at time: Date) -> TimeStampResponse {
        guard let length = Self.acceptedAlgorithms[request.hashAlgorithm] else {
            return .rejected(.badAlg, statusString: "The message imprint must use SHA-256, SHA-384 or SHA-512")
        }
        guard request.hashedMessage.count == length else {
            return .rejected(.badDataFormat, statusString: "The message imprint is the wrong length for its algorithm")
        }
        // Issuing under any other policy would claim one this authority does not operate.
        if let policy = request.policy, policy != TimeStampOID.testPolicy {
            return .rejected(.unacceptedPolicy, statusString: "The only policy is \(TimeStampOID.testPolicy)")
        }
        do {
            return .granted(token: try token(for: request, at: time))
        } catch {
            return .rejected(.badRequest, statusString: "The token could not be signed")
        }
    }

    /// `ContentInfo { id-signedData, SignedData }` over the request's `TSTInfo`.
    private func token(for request: TimeStampRequest, at time: Date) throws -> [UInt8] {
        let info = TSTInfo(
            policy: TimeStampOID.testPolicy,
            hashAlgorithm: request.hashAlgorithm,
            hashedMessage: request.hashedMessage,
            serialNumber: UInt64.random(in: 1...UInt64(Int64.max)),
            genTime: try GeneralizedTime(time),
            nonce: request.nonce)
        let content = try Self.encode(info)
        let leaf = try Self.encode(credential.certificate)

        let attributes = [
            Attribute(type: TimeStampOID.contentType, value: try Self.encode(TimeStampOID.tstInfo)),
            Attribute(
                type: TimeStampOID.messageDigest,
                value: try Self.encode(ASN1OctetString(contentBytes: Array(SHA256.hash(data: content))[...]))),
            Attribute(
                type: TimeStampOID.signingCertificateV2,
                value: try Self.signingCertificateV2(hash: Array(SHA256.hash(data: leaf))))
        ]
        // The signature covers the attributes encoded as a DER SET, which sorts them.
        var signedSet = DER.Serializer()
        try signedSet.serializeSetOf(attributes)
        let signature = try credential.privateKey.signature(for: signedSet.serializedBytes).derRepresentation

        let contextZero = ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific)
        let certificates = request.certificateRequested ? try credential.chain.map { try ASN1Any(derEncoded: Self.encode($0)) } : nil
        var serializer = DER.Serializer()
        try serializer.appendConstructedNode(identifier: .sequence) { contentInfo in
            try contentInfo.serialize(TimeStampOID.signedData)
            try contentInfo.appendConstructedNode(identifier: contextZero) { explicit in
                try explicit.appendConstructedNode(identifier: .sequence) { signedData in
                    try signedData.serialize(3)
                    try signedData.serializeSetOf([AlgorithmIdentifier(TimeStampOID.sha256)])
                    try signedData.appendConstructedNode(identifier: .sequence) { encapsulated in
                        try encapsulated.serialize(TimeStampOID.tstInfo)
                        try encapsulated.appendConstructedNode(identifier: contextZero) { octets in
                            try octets.serialize(ASN1OctetString(contentBytes: content[...]))
                        }
                    }
                    if let certificates {
                        try signedData.serializeSetOf(certificates, identifier: contextZero)
                    }
                    try signedData.appendConstructedNode(identifier: .set) { signerInfos in
                        try signerInfos.appendConstructedNode(identifier: .sequence) { signerInfo in
                            try signerInfo.serialize(1)
                            try signerInfo.appendConstructedNode(identifier: .sequence) { issuerAndSerial in
                                try issuerAndSerial.serialize(credential.certificate.issuer)
                                // The bytes are the unsigned serial number; serialized as an
                                // unsigned INTEGER they take the leading zero a top bit needs,
                                // as in the certificate itself.
                                try issuerAndSerial.serialize(credential.certificate.serialNumber.bytes)
                            }
                            try AlgorithmIdentifier(TimeStampOID.sha256).serialize(into: &signerInfo)
                            try signerInfo.serializeSetOf(attributes, identifier: contextZero)
                            try AlgorithmIdentifier(TimeStampOID.ecdsaWithSHA256).serialize(into: &signerInfo)
                            try signerInfo.serialize(ASN1OctetString(contentBytes: Array(signature)[...]))
                        }
                    }
                }
            }
        }
        return serializer.serializedBytes
    }

    /// `SigningCertificateV2 ::= SEQUENCE { certs SEQUENCE OF ESSCertIDv2 }`, with
    /// one `ESSCertIDv2 ::= SEQUENCE { certHash OCTET STRING }`: the hash
    /// algorithm is the default, SHA-256, so it is left out, and so is the
    /// optional issuer and serial.
    private static func signingCertificateV2(hash: [UInt8]) throws -> [UInt8] {
        var serializer = DER.Serializer()
        try serializer.appendConstructedNode(identifier: .sequence) { signingCertificate in
            try signingCertificate.appendConstructedNode(identifier: .sequence) { certificates in
                try certificates.appendConstructedNode(identifier: .sequence) { essCertID in
                    try essCertID.serialize(ASN1OctetString(contentBytes: hash[...]))
                }
            }
        }
        return serializer.serializedBytes
    }

    private static func encode<T: DERSerializable>(_ value: T) throws -> [UInt8] {
        var serializer = DER.Serializer()
        try serializer.serialize(value)
        return serializer.serializedBytes
    }
}

/// `Attribute ::= SEQUENCE { attrType OBJECT IDENTIFIER, attrValues SET OF AttributeValue }`,
/// with one value, given as its DER.
private struct Attribute: DERSerializable {
    let type: ASN1ObjectIdentifier
    let value: [UInt8]

    func serialize(into coder: inout DER.Serializer) throws {
        try coder.appendConstructedNode(identifier: .sequence) { attribute in
            try attribute.serialize(type)
            try attribute.appendConstructedNode(identifier: .set) { values in
                try values.serialize(ASN1Any(derEncoded: value))
            }
        }
    }
}
