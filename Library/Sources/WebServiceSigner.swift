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
//  WebServiceSigner.swift
//

import C2PAC
import Crypto
import Foundation
import SwiftASN1
import X509
import os

/// A signer that delegates cryptographic operations to a remote web service.
///
/// `WebServiceSigner` enables signing scenarios where the private key is managed
/// by a remote server rather than on the client device. This is useful for:
///
/// - Centralized key management
/// - Cloud-based signing services
/// - Enterprise signing workflows
/// - Multi-device signing with consistent credentials
///
/// The web service must implement the C2PA signing service protocol, providing
/// endpoints for configuration and signing operations.
///
/// ## Topics
///
/// ### Creating a Web Service Signer
/// - ``init(configurationEndpoint:bearerToken:headers:urlSession:)``
/// - ``createSigner()``
///
/// ## Example
///
/// ```swift
/// let webServiceSigner = WebServiceSigner(
///     configurationEndpoint: URL(string: "https://signing.example.com/config")!,
///     bearerToken: "your-auth-token"
/// )
///
/// let signer = try await webServiceSigner.createSigner()
///
/// let builder = try Builder(manifestJSON: manifestJSON)
/// try builder.sign(
///     format: "image/jpeg",
///     source: sourceStream,
///     destination: destStream,
///     signer: signer
/// )
/// ```
///
/// - SeeAlso: ``Signer``, ``SignerError``
public final class WebServiceSigner: Sendable {
    private let configurationEndpoint: URL
    private let bearerToken: String?
    private let customHeaders: [String: String]
    private let urlSession: URLSession

    private let log = Logger(subsystem: "org.contentauth.c2pa", category: "WebServiceSigner")

    /// Creates a new web service signer client.
    ///
    /// - Parameters:
    ///   - configurationEndpoint: The URL of the signing service configuration endpoint.
    ///   - bearerToken: Optional bearer token for authentication.
    ///   - headers: Additional custom HTTP headers to include in requests.
    ///   - urlSession: Optional ``URLSession`` object. If not given ``URLSession.shared`` will be used.
    public init(configurationEndpoint: URL, bearerToken: String? = nil, headers: [String: String] = [:], urlSession: URLSession = .shared) {
        self.configurationEndpoint = configurationEndpoint
        self.bearerToken = bearerToken
        self.customHeaders = headers
        self.urlSession = urlSession
    }

    /// Creates a ``Signer`` instance configured to use this web service.
    ///
    /// This method fetches the signing configuration from the remote service,
    /// including the certificate chain, timestamp URL, and signing algorithm.
    /// The returned signer will delegate all signing operations to the web service.
    ///
    /// - Returns: A configured ``Signer`` instance ready for use.
    ///
    /// The returned signer sends each signing request with a completion handler and waits
    /// for it on the thread that signs, so it needs no thread from the cooperative pool and
    /// any number of signings may be started from tasks at once.
    ///
    /// - Throws: ``SignerError`` if the endpoint is not an HTTP(S) URL, the signing service
    ///   cannot be reached, or its configuration cannot be fetched or is invalid, or
    ///   ``C2PAError`` if the session delivers on the main queue or no signer can be created
    ///   from the configuration.
    public func createSigner() async throws -> Signer {
        // Signing waits for the signing request on the thread that signs, which may be the
        // main thread. A session that delivers on the main queue could then never deliver.
        guard urlSession.delegateQueue !== OperationQueue.main else {
            throw C2PAError.api("URLSession delivers on the main queue, which would deadlock signing")
        }

        let configuration = try await fetchConfiguration()
        let signingAlgorithm = try mapAlgorithm(configuration.algorithm)
        let certificateChain = try parseCertificateChain(configuration.certificateChain)
        let signingEndpoint = configuration.signingEndpoint

        // Use strong self capture to keep WebServiceSigner alive
        return try Signer(
            algorithm: signingAlgorithm,
            certificateChainPEM: certificateChain,
            tsa: configuration.timestamp
        ) { [self] data in
            log.info("Signer called with data size: \(data.count)")
            return try self.signData(data, signing: signingEndpoint)
        }
    }

