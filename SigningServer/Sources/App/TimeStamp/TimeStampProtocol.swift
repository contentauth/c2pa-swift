// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.

import Foundation
import SwiftASN1

/// The object identifiers an RFC 3161 time-stamp authority names.
enum TimeStampOID {
    static let sha256: ASN1ObjectIdentifier = [2, 16, 840, 1, 101, 3, 4, 2, 1]
    static let sha384: ASN1ObjectIdentifier = [2, 16, 840, 1, 101, 3, 4, 2, 2]
    static let sha512: ASN1ObjectIdentifier = [2, 16, 840, 1, 101, 3, 4, 2, 3]

    /// Placeholder policy for test tokens.
    static let testPolicy: ASN1ObjectIdentifier = [1, 2, 3, 4, 1]

    /// id-ct-TSTInfo, the content type of a time-stamp token's payload.
    static let tstInfo: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 9, 16, 1, 4]
    /// id-signedData, the CMS content type of the token.
    static let signedData: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 7, 2]

    /// The signed attributes a token carries.
    static let contentType: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 9, 3]
    static let messageDigest: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 9, 4]
    static let signingCertificateV2: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 9, 16, 2, 47]

    static let ecdsaWithSHA256: ASN1ObjectIdentifier = [1, 2, 840, 10045, 4, 3, 2]

    /// id-kp-timeStamping, the extended key usage of a time-stamping certificate.
    static let timeStamping: ASN1ObjectIdentifier = [1, 3, 6, 1, 5, 5, 7, 3, 8]
}

/// The fields of an RFC 3161 `TimeStampReq` the authority acts on:
///
///     TimeStampReq ::= SEQUENCE {
///         version         INTEGER { v1(1) },
///         messageImprint  MessageImprint,
///         reqPolicy       TSAPolicyId OPTIONAL,
///         nonce           INTEGER OPTIONAL,
///         certReq         BOOLEAN DEFAULT FALSE,
///         extensions      [0] IMPLICIT Extensions OPTIONAL }
///
/// Extensions are accepted and ignored.
struct TimeStampRequest: DERParseable {
    var hashAlgorithm: ASN1ObjectIdentifier
    var hashedMessage: ArraySlice<UInt8>
    var policy: ASN1ObjectIdentifier?
    /// The nonce's INTEGER content octets, kept as sent so the token can echo
    /// them exactly.
    var nonce: ArraySlice<UInt8>?
    var certificateRequested: Bool

    init(derEncoded rootNode: ASN1Node) throws {
        self = try DER.sequence(rootNode, identifier: .sequence) { nodes in
            let version = try Int(derEncoded: &nodes)
            guard version == 1 else {
                throw ASN1Error.invalidASN1Object(reason: "TimeStampReq version \(version)")
            }
            let (algorithm, message) = try MessageImprint.parse(try nodes.next().unwrap())

            var request = TimeStampRequest(
                hashAlgorithm: algorithm, hashedMessage: message, policy: nil, nonce: nil, certificateRequested: false)
            var node = nodes.next()
            if let current = node, current.identifier == .objectIdentifier {
                request.policy = try ASN1ObjectIdentifier(derEncoded: current)
                node = nodes.next()
            }
            if let current = node, current.identifier == .integer {
                // Parsing as an integer checks the encoding is minimal.
                _ = try ArraySlice<UInt8>(derEncoded: current)
                guard case .primitive(let content) = current.content else {
                    throw ASN1Error.invalidASN1Object(reason: "constructed nonce")
                }
                request.nonce = content
                node = nodes.next()
            }
            if let current = node, current.identifier == .boolean {
                request.certificateRequested = try Bool(derEncoded: current)
                node = nodes.next()
            }
            if let current = node, current.identifier == ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific) {
                node = nodes.next()
            }
            guard node == nil else {
                throw ASN1Error.invalidASN1Object(reason: "unexpected field in TimeStampReq")
            }
            return request
        }
    }

    private init(
        hashAlgorithm: ASN1ObjectIdentifier, hashedMessage: ArraySlice<UInt8>, policy: ASN1ObjectIdentifier?,
        nonce: ArraySlice<UInt8>?, certificateRequested: Bool
    ) {
        self.hashAlgorithm = hashAlgorithm
        self.hashedMessage = hashedMessage
        self.policy = policy
        self.nonce = nonce
        self.certificateRequested = certificateRequested
    }
}

/// `MessageImprint ::= SEQUENCE { hashAlgorithm AlgorithmIdentifier, hashedMessage OCTET STRING }`
enum MessageImprint {

    /// The algorithm and digest of an imprint. The algorithm's parameters may
    /// be NULL or absent.
    static func parse(_ node: ASN1Node) throws -> (ASN1ObjectIdentifier, ArraySlice<UInt8>) {
        try DER.sequence(node, identifier: .sequence) { nodes in
            let algorithm = try DER.sequence(try nodes.next().unwrap(), identifier: .sequence) { identifier in
                let oid = try ASN1ObjectIdentifier(derEncoded: &identifier)
                if let parameters = identifier.next() { _ = try ASN1Null(derEncoded: parameters) }
                return oid
            }
            let message = try ASN1OctetString(derEncoded: &nodes).bytes
            return (algorithm, message)
        }
    }

