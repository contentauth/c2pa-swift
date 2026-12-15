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
import Testing

extension ServerTests {

    struct TimeStampProtocolTests {

        @Test func parsesARequestWithEveryField() throws {
            let digest = [UInt8](repeating: 0xAB, count: 48)
            let der = try TimeStampQuery(
                algorithm: TimeStampOID.sha384, digest: digest, policy: TimeStampOID.testPolicy,
                nonce: [0x01, 0x02, 0x03], certificateRequested: true
            ).encoded()

            let request = try TimeStampRequest(derEncoded: der)

            #expect(request.hashAlgorithm == TimeStampOID.sha384)
            #expect(Array(request.hashedMessage) == digest)
            #expect(request.policy == TimeStampOID.testPolicy)
            #expect(request.nonce.map(Array.init) == [0x01, 0x02, 0x03])
            #expect(request.certificateRequested)
        }

        @Test func parsesARequestWithOnlyTheRequiredFields() throws {
            let der = try TimeStampQuery(algorithm: TimeStampOID.sha256, digest: [UInt8](repeating: 0, count: 32)).encoded()

            let request = try TimeStampRequest(derEncoded: der)

            #expect(request.hashAlgorithm == TimeStampOID.sha256)
            #expect(request.policy == nil)
            #expect(request.nonce == nil)
            #expect(!request.certificateRequested)
        }

        /// A nonce whose top bit is set is encoded with a leading zero byte. It
        /// has to come back exactly as sent, or the client rejects the token.
        @Test func keepsANonceWithItsTopBitSetByteForByte() throws {
            let der = try TimeStampQuery(
                algorithm: TimeStampOID.sha256, digest: [UInt8](repeating: 0, count: 32), nonce: [0x00, 0x80, 0x01]
            ).encoded()

            let request = try TimeStampRequest(derEncoded: der)

            #expect(request.nonce.map(Array.init) == [0x00, 0x80, 0x01])
        }

        /// A request whose algorithm identifier has no parameters, as some
        /// clients send, parses the same as one with a NULL.
        @Test func parsesAnAlgorithmWithoutParameters() throws {
            let der = try TimeStampQuery(
                algorithm: TimeStampOID.sha256, digest: [UInt8](repeating: 0, count: 32), algorithmParameters: false
            ).encoded()

            #expect(try TimeStampRequest(derEncoded: der).hashAlgorithm == TimeStampOID.sha256)
        }

        @Test func refusesBytesThatAreNotARequest() {
            #expect(throws: (any Error).self) {
                _ = try TimeStampRequest(derEncoded: [0x30, 0x03, 0x02])
            }
        }

        @Test(arguments: [
            (PKIFailure.unacceptedPolicy, [UInt8]([0x00, 0x01]), 0),
            (PKIFailure.badAlg, [UInt8]([0x80]), 7),
            (PKIFailure.badRequest, [UInt8]([0x20]), 5),
            (PKIFailure.badDataFormat, [UInt8]([0x04]), 2)
        ])
        func encodesARejectionWithItsFailureBit(failure: PKIFailure, bytes: [UInt8], paddingBits: Int) throws {
            var serializer = DER.Serializer()
            try serializer.serialize(TimeStampResponse.rejected(failure, statusString: "no"))

            let status = try statusInfo(of: serializer.serializedBytes)

            #expect(status.status == 2)
            #expect(status.text == "no")
            #expect(status.failInfo.map { Array($0.bytes) } == bytes)
            #expect(status.failInfo?.paddingBits == paddingBits)
        }

        @Test func encodesAGrantWithItsToken() throws {
            let token: [UInt8] = [0x30, 0x03, 0x02, 0x01, 0x07]
            var serializer = DER.Serializer()
            try serializer.serialize(TimeStampResponse.granted(token: token))

            let (status, rest) = try parseResponse(serializer.serializedBytes)

            #expect(status.status == 0)
            #expect(status.failInfo == nil)
            #expect(rest == token)
        }

        // MARK: - Helpers

        private struct StatusInfo {
            var status: Int
            var text: String?
            var failInfo: ASN1BitString?
        }

        private func statusInfo(of response: [UInt8]) throws -> StatusInfo {
            try parseResponse(response).0
        }

        /// The PKIStatusInfo of a TimeStampResp, and the token's DER when there is one.
        private func parseResponse(_ der: [UInt8]) throws -> (StatusInfo, [UInt8]?) {
            try DER.sequence(DER.parse(der), identifier: .sequence) { nodes in
                let first = nodes.next()
                let status = try DER.sequence(try #require(first), identifier: .sequence) { fields in
                    let status = try Int(derEncoded: &fields)
                    var text: String?
                    var failInfo: ASN1BitString?
                    if let node = fields.next() {
                        if node.identifier == .sequence {
                            text = try DER.sequence(node, identifier: .sequence) { strings in
                                try String(ASN1UTF8String(derEncoded: &strings))
                            }
                            if let next = fields.next() { failInfo = try ASN1BitString(derEncoded: next) }
                        } else {
                            failInfo = try ASN1BitString(derEncoded: node)
                        }
                    }
                    return StatusInfo(status: status, text: text, failInfo: failInfo)
                }
                var token: [UInt8]?
                if let node = nodes.next() {
                    var serializer = DER.Serializer()
                    serializer.serialize(node)
                    token = serializer.serializedBytes
                }
                return (status, token)
            }
        }
    }
}

/// Builds the DER TimeStampReq a client would send.
struct TimeStampQuery: DERSerializable {
    var algorithm: ASN1ObjectIdentifier
    var digest: [UInt8]
    var policy: ASN1ObjectIdentifier?
    var nonce: [UInt8]?
    var certificateRequested = false
    var algorithmParameters = true

    init(
        algorithm: ASN1ObjectIdentifier, digest: [UInt8], policy: ASN1ObjectIdentifier? = nil, nonce: [UInt8]? = nil,
        certificateRequested: Bool = false, algorithmParameters: Bool = true
    ) {
        self.algorithm = algorithm
        self.digest = digest
        self.policy = policy
        self.nonce = nonce
        self.certificateRequested = certificateRequested
        self.algorithmParameters = algorithmParameters
    }

    func encoded() throws -> [UInt8] {
        var serializer = DER.Serializer()
        try serializer.serialize(self)
        return serializer.serializedBytes
    }

    func serialize(into coder: inout DER.Serializer) throws {
        try coder.appendConstructedNode(identifier: .sequence) { request in
            try request.serialize(1)
            try request.appendConstructedNode(identifier: .sequence) { imprint in
                try imprint.appendConstructedNode(identifier: .sequence) { identifier in
                    try identifier.serialize(algorithm)
                    if algorithmParameters { try identifier.serialize(ASN1Null()) }
                }
                try imprint.serialize(ASN1OctetString(contentBytes: digest[...]))
            }
            if let policy { try request.serialize(policy) }
            if let nonce {
                request.appendPrimitiveNode(identifier: .integer) { $0.append(contentsOf: nonce) }
            }
            if certificateRequested { try request.serialize(true) }
        }
    }
}