    private func mapAlgorithm(_ algorithmString: String) throws -> SigningAlgorithm {
        guard let algorithm = SigningAlgorithm(rawValue: algorithmString.lowercased()) else {
            throw SignerError.unsupportedAlgorithm(algorithmString)
        }

        return algorithm
    }

    private func fetchConfiguration() async throws(SignerError) -> SignerConfiguration {
        guard let scheme = configurationEndpoint.scheme?.lowercased(), ["http", "https"].contains(scheme),
              configurationEndpoint.host(percentEncoded: false)?.isEmpty == false else {
            throw SignerError.invalidURL
        }

        var request = URLRequest(url: configurationEndpoint)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // Apply custom headers first
        for (key, value) in customHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }

        // Bearer token can override Authorization header if provided
        if let bearerToken = bearerToken {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw SignerError.serviceUnavailable(error)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw SignerError.invalidResponse
        }

        guard httpResponse.statusCode == 200 else {
            throw SignerError.httpError(statusCode: httpResponse.statusCode)
        }

        do {
            return try C2PAJson.decode(SignerConfiguration.self, from: data)
        } catch {
            throw SignerError.invalidResponse
        }
    }

    private func signData(_ data: Data, signing: URL) throws -> Data {
        log.info("Starting signData with URL: \(signing)")
        log.info("Data size to sign: \(data.count) bytes")

        var request = URLRequest(url: signing)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // Apply custom headers first
        for (key, value) in customHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }

        // Bearer token can override Authorization header if provided
        if let bearerToken = bearerToken {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
            log.info("Added bearer token to request")
        }

        let requestBody = SignRequest(claim: data.base64EncodedString())
        request.httpBody = try C2PAJson.encoder.encode(requestBody)
        log.info("Request body size: \(request.httpBody?.count ?? 0) bytes")
        log.info("Making POST request to: \(signing.absoluteString)")

        let (responseData, response) = try send(request)
        log.info("Received response")

        guard let httpResponse = response as? HTTPURLResponse else {
            log.error("Response is not HTTPURLResponse")
            throw SignerError.invalidResponse
        }

        log.info("Response status code: \(httpResponse.statusCode)")

        guard httpResponse.statusCode == 200 else {
            log.error("HTTP error \(httpResponse.statusCode)")
            if let errorBody = String(data: responseData, encoding: .utf8) {
                log.error("Error response body: \(errorBody)")
            }
            throw SignerError.httpError(statusCode: httpResponse.statusCode)
        }

        let signResponse = try C2PAJson.decode(SignResponse.self, from: responseData)

        guard let signatureData = Data(base64Encoded: signResponse.signature) else {
            log.error("Failed to decode signature from base64")
            throw SignerError.invalidSignature
        }

        log.debug("Successfully decoded signature, size: \(signatureData.count) bytes")
        return signatureData
    }

    /// Sends `request` and blocks until the session delivers its answer. The session
    /// delivers on its own delegate queue, so the wait needs no thread that the waiting
    /// thread could be holding.
    private func send(_ request: URLRequest) throws -> (Data, URLResponse) {
        let semaphore = DispatchSemaphore(value: 0)
        // The semaphore's signal/wait pair orders every access to `result`.
        nonisolated(unsafe) var result: Result<(Data, URLResponse), Error>?
        let task = urlSession.dataTask(with: request) { data, response, error in
            if let error {
                unsafe result = .failure(error)
            } else if let response {
                unsafe result = .success((data ?? Data(), response))
            } else {
                unsafe result = .failure(SignerError.invalidResponse)
            }
            semaphore.signal()
        }
        task.resume()
        semaphore.wait()

        // Unreachable: the semaphore is only signalled after `result` is set.
        guard let result = unsafe result else { throw SignerError.invalidResponse }
        return try result.get()
    }

    private func parseCertificateChain(_ base64Chain: String) throws -> String {
        guard let chainData = Data(base64Encoded: base64Chain) else {
            throw SignerError.invalidCertificateChain
        }

        guard let chainString = String(data: chainData, encoding: .utf8) else {
            throw SignerError.invalidCertificateChain
        }

        // Validate that we have at least one certificate
        guard chainString.contains("BEGIN CERTIFICATE") && chainString.contains("END CERTIFICATE") else {
            throw SignerError.noCertificatesFound
        }

        return chainString
    }
}

