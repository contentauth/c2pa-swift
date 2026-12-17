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
//  WebServiceSignerTests.swift
//

import C2PA
import Foundation
import Testing

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers every request the same way, with one status or one connection
/// error, and records the requests, so a WebServiceSigner's outgoing request
/// and its handling of the answer can be checked without a server.
private final class RecordingURLProtocol: URLProtocol {
    enum Answer {
        case status(Int)
        case failure(URLError.Code)
    }

    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var answer = Answer.status(401)
        private var requests: [URLRequest] = []

        func reset(answer: Answer) {
            lock.lock()
            defer { lock.unlock() }
            self.answer = answer
            requests = []
        }

        func record(_ request: URLRequest) -> Answer {
            lock.lock()
            defer { lock.unlock() }
            requests.append(request)
            return answer
        }

        var recorded: [URLRequest] {
            lock.lock()
            defer { lock.unlock() }
            return requests
        }
    }

    static let state = State()

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        switch Self.state.record(request) {
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .status(let status):
            guard let url = request.url,
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    /// A session whose every request gets `answer`. The caller invalidates it.
    static func session(answering answer: Answer) -> URLSession {
        state.reset(answer: answer)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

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

@Suite(.serialized) struct WebServiceSignerTests {

    // MARK: - Without a server

    /// The bearer token and custom headers reach the configuration request,
    /// and a non-200 answer surfaces as SignerError.httpError.
    @Test func webServiceSignerCreation() async throws {
        let session = RecordingURLProtocol.session(answering: .status(401))
        defer { session.invalidateAndCancel() }

        let signer = WebServiceSigner(
            configurationEndpoint: try #require(URL(string: "https://example.com/config")),
            bearerToken: "test-token",
            headers: ["X-Custom-Header": "test-value", "Authorization": "overridden"],
            urlSession: session)
        let error = await #expect(throws: SignerError.self) { try await signer.createSigner() }
        guard case .httpError(let status) = error else {
            Issue.record("expected .httpError, got \(String(describing: error))")
            return
        }
        #expect(status == 401)

        let request = try #require(RecordingURLProtocol.state.recorded.first)
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token", "the bearer token wins over a custom Authorization header")
        #expect(request.value(forHTTPHeaderField: "X-Custom-Header") == "test-value")
    }

    /// An endpoint that is not an HTTP(S) URL with a host is refused before any request is made.
    @Test(arguments: [
        "not-a-valid-url",
        "ftp://example.com/config",
        "file:///tmp/config.json",
        "https:///api/v1/c2pa/configuration",
        "http:config"
    ])
    func createSignerInvalidURL(endpoint: String) async throws {
        let session = RecordingURLProtocol.session(answering: .status(200))
        defer { session.invalidateAndCancel() }
        let signer = WebServiceSigner(configurationEndpoint: try #require(URL(string: endpoint)), urlSession: session)
        let error = await #expect(throws: SignerError.self) { try await signer.createSigner() }
        guard case .invalidURL = error else {
            Issue.record("expected .invalidURL, got \(String(describing: error))")
            return
        }
        #expect(RecordingURLProtocol.state.recorded.isEmpty)
    }

    /// The connection is refused by a stub, so the test does not depend on
    /// which ports happen to be free on the machine.
    @Test func createSignerConnectionFailure() async throws {
        let session = RecordingURLProtocol.session(answering: .failure(.cannotConnectToHost))
        defer { session.invalidateAndCancel() }
        let signer = WebServiceSigner(
            configurationEndpoint: try #require(URL(string: "https://example.com/config")), urlSession: session)
        let error = await #expect(throws: SignerError.self) { try await signer.createSigner() }
        guard case .serviceUnavailable(let underlying) = error else {
            Issue.record("expected .serviceUnavailable, got \(String(describing: error))")
            return
        }
        #expect((underlying as? URLError)?.code == .cannotConnectToHost)
    }

    /// A 200 answer whose body is not a configuration is an invalid response, not a decoding error.
    @Test func createSignerUnreadableConfiguration() async throws {
        let session = RecordingURLProtocol.session(answering: .status(200))
        defer { session.invalidateAndCancel() }
        let signer = WebServiceSigner(
            configurationEndpoint: try #require(URL(string: "https://example.com/config")), urlSession: session)
        let error = await #expect(throws: SignerError.self) { try await signer.createSigner() }
        guard case .invalidResponse = error else {
            Issue.record("expected .invalidResponse, got \(String(describing: error))")
            return
        }
    }

    /// The signer waits for each signing request on the thread that signs, which may be the
    /// main thread. A session that delivers on the main queue could then never deliver, so it
    /// is refused before any request is made.
    @Test func createSignerRefusesAMainQueueSession() async throws {
        RecordingURLProtocol.state.reset(answer: .status(200))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let session = URLSession(configuration: configuration, delegate: nil, delegateQueue: .main)
        defer { session.invalidateAndCancel() }
        let signer = WebServiceSigner(
            configurationEndpoint: try #require(URL(string: "https://example.com/config")), urlSession: session)
        await #expect(throws: C2PAError.self) { try await signer.createSigner() }
        #expect(RecordingURLProtocol.state.recorded.isEmpty)
    }

    /// An async signer that really signs with the test key produces a Valid manifest.
    @Test func asyncSignerCreation() throws {
        let key = try P256.Signing.PrivateKey(pemRepresentation: Fixtures.privateKeyPEM())
        let calls = CallRecorder()
        let signer = try Signer(algorithm: .es256, certificateChainPEM: Fixtures.certsPEM(), tsa: nil, asyncSigner: { data in
            calls.record(data.count)
            try await Task.sleep(nanoseconds: 1_000_000)
            return try key.signature(for: data).rawRepresentation
        })
        let store = try Fixtures.signAndRead(Builder(manifestJSON: Fixtures.createdManifestJSON(claimGenerator: "async_signer_test/1.0")), signer: signer)
        #expect(calls.recorded.count == 1)
        #expect(calls.recorded.first.map { $0 > 0 } == true)
        #expect(store.validationState == "Valid")
    }

    @Test func asyncSignerWithTSA() throws {
        let certs = try Fixtures.certsPEM()
        let without = try Signer(algorithm: .es256, certificateChainPEM: certs, tsa: nil, asyncSigner: { _ in Data(count: 64) })
        let with = try Signer(
            algorithm: .es256, certificateChainPEM: certs, tsa: URL(string: "http://timestamp.digicert.com"), asyncSigner: { _ in Data(count: 64) })
        #expect(try with.reserveSize() > 0)
        #expect(try with.reserveSize() >= without.reserveSize(), "a TSA must not shrink the reserve")
    }

    // MARK: - Against the signing server

    @Suite(.requiresSigningServer) struct WithServer {

        private func remoteSigner() async throws -> Signer {
            try await TestEnvironment.requireSigningServer()
            let signer = WebServiceSigner(
                configurationEndpoint: TestEnvironment.signingServerURL.appendingPathComponent("api/v1/c2pa/configuration"),
                bearerToken: TestEnvironment.signingServerToken)
            return try await signer.createSigner()
        }

        /// Configuration, remote signing and read-back through the signing
        /// server, whose configuration names its own timestamp authority.
        @Test func webServiceSignerWithLocalServer() async throws {
            let remote = try await remoteSigner()
            #expect(try remote.reserveSize() > 0)
            let store = try Fixtures.signAndRead(
                Builder(manifestJSON: Fixtures.createdManifestJSON(claimGenerator: "webservice_test/1.0")), signer: remote)
            #expect(try store.assertionLabels().contains("c2pa.test"))
            #expect(try store.signatureInfo()["time"] != nil)
            #expect(store.validationState == "Valid", "validation status: \(store.validationCodes)")
        }

        /// Created-assertion labels from the builder's context hold when the
        /// claim is signed remotely.
        @Test func createdAssertionLabelsWithWebServiceSigner() async throws {
            let remote = try await remoteSigner()
            let builder = try Builder(
                context: C2PAContext(settings: C2PASettings(additionalCreatedAssertionLabels: ["c2pa.test"])),
                manifestJSON: Fixtures.createdManifestJSON(claimGenerator: "webservice_test/1.0"))
            let claim = try Fixtures.signAndReadClaimAssertions(builder, signer: remote)
            #expect(claim.created.contains("c2pa.test"), "created: \(claim.created)")
        }
    }
}
