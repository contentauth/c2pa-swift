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
//  TestEnvironment.swift
//

import Foundation
import Security
import SwiftASN1
import Testing

/// What the current run can reach: a Secure Enclave, a persistent keychain,
/// the signing server, the timestamp authority. Suites gate on these through
/// the traits below, so a test that cannot run here shows as skipped with the
/// reason, never as passed.
enum TestEnvironment {

    /// True on an iPhone or iPad, where the hardware and keychain suites always
    /// run: a probe never gets the chance to skip them on the phone.
    #if os(iOS) && !targetEnvironment(simulator)
    static let isPhysicalDevice = true
    #else
    static let isPhysicalDevice = false
    #endif

    /// The result of creating and deleting a permanent P-256 key the way the
    /// keychain tests do. Without a keychain entitlement (unsigned CI builds)
    /// this is errSecMissingEntitlement.
    static let keychainProbeStatus: OSStatus = {
        let tag = Fixtures.uniqueKeyTag("probe")
        defer { TestKeychain.deleteKey(tag: tag) }
        do {
            try TestKeychain.createKey(tag: tag)
            return errSecSuccess
        } catch TestKeychainError.keyCreationFailed(let status) {
            return status
        } catch {
            return errSecParam
        }
    }()

    static var keychainAvailable: Bool {
        isPhysicalDevice || keychainProbeStatus == errSecSuccess
    }

    /// On a device the URL comes from the host's Info.plist, which
    /// `make device-setup` points at this Mac; the test plan's loopback default
    /// would name the phone itself.
    static var signingServerURL: URL {
        if isPhysicalDevice,
            let configured = Bundle.main.object(forInfoDictionaryKey: "C2PASigningServerDeviceURL") as? String,
            let url = URL(string: configured), url.host != nil
        {
            return url
        }
        if let configured = ProcessInfo.processInfo.environment["SIGNING_SERVER_URL"],
            let url = URL(string: configured), url.host != nil
        {
            return url
        }
        return URL(string: "http://127.0.0.1:8080")!
    }

    static var signingServerToken: String {
        ProcessInfo.processInfo.environment["SIGNING_SERVER_TOKEN"] ?? "test-bearer-token-12345"
    }

    /// When true an unreachable server fails the run instead of skipping the
    /// server suites: always on a device, and under make tests-with-server or CI.
    static var signingServerRequired: Bool {
        isPhysicalDevice || ProcessInfo.processInfo.environment["C2PA_REQUIRE_SIGNING_SERVER"] == "1"
    }

    /// What to run when the server cannot be reached. On a device the URL
    /// comes from make device-setup; without it the plan's loopback default
    /// names the phone itself.
    static var signingServerInstructions: String {
        isPhysicalDevice
            ? "Run make device-setup and make signing-server-start-lan on the Mac (or use make test-device), then run again."
            : "Start it with make signing-server-start (make tests-with-server starts and stops it for you)."
    }