    static func serialize(
        algorithm: ASN1ObjectIdentifier, message: ArraySlice<UInt8>, into coder: inout DER.Serializer
    ) throws {
        try coder.appendConstructedNode(identifier: .sequence) { imprint in
            try AlgorithmIdentifier(algorithm).serialize(into: &imprint)
            try imprint.serialize(ASN1OctetString(contentBytes: message))
        }
    }
}

/// `AlgorithmIdentifier ::= SEQUENCE { algorithm OBJECT IDENTIFIER, parameters ANY OPTIONAL }`
///
/// Digest algorithms are written with NULL parameters, as RFC 5754 allows
/// and clients expect; ECDSA signature algorithms with none, as RFC 5758
/// requires.
struct AlgorithmIdentifier: DERSerializable {
    var algorithm: ASN1ObjectIdentifier

    init(_ algorithm: ASN1ObjectIdentifier) {
        self.algorithm = algorithm
    }

    func serialize(into coder: inout DER.Serializer) throws {
        try coder.appendConstructedNode(identifier: .sequence) { identifier in
            try identifier.serialize(algorithm)
            if algorithm != TimeStampOID.ecdsaWithSHA256 { try identifier.serialize(ASN1Null()) }
        }
    }
}

/// The payload of a time-stamp token:
///
///     TSTInfo ::= SEQUENCE {
///         version         INTEGER { v1(1) },
///         policy          TSAPolicyId,
///         messageImprint  MessageImprint,
///         serialNumber    INTEGER,
///         genTime         GeneralizedTime,
///         nonce           INTEGER OPTIONAL }
///
/// Accuracy, ordering, the TSA name and extensions are left out.
struct TSTInfo: DERSerializable {
    var policy: ASN1ObjectIdentifier
    var hashAlgorithm: ASN1ObjectIdentifier
    var hashedMessage: ArraySlice<UInt8>
    var serialNumber: UInt64
    var genTime: GeneralizedTime
    var nonce: ArraySlice<UInt8>?

    func serialize(into coder: inout DER.Serializer) throws {
        try coder.appendConstructedNode(identifier: .sequence) { info in
            try info.serialize(1)
            try info.serialize(policy)
            try MessageImprint.serialize(algorithm: hashAlgorithm, message: hashedMessage, into: &info)
            try info.serialize(serialNumber)
            try info.serialize(genTime)
            if let nonce {
                info.appendPrimitiveNode(identifier: .integer) { $0.append(contentsOf: nonce) }
            }
        }
    }
}

extension GeneralizedTime {

    /// The time in UTC, to the whole second.
    init(_ date: Date) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        try self.init(
            year: parts.year!, month: parts.month!, day: parts.day!, hours: parts.hour!, minutes: parts.minute!,
            seconds: parts.second!, fractionalSeconds: 0)
    }
}

/// The failure reasons a rejection names: bit positions in the
/// `PKIFailureInfo` BIT STRING.
enum PKIFailure: Int, Sendable {
    case badAlg = 0
    case badRequest = 2
    case badDataFormat = 5
    case unacceptedPolicy = 15

    /// The named bit, as DER writes it: only the bytes up to the set bit, and
    /// the unused bits after it counted as padding.
    var bitString: ASN1BitString {
        var bytes = [UInt8](repeating: 0, count: rawValue / 8 + 1)
        bytes[rawValue / 8] = 0x80 >> (rawValue % 8)
        return ASN1BitString(bytes: bytes[...], paddingBits: 7 - rawValue % 8)
    }
}

/// An RFC 3161 `TimeStampResp`:
///
///     TimeStampResp ::= SEQUENCE {
///         status          PKIStatusInfo,
///         timeStampToken  TimeStampToken OPTIONAL }
///
///     PKIStatusInfo ::= SEQUENCE {
///         status          PKIStatus,
///         statusString    PKIFreeText OPTIONAL,
///         failInfo        PKIFailureInfo OPTIONAL }
enum TimeStampResponse: DERSerializable {
    /// Status granted (0), with the DER token.
    case granted(token: [UInt8])
    /// Status rejection (2), with why.
    case rejected(PKIFailure, statusString: String)

    func serialize(into coder: inout DER.Serializer) throws {
        try coder.appendConstructedNode(identifier: .sequence) { response in
            switch self {
            case .granted(let token):
                try response.appendConstructedNode(identifier: .sequence) { status in
                    try status.serialize(0)
                }
                try response.serialize(ASN1Any(derEncoded: token))
            case .rejected(let failure, let text):
                try response.appendConstructedNode(identifier: .sequence) { status in
                    try status.serialize(2)
                    try status.appendConstructedNode(identifier: .sequence) { freeText in
                        try freeText.serialize(ASN1UTF8String(text))
                    }
                    try status.serialize(failure.bitString)
                }
            }
        }
    }
}

extension Optional {
    fileprivate func unwrap() throws -> Wrapped {
        guard let self else { throw ASN1Error.invalidASN1Object(reason: "missing field") }
        return self
    }
}
