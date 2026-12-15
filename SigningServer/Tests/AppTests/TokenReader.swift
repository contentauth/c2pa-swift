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
import SwiftASN1
import X509

/// Reads a DER TimeStampResp back into the parts the tests check. It walks
/// the structure independently of how the authority wrote it.
struct TokenReader {
    var status: Int
    var failInfo: ASN1BitString?

    // The token, when the status is granted.
    var contentType: ASN1ObjectIdentifier?
    var encapsulatedContentType: ASN1ObjectIdentifier?
    var encapsulatedContent: [UInt8] = []
    /// DER of each certificate the token carries, or nil when it carries none.
    var certificates: [[UInt8]]?
    /// The signed attributes as they are signed: a DER SET, tag 0x31.
    var signedAttributes: [UInt8] = []
    /// The first value of each signed attribute, by type.
    var attributeValues: [ASN1ObjectIdentifier: ASN1Node] = [:]
    var digestAlgorithm: ASN1ObjectIdentifier?
    var signatureAlgorithm: ASN1ObjectIdentifier?
    var signature: [UInt8] = []
    /// DER of the issuer and of the serial number that identify the signer.
    var signerIssuer: [UInt8] = []
    var signerSerialNumber: [UInt8] = []

    init(_ response: [UInt8]) throws {
        let (status, failInfo, token) = try DER.sequence(DER.parse(response), identifier: .sequence) { nodes in
            let first = nodes.next()
            let (status, failInfo) = try DER.sequence(first.unwrapped(), identifier: .sequence) { fields in
                let status = try Int(derEncoded: &fields)
                var failInfo: ASN1BitString?
                while let node = fields.next() {
                    if node.identifier == .bitString { failInfo = try ASN1BitString(derEncoded: node) }
                }
                return (status, failInfo)
            }
            return (status, failInfo, nodes.next())
        }
        self.status = status
        self.failInfo = failInfo
        if let token { try readToken(token) }
    }

    /// The TSTInfo the token carries.
    var tstInfo: TSTInfoFields {
        get throws { try TSTInfoFields(encapsulatedContent) }
    }