    /// Fails the calling test, with the reason and the instructions, when the
    /// server is down.
    static func requireSigningServer(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let probe = await awaitSigningServer()
        try #require(
            probe == .reachable,
            "Signing server not reachable at \(signingServerURL): \(probe). \(signingServerInstructions)",
            sourceLocation: sourceLocation)
    }

    /// How long a server that is required gets to answer. On a run that starved the simulator,
    /// ten-second attempts went unanswered for over a minute although the server was up, and
    /// the probe failed the run.
    static let signingServerPatience: Duration = .seconds(180)

    /// Repeats `probe` until the server answers, nothing is listening, or
    /// `patience` runs out, and returns the last result.
    ///
    /// A parallel run on a simulator can keep one request waiting for most of a
    /// minute. The first attempt waits ten seconds, which a healthy run never
    /// needs. Each attempt after an unanswered one waits twice as long, up to a
    /// minute, so a slow run gets its answer and a quick one is not held up.
    static func awaitSigningServer(
        patience: Duration = signingServerPatience,
        pause: Duration = .seconds(1),
        probe: (_ timeout: TimeInterval) async -> SigningServerProbe = { await probeSigningServer(timeout: $0) }
    ) async -> SigningServerProbe {
        let deadline = ContinuousClock.now + patience
        var timeout: TimeInterval = 10
        while true {
            let result = await probe(timeout)
            guard case .unanswered = result, ContinuousClock.now < deadline else { return result }
            guard (try? await Task.sleep(for: pause)) != nil else { return result }
            timeout = min(timeout * 2, 60)
        }
    }

    /// One request to the server's health endpoint.
    static func probeSigningServer(timeout: TimeInterval) async -> SigningServerProbe {
        var request = URLRequest(url: signingServerURL.appendingPathComponent("health"))
        request.timeoutInterval = timeout
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else {
                return .unanswered("the response was not HTTP")
            }
            return status == 200 ? .reachable : .unanswered("HTTP \(status)")
        } catch let error as URLError where error.code == .cannotConnectToHost {
            return .notListening(error.localizedDescription)
        } catch {
            let error = error as NSError
            return .unanswered("\(error.localizedDescription) (\(error.domain) \(error.code))")
        }
    }

    /// The public timestamp authority. One test signs through it, so the path
    /// through a real authority stays covered; the others use the signing
    /// server's own. The CAWG settings fixtures name it too.
    static let timestampAuthorityURL = URL(string: "http://timestamp.digicert.com")!

    /// The signing server's RFC 3161 timestamp authority, which answers
    /// whenever the server does. No trust list includes its certificate, so
    /// c2pa reports its tokens as untrusted, informationally, and still
    /// reports their time.
    static var localTimestampAuthorityURL: URL {
        signingServerURL.appendingPathComponent("api/v1/timestamp")
    }

    /// Whether the timestamp authority answered, asked once and shared by every
    /// test that signs through it.
    static let timestampAuthorityAnswers = Task { await probeTimestampAuthority(timeout: 10) }

    /// Runs a step that signs through the public timestamp authority and returns what it
    /// produced, or `nil` when the authority dropped the request.
    ///
    /// The authority answered when the run began, or the test would have been skipped. It also
    /// drops single requests now and then, which no run controls. A failure that names it is
    /// recorded as a known intermittent issue, so it shows in the results without failing the
    /// test. Anything else the step throws, and any expectation that fails inside it, is a
    /// failure as usual.
    static func throughTimestampAuthority<T>(
        sourceLocation: SourceLocation = #_sourceLocation, _ step: () throws -> T
    ) throws -> T? {
        var result: T?
        try withKnownIssue(
            "The public timestamp authority dropped a request", isIntermittent: true, sourceLocation: sourceLocation
        ) {
            result = try step()
        } matching: { issue in
            issue.error.map(namesTimestampAuthority) ?? false
        }
        return result
    }

    /// Whether an error is c2pa reporting that its request to the timestamp authority failed.
    /// c2pa names the URL it could not reach in the message.
    static func namesTimestampAuthority(_ error: any Error) -> Bool {
        let host = timestampAuthorityURL.host ?? timestampAuthorityURL.absoluteString
        return String(describing: error).contains(host)
    }

    /// One timestamp query to the authority. True when it answers the way
    /// signing through it needs: an offline machine, a sandboxed runner and an
    /// outage all come back false.
    static func probeTimestampAuthority(timeout: TimeInterval) async -> Bool {
        var request = URLRequest(url: timestampAuthorityURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/timestamp-query", forHTTPHeaderField: "Content-Type")
        do {
            var serializer = DER.Serializer()
            try serializer.serialize(TimestampQuery(digest: [UInt8](repeating: 0, count: 32)))
            request.httpBody = Data(serializer.serializedBytes)
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }
}

/// The fields of an RFC 3161 TimeStampReq that a query needs:
///
///     TimeStampReq ::= SEQUENCE {
///         version         INTEGER { v1(1) },
///         messageImprint  SEQUENCE {
///             hashAlgorithm   AlgorithmIdentifier,
///             hashedMessage   OCTET STRING },
///         certReq         BOOLEAN }
private struct TimestampQuery: DERSerializable {
    private static let sha256: ASN1ObjectIdentifier = [2, 16, 840, 1, 101, 3, 4, 2, 1]

    /// The SHA-256 digest to timestamp. The probe sends zeros, since only
    /// whether the authority answers matters.
    let digest: [UInt8]

    func serialize(into coder: inout DER.Serializer) throws {
        try coder.appendConstructedNode(identifier: .sequence) { request in
            try request.serialize(1)  // version
            try request.appendConstructedNode(identifier: .sequence) { imprint in
                try imprint.appendConstructedNode(identifier: .sequence) { algorithm in
                    try algorithm.serialize(Self.sha256)
                    try algorithm.serialize(ASN1Null())
                }
                try imprint.serialize(ASN1OctetString(contentBytes: digest[...]))
            }
            // Ask for the authority's certificate, as signing does.
            try request.serialize(true)
        }
    }
}

/// How a probe of the signing server's health endpoint ended.
enum SigningServerProbe: Equatable, CustomStringConvertible {
    case reachable
    /// Nothing accepted the connection. Asking again will not change that.
    case notListening(String)
    /// No answer in time, or the wrong one. A busy run can cause this, so it
    /// is worth another attempt.
    case unanswered(String)

    var description: String {
        switch self {
        case .reachable: "reachable"
        case .notListening(let reason), .unanswered(let reason): reason
        }
    }
}

extension Trait where Self == ConditionTrait {

    /// A physical device only. A simulator has no Secure Enclave, whatever its
    /// keychain can do, so this never follows `requiresKeychain`.
    static var requiresSecureEnclave: Self {
        .enabled(if: TestEnvironment.isPhysicalDevice, "Requires a physical iOS device with a Secure Enclave")
    }

    static var requiresKeychain: Self {
        .enabled(
            if: TestEnvironment.keychainAvailable,
            Comment(rawValue: "Persistent keychain unavailable (OSStatus \(TestEnvironment.keychainProbeStatus))"))
    }

    static var requiresSigningServer: Self {
        .enabled(Comment(rawValue: "Signing server not reachable at \(TestEnvironment.signingServerURL)")) {
            if TestEnvironment.signingServerRequired { return true }
            // One short attempt: an optional server that is down should skip
            // its suites promptly, not hold the run up.
            return await TestEnvironment.probeSigningServer(timeout: 5) == .reachable
        }
    }

    /// For tests that sign through the public timestamp authority, which no
    /// run controls: when it does not answer they skip instead of failing.
    static var requiresTimestampAuthority: Self {
        .enabled(Comment(rawValue: "Timestamp authority not reachable at \(TestEnvironment.timestampAuthorityURL)")) {
            await TestEnvironment.timestampAuthorityAnswers.value
        }
    }
}