private struct SignerConfiguration: Codable {
    enum CodingKeys: String, CodingKey {
        case algorithm
        case timestamp = "timestamp_url"
        case signingEndpoint = "signing_url"
        case certificateChain = "certificate_chain"
    }

    let algorithm: String
    let timestamp: URL
    let signingEndpoint: URL
    let certificateChain: String
}

private struct SignRequest: Codable {
    let claim: String  // Base64-encoded bytes to be signed
}

private struct SignResponse: Codable {
    let signature: String
}

/// Errors that can occur during web service signing operations.
public enum SignerError: LocalizedError {
    /// The endpoint is not an HTTP or HTTPS URL.
    case invalidURL

    /// The server returned an invalid or unexpected response.
    case invalidResponse

    /// The signing service could not be reached.
    ///
    /// - Parameter error: The underlying transport error, usually a `URLError`.
    case serviceUnavailable(_ error: any Error)

    /// An HTTP error occurred.
    ///
    /// - Parameter statusCode: The HTTP status code returned by the server.
    case httpError(statusCode: Int)

    /// The signing algorithm is not supported.
    ///
    /// - Parameter algorithm: The unsupported algorithm name.
    case unsupportedAlgorithm(String)

    /// The certificate chain returned by the server is invalid.
    case invalidCertificateChain

    /// No certificates were found in the certificate chain.
    case noCertificatesFound

    /// The signature returned by the server is invalid or cannot be decoded.
    case invalidSignature

    /// The web service signer was deallocated before the operation completed.
    case signerDeallocated

    /// A human-readable description of the error.
    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL"
        case .invalidResponse:
            return "Invalid response from server"
        case .serviceUnavailable(let error):
            return "Signing service unavailable: \(error.localizedDescription)"
        case .httpError(let statusCode):
            return "HTTP error: \(statusCode)"
        case .unsupportedAlgorithm(let algorithm):
            return "Unsupported algorithm: \(algorithm)"
        case .invalidCertificateChain:
            return "Invalid certificate chain"
        case .noCertificatesFound:
            return "No certificates found in chain"
        case .invalidSignature:
            return "Invalid signature format"
        case .signerDeallocated:
            return "WebServiceSigner was deallocated"
        }
    }
}

extension Signer {
    /// Creates a signer with an asynchronous signing closure.
    ///
    /// This initializer enables signing scenarios that require asynchronous operations,
    /// such as network requests to remote signing services. Signing itself is synchronous,
    /// so the thread that signs waits until the closure returns.
    ///
    /// The closure runs in a task of its own, at the priority of the code that signs. On
    /// iOS 18, Mac Catalyst 18, macOS 15 and later that task runs on a dispatch queue of its
    /// own, so any number of signings may be started from tasks at once. On earlier versions
    /// it runs on the cooperative thread pool. There, a signing started from a task holds one
    /// of the pool's threads while its closure needs another, so starting as many signings
    /// from tasks at once as the device has cores stops them all. Start them from a dispatch
    /// queue or a thread instead.
    ///
    /// The dispatch queue covers a closure that waits for a callback delivered on a queue of
    /// its own. Two kinds of wait still need threads that blocked signings hold, so the limit
    /// above applies to them on every version: waiting on a clock, for example with
    /// `Task.sleep`, and waiting for work queued on `DispatchQueue.global()`, which on Apple
    /// platforms does not run while the cooperative pool's threads are blocked.
    ///
    /// On any version, a closure that needs the main actor must not be signed from the main
    /// thread, which is blocked until the closure returns.
    ///
    /// - Parameters:
    ///   - algorithm: The signing algorithm.
    ///   - certificateChainPEM: The certificate chain in PEM format.
    ///   - tsa: Optional URL of a timestamp authority.
    ///   - asyncSigner: An async closure that accepts data to sign and returns the signature.
    ///
    /// - Throws: ``C2PAError`` if the certificate chain contains no certificate or the signer
    ///   cannot be created.
    ///
    /// - SeeAlso: ``WebServiceSigner``
    public convenience init(
        algorithm: SigningAlgorithm,
        certificateChainPEM: String,
        tsa: URL? = nil,
        asyncSigner: @escaping @Sendable (Data) async throws -> Data
    ) throws {
        try self.init(
            algorithm: algorithm,
            certificateChainPEM: certificateChainPEM,
            tsa: tsa
        ) { data in
            try AsyncSigningBridge.wait { try await asyncSigner(data) }
        }
    }
}