    private mutating func readToken(_ node: ASN1Node) throws {
        let signedData = try DER.sequence(node, identifier: .sequence) { nodes in
            contentType = try ASN1ObjectIdentifier(derEncoded: &nodes)
            return try DER.explicitlyTagged(nodes.next().unwrapped(), tagNumber: 0, tagClass: .contextSpecific) { $0 }
        }
        try DER.sequence(signedData, identifier: .sequence) { nodes in
            _ = try Int(derEncoded: &nodes)
            _ = nodes.next()  // digestAlgorithms
            try DER.sequence(nodes.next().unwrapped(), identifier: .sequence) { content in
                encapsulatedContentType = try ASN1ObjectIdentifier(derEncoded: &content)
                encapsulatedContent = try DER.explicitlyTagged(
                    content.next().unwrapped(), tagNumber: 0, tagClass: .contextSpecific
                ) { try Array(ASN1OctetString(derEncoded: $0).bytes) }
            }
            var next = try nodes.next().unwrapped()
            if next.identifier == ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific) {
                guard case .constructed(let children) = next.content else { throw ReadError.malformed }
                certificates = children.map { Array($0.encodedBytes) }
                next = try nodes.next().unwrapped()
            }
            try DER.set(next, identifier: .set) { signerInfos in
                try readSignerInfo(signerInfos.next().unwrapped())
            }
        }
    }

    private mutating func readSignerInfo(_ node: ASN1Node) throws {
        try DER.sequence(node, identifier: .sequence) { fields in
            _ = try Int(derEncoded: &fields)
            try DER.sequence(fields.next().unwrapped(), identifier: .sequence) { sid in
                signerIssuer = try Array(sid.next().unwrapped().encodedBytes)
                signerSerialNumber = try Array(sid.next().unwrapped().encodedBytes)
            }
            digestAlgorithm = try Self.algorithm(fields.next().unwrapped())
            let attributes = try fields.next().unwrapped()
            guard attributes.identifier == ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific),
                case .constructed(let children) = attributes.content
            else { throw ReadError.malformed }
            var set = Array(attributes.encodedBytes)
            set[0] = 0x31
            signedAttributes = set
            for attribute in children {
                try DER.sequence(attribute, identifier: .sequence) { parts in
                    let type = try ASN1ObjectIdentifier(derEncoded: &parts)
                    try DER.set(parts.next().unwrapped(), identifier: .set) { values in
                        attributeValues[type] = values.next()
                    }
                }
            }
            signatureAlgorithm = try Self.algorithm(fields.next().unwrapped())
            signature = try Array(ASN1OctetString(derEncoded: &fields).bytes)
        }
    }

    private static func algorithm(_ node: ASN1Node) throws -> ASN1ObjectIdentifier {
        try DER.sequence(node, identifier: .sequence) { fields in
            let oid = try ASN1ObjectIdentifier(derEncoded: &fields)
            while fields.next() != nil {}
            return oid
        }
    }

    /// The certHash of the single ESSCertIDv2 in a signingCertificateV2 value.
    static func certificateHash(_ value: ASN1Node) throws -> [UInt8] {
        try DER.sequence(value, identifier: .sequence) { signingCertificate in
            try DER.sequence(signingCertificate.next().unwrapped(), identifier: .sequence) { certificates in
                try DER.sequence(certificates.next().unwrapped(), identifier: .sequence) { essCertID in
                    try Array(ASN1OctetString(derEncoded: &essCertID).bytes)
                }
            }
        }
    }

    /// DER of a certificate's issuer and serial number, as its own
    /// TBSCertificate encodes them: what a verifier matches the signer against.
    static func issuerAndSerialNumber(of certificate: Certificate) throws -> (issuer: [UInt8], serialNumber: [UInt8]) {
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        return try DER.sequence(DER.parse(serializer.serializedBytes), identifier: .sequence) { parts in
            let fields = try DER.sequence(parts.next().unwrapped(), identifier: .sequence) { tbs in
                _ = tbs.next()  // version
                let serialNumber = try tbs.next().unwrapped()
                _ = tbs.next()  // signature
                let issuer = try tbs.next().unwrapped()
                while tbs.next() != nil {}
                return (issuer: Array(issuer.encodedBytes), serialNumber: Array(serialNumber.encodedBytes))
            }
            while parts.next() != nil {}
            return fields
        }
    }

    enum ReadError: Error {
        case malformed
    }
}

/// The TSTInfo fields the tests check.
struct TSTInfoFields {
    var policy: ASN1ObjectIdentifier
    var hashAlgorithm: ASN1ObjectIdentifier
    var hashedMessage: [UInt8]
    var serialNumber: [UInt8]
    var genTime: GeneralizedTime
    var nonce: [UInt8]?

    init(_ der: [UInt8]) throws {
        (policy, hashAlgorithm, hashedMessage, serialNumber, genTime, nonce) = try DER.sequence(
            DER.parse(der), identifier: .sequence
        ) { fields in
            _ = try Int(derEncoded: &fields)
            let policy = try ASN1ObjectIdentifier(derEncoded: &fields)
            let (algorithm, message) = try MessageImprint.parse(fields.next().unwrapped())
            let serial = try fields.next().unwrapped()
            guard case .primitive(let serialBytes) = serial.content else { throw TokenReader.ReadError.malformed }
            let genTime = try GeneralizedTime(derEncoded: &fields)
            var nonce: [UInt8]?
            if let node = fields.next(), node.identifier == .integer, case .primitive(let bytes) = node.content {
                nonce = Array(bytes)
            }
            return (policy, algorithm, Array(message), Array(serialBytes), genTime, nonce)
        }
    }
}

extension Optional {
    func unwrapped() throws -> Wrapped {
        guard let self else { throw TokenReader.ReadError.malformed }
        return self
    }
}