// MARK: - Async signing bridge

/// Runs an async signer's closure for the native signing callback, which is synchronous and
/// so has to block its thread until the closure finishes.
///
/// The blocked thread is often one of the cooperative pool's, because signing is usually
/// started from a task. A task the closure ran in that needed the pool could then be left
/// without a thread: with as many signings in flight as the pool has threads, every one of
/// them would wait for good. Where the OS lets a task choose its executor, the closure's task
/// runs on a serial queue of its own instead, so it never needs the pool. Earlier OS versions
/// keep the default executor and that limit.
///
/// Two waits are not covered. `Task.sleep` hands its wake-up to the task's executor only
/// when that executor can schedule timed work, and the protocol for that is not public in
/// Swift 6.2, so the wake-up goes to the global executor, which needs a pool thread. And on
/// Apple platforms, work queued on `DispatchQueue.global()` was seen not to run until blocked
/// cooperative threads were released.
enum AsyncSigningBridge {
    /// Runs `operation` and blocks until it finishes, or until `limit` passes. Signing waits
    /// without a limit; the tests set one so that a deadlock fails them instead of hanging.
    static func wait<T: Sendable>(
        limit: DispatchTime = .distantFuture, for operation: @escaping @Sendable () async throws -> T
    ) throws -> T {
        let semaphore = DispatchSemaphore(value: 0)
        // The semaphore's signal/wait pair orders every access to `result`.
        nonisolated(unsafe) var result: Result<T, Error>?
        let run: @Sendable () async -> Void = {
            do {
                unsafe result = .success(try await operation())
            } catch {
                unsafe result = .failure(error)
            }
            semaphore.signal()
        }

        // At the caller's priority, so a user-initiated signing does not wait on work that
        // runs below it.
        let priority = Task.currentPriority
        if #available(iOS 18, macOS 15, macCatalyst 18, tvOS 18, watchOS 11, visionOS 2, *) {
            Task.detached(executorPreference: QueueTaskExecutor(priority: priority), priority: priority, operation: run)
        } else {
            Task.detached(priority: priority, operation: run)
        }

        guard semaphore.wait(timeout: limit) == .success, let result = unsafe result else {
            throw C2PAError.asyncSigningFailed
        }
        return try result.get()
    }
}

/// A task executor that runs its jobs on a serial dispatch queue of its own.
///
/// A serial queue always gets a thread from the system, whatever else is blocked, which is
/// what the bridge needs.
@available(iOS 18, macOS 15, macCatalyst 18, tvOS 18, watchOS 11, visionOS 2, *)
private final class QueueTaskExecutor: TaskExecutor {
    private let queue: DispatchQueue

    init(priority: TaskPriority) {
        queue = DispatchQueue(label: "org.contentauth.c2pa.async-signer", qos: Self.qos(for: priority))
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async {
            unsafe job.runSynchronously(on: self.asUnownedTaskExecutor())
        }
    }

    /// The dispatch quality of service matching a task priority.
    private static func qos(for priority: TaskPriority) -> DispatchQoS {
        switch priority.rawValue {
        case TaskPriority.userInitiated.rawValue...: .userInitiated
        case TaskPriority.medium.rawValue...: .default
        case TaskPriority.utility.rawValue...: .utility
        default: .background
        }
    }
}
