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
//  C2PAContext.swift
//

import C2PAC
import Foundation

/// A phase of a C2PA signing or reading operation. Maps the native `C2paProgressPhase`.
public enum ProgressPhase: Sendable, Hashable {
    case reading, verifyingManifest, verifyingSignature, verifyingIngredient,
         verifyingAssetHash, addingIngredient, thumbnail, hashing, signing,
         embedding, fetchingRemoteManifest, writing, fetchingOCSP, fetchingTimestamp

    /// A phase not known to this version of the wrapper, with its native
    /// `C2paProgressPhase` value. The value says which phase a newer SDK reported.
    case unknown(UInt32)

    init(_ phase: C2paProgressPhase) {
        switch phase {
        case Reading: self = .reading
        case VerifyingManifest: self = .verifyingManifest
        case VerifyingSignature: self = .verifyingSignature
        case VerifyingIngredient: self = .verifyingIngredient
        case VerifyingAssetHash: self = .verifyingAssetHash
        case AddingIngredient: self = .addingIngredient
        case Thumbnail: self = .thumbnail
        case Hashing: self = .hashing
        case Signing: self = .signing
        case Embedding: self = .embedding
        case FetchingRemoteManifest: self = .fetchingRemoteManifest
        case Writing: self = .writing
        case FetchingOCSP: self = .fetchingOCSP
        case FetchingTimestamp: self = .fetchingTimestamp
        default: self = .unknown(phase.rawValue)
        }
    }
}

/// A progress update delivered during a signing or reading operation.
public struct ProgressUpdate: Sendable {
    /// The current operation phase.
    public let phase: ProgressPhase

    /// Monotonically increasing within a phase (starts at 1); rising values indicate liveness.
    public let step: Int

    /// `0` = indeterminate, `1` = single-shot, `> 1` = determinate (`step` of `total`).
    public let total: Int

    /// How far through the phase the operation is, from 0 to 1, or `nil` when the phase gives
    /// no total to measure against: an indeterminate or a single-shot phase.
    public var fractionCompleted: Double? {
        guard total > 1 else { return nil }
        return min(1, max(0, Double(step) / Double(total)))
    }

    /// Creates a progress update.
    ///
    /// The SDK creates the updates it delivers. This is for code that tests a progress
    /// observer by handing it updates of its own.
    ///
    /// - Parameters:
    ///   - phase: The operation phase.
    ///   - step: The step within the phase, starting at 1.
    ///   - total: `0` for an indeterminate phase, `1` for a single-shot phase, otherwise the
    ///     number of steps in the phase.
    public init(phase: ProgressPhase, step: Int, total: Int) {
        self.phase = phase
        self.step = step
        self.total = total
    }
}

/// What a progress observer wants the operation to do next.
///
/// Mirrors the native progress callback's return value, so a caller can stop the operation
/// it is watching without reaching for ``C2PAContext/cancel()``, which stops every operation
/// on the context.
public enum ProgressDisposition: Sendable {
    /// Let the operation carry on.
    case `continue`

    /// Ask the SDK to stop. It returns an error at its next safe checkpoint, so work in
    /// flight is not abandoned mid-write.
    case cancel
}

/// An HTTP request the SDK needs resolved (remote manifest, OCSP, or timestamp fetch).
public struct HTTPRequest: Sendable {
    /// The request URL.
    public let url: URL

    /// The HTTP method (e.g. `"GET"`).
    public let method: String

    /// Request headers.
    public let headers: [String: String]

    /// The request body, if any.
    public let body: Data?

    /// Creates a request.
    ///
    /// The SDK creates the requests it asks a resolver for. This is for code that tests a
    /// resolver by handing it requests of its own.
    ///
    /// - Parameters:
    ///   - url: The request URL.
    ///   - method: The HTTP method (e.g. `"GET"`).
    ///   - headers: Request headers.
    ///   - body: The request body, if any.
    public init(url: URL, method: String, headers: [String: String] = [:], body: Data? = nil) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
    }
}

/// The HTTP response a resolver returns.
public struct HTTPResponse: Sendable {
    /// The HTTP status code.
    public let status: Int

    /// The response body.
    public let body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

private final class ProgressCallbackBox: Sendable {
    let onProgress: @Sendable (ProgressUpdate) -> ProgressDisposition

    init(_ onProgress: @escaping @Sendable (ProgressUpdate) -> ProgressDisposition) {
        self.onProgress = onProgress
    }
}

private final class HTTPResolverBox: Sendable {
    let resolve: @Sendable (HTTPRequest) throws -> HTTPResponse

    init(_ resolve: @escaping @Sendable (HTTPRequest) throws -> HTTPResponse) {
        self.resolve = resolve
    }
}

/// `ProgressCCallback` returns non-zero to continue the operation and zero to cancel.
private let progressContinue: Int32 = 1
private let progressCancel: Int32 = 0

/// `C2paHttpResolverCallback` returns zero for success and non-zero for failure, the opposite
/// polarity to ``progressContinue``. The two trampolines sit side by side, so both use names
/// rather than bare literals: `1` means "carry on" in one and "gave up" in the other.
private let resolverSucceeded: Int32 = 0
private let resolverFailed: Int32 = 1

/// Relays the observer's decision to the native callback, which reads zero as "stop".
///
/// With no observer there is nothing to ask, so the operation continues.
private let progressTrampoline: ProgressCCallback = { context, phase, step, total in
    guard let context = unsafe context else { return progressContinue }
    let box = unsafe Unmanaged<ProgressCallbackBox>.fromOpaque(context).takeUnretainedValue()
    let update = ProgressUpdate(phase: ProgressPhase(phase), step: Int(step), total: Int(total))
    switch box.onProgress(update) {
    case .continue: return progressContinue
    case .cancel: return progressCancel
    }
}

/// Resolves one request. May run on any thread, which is why the boxed closure is `@Sendable`.
///
/// Returning non-zero signals failure, and the contract requires setting the error message
/// first: the native side reads it on this same thread as soon as the callback returns.
private let httpResolverTrampoline: C2paHttpResolverCallback = { context, request, response in
    guard let context = unsafe context, let request = unsafe request, let response = unsafe response else {
        setLastC2PAError("NullParameter: HTTP resolver received a null pointer")
        return resolverFailed
    }
    let box = unsafe Unmanaged<HTTPResolverBox>.fromOpaque(context).takeUnretainedValue()
    let incoming = unsafe request.pointee

    guard let urlPtr = unsafe incoming.url, let url = unsafe URL(string: String(cString: urlPtr)) else {
        setLastC2PAError("Other: invalid HTTP request URL")
        return resolverFailed
    }

    // The native side always sends a method, so this refuses rather than guessing: a silent
    // fallback to GET would turn a POST (OCSP, timestamping) into a request the server
    // rejects, surfacing far from the cause.
    guard let methodPtr = unsafe incoming.method else {
        setLastC2PAError("NullParameter: HTTP request has no method")
        return resolverFailed
    }
    let method = unsafe String(cString: methodPtr)
    var headers: [String: String] = [:]
    if let rawHeaders = unsafe incoming.headers {
        for line in unsafe String(cString: rawHeaders).split(separator: "\n") {
            guard let separator = line.firstIndex(of: ":") else { continue }
            // Newlines are in the trim set too: the C layer documents "\n"-delimited headers,
            // but CRLF would otherwise leave a trailing "\r" on every value.
            let name = String(line[..<separator])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(line[line.index(after: separator)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { headers[name] = value }
        }
    }
    let body: Data? = unsafe incoming.body.flatMap { bytes in
        unsafe incoming.body_len > 0 ? Data(bytes: bytes, count: Int(incoming.body_len)) : nil
    }

    do {
        let result = try box.resolve(
            HTTPRequest(url: url, method: method, headers: headers, body: body))
        // Int32(_:) would trap here, killing the process from inside a C callback where no
        // Swift frame can catch it. The status is caller-supplied, so refuse it instead.
        guard let status = Int32(exactly: result.status) else {
            setLastC2PAError("Other: HTTP response status \(result.status) is out of range")
            return resolverFailed
        }
        unsafe response.pointee.status = status
        if result.body.isEmpty {
            // Both fields must move together. Rust skips its free when body_len is zero, so a
            // non-null pointer paired with a zero length would leak the allocation.
            unsafe response.pointee.body = nil
            unsafe response.pointee.body_len = 0
        } else {
            // Rust takes ownership of this allocation and frees it.
            guard let buffer = unsafe malloc(result.body.count)?.assumingMemoryBound(to: UInt8.self) else {
                setLastC2PAError("Other: failed to allocate the HTTP response body")
                return resolverFailed
            }
            unsafe result.body.copyBytes(to: buffer, count: result.body.count)
            unsafe response.pointee.body = unsafe buffer
            unsafe response.pointee.body_len = UInt(result.body.count)
        }
        return resolverSucceeded
    } catch {
        setLastC2PAError("Other: \(error.localizedDescription)")
        return resolverFailed
    }
}

/// An immutable, shareable configuration context for creating builders.
///
/// A `C2PAContext` captures configuration — settings such as created-assertion
/// labels, trust configuration, and CAWG signer settings — and can be used to
/// create one or more ``Builder`` instances that share it. Once created, a
/// context is immutable.
///
/// A context can also carry a ``Signer``, either one configured in its settings or
/// one passed to ``init(settings:signer:onProgress:httpResolver:)``. Builders created
/// from it sign with that signer through ``Builder/sign(format:source:destination:)``
/// and ``Builder/signEmbeddable(format:)``.
///
/// A signer passed in replaces everything the settings say about signing: neither their
/// `signer` section nor their `cawg_x509_signer` section is used. To have such a signer
/// add a `cawg.identity` assertion, combine it with an identity signer through
/// ``Signer/withCawgIdentity(_:identity:referencedAssertions:roles:)`` first.
///
/// ## Topics
///
/// ### Creating a Context
/// - ``init(settings:signer:onProgress:httpResolver:)``
/// - ``init(settings:signer:onProgress:urlSession:)``
///
/// ### Controlling Operations
/// - ``cancel()``
/// - ``ProgressDisposition``
///
/// ## Example
///
/// ```swift
/// let settings = try C2PASettings(json: settingsJSON)
/// let context = try C2PAContext(settings: settings)
/// let builder = try Builder(context: context, manifestJSON: manifestJSON)
/// ```
///
/// ## Sharing Across Threads
///
/// A context is `Sendable`. That is what makes ``cancel()`` useful: the thread running an
/// operation is blocked inside the native call, so the request to stop has to come from
/// another one.
///
/// - SeeAlso: ``C2PASettings``, ``Builder``
@safe
public final class C2PAContext: @unchecked Sendable {
    // Unchecked because the compiler cannot see through the pointer. The conformance holds
    // because `ptr` is assigned once, the native context is documented as immutable and
    // shareable once built, and `c2pa_context_cancel` is documented as thread-safe.
    let ptr: UnsafeMutablePointer<C2paContext>

    /// Boxes holding the callback closures the native context may invoke.
    ///
    /// The C layer keeps only unretained pointers to these, so they must outlive the
    /// context. Holding them here ties their lifetime to it exactly.
    private let callbackBoxes: [any Sendable]

    /// The signer the native context took ownership of, if one was passed in.
    ///
    /// Never touched after init. It is held only so that a callback signer's closure box,
    /// which the native signer points at without retaining, lives as long as the context.
    /// That is also why holding a non-`Sendable` value here leaves the conformance sound:
    /// nothing reads it, and the closure it keeps alive is `@Sendable`.
    private let ownedSigner: Signer?

    /// Internal initializer that adopts an already-built native context.
    init(
        ptr: UnsafeMutablePointer<C2paContext>,
        callbackBoxes: [any Sendable] = [],
        ownedSigner: Signer? = nil
    ) {
        unsafe self.ptr = unsafe ptr
        self.callbackBoxes = callbackBoxes
        self.ownedSigner = ownedSigner
    }

    /// Creates a context, optionally configured with settings and callbacks.
    ///
    /// The settings are cloned by the C layer, so the caller retains ownership of
    /// `settings`. The callbacks are retained by the context and may be invoked for as
    /// long as it is alive.
    ///
    /// - Parameters:
    ///   - settings: The ``C2PASettings`` to configure this context with.
    ///   - signer: A ``Signer`` for builders created from this context to sign with. The
    ///     context takes ownership of it, so it cannot be used again afterwards, not even
    ///     after this initializer throws. It replaces everything `settings` say about
    ///     signing, the `cawg_x509_signer` section as well as the `signer` section, so no
    ///     `cawg.identity` assertion is added on its behalf. For one, pass a signer combined
    ///     through ``Signer/withCawgIdentity(_:identity:referencedAssertions:roles:)``.
    ///   - onProgress: Observes operation progress and decides whether it continues.
    ///     Called synchronously at checkpoints, on whichever thread runs the operation.
    ///     Return ``ProgressDisposition/cancel`` to stop just this operation, or use
    ///     ``cancel()`` to stop every operation on the context at once.
    ///   - httpResolver: Resolves HTTP requests the SDK makes (remote manifests, OCSP,
    ///     timestamps). Called synchronously and possibly from any thread, so it must be
    ///     thread-safe; the `@Sendable` requirement enforces that under strict
    ///     concurrency checking. Throwing fails the request.
    ///
    /// - Throws: ``C2PAError`` if the context cannot be created, or if `signer` was
    ///   already consumed by another owner.
    ///
    /// ## Example
    ///
    /// ```swift
    /// let context = try C2PAContext(settings: settings) { update in
    ///     print("\(update.phase) \(update.step)/\(update.total)")
    ///     return userTappedStop ? .cancel : .continue
    /// }
    /// ```
    public convenience init(
        settings: C2PASettings? = nil,
        signer: sending Signer? = nil,
        onProgress: (@Sendable (ProgressUpdate) -> ProgressDisposition)? = nil,
        httpResolver: (@Sendable (HTTPRequest) throws -> HTTPResponse)? = nil
    ) throws(C2PAError) {
        guard settings != nil || signer != nil || onProgress != nil || httpResolver != nil else {
            unsafe self.init(ptr: try guardNotNull(c2pa_context_new()))
            return
        }

        let builder = try unsafe guardNotNull(c2pa_context_builder_new())
        var boxes: [any Sendable] = []
        do throws(C2PAError) {
            if let settings {
                _ = try unsafe guardNonNegative(
                    Int64(c2pa_context_builder_set_settings(builder, settings.rawPtr)))
            }

            if let onProgress {
                let box = ProgressCallbackBox(onProgress)
                boxes.append(box)
                _ = try unsafe guardNonNegative(Int64(c2pa_context_builder_set_progress_callback(
                    builder, Unmanaged.passUnretained(box).toOpaque(), progressTrampoline)))
            }

            if let httpResolver {
                let box = HTTPResolverBox(httpResolver)
                boxes.append(box)
                let resolver = try unsafe guardNotNull(c2pa_http_resolver_create(
                    Unmanaged.passUnretained(box).toOpaque(), httpResolverTrampoline))
                do {
                    _ = try unsafe guardNonNegative(
                        Int64(c2pa_context_builder_set_http_resolver(builder, resolver)))
                } catch {
                    // Ownership passes only once the native call's own pointer checks have
                    // passed, so a failure here means the resolver was not taken and is ours
                    // to release. Note the header states consumption unconditionally, which is
                    // stricter than the implementation: verified against c2pa-c-ffi-v0.90.0,
                    // and worth re-checking whenever C2PA_VERSION moves.
                    _ = unsafe c2pa_free(resolver)
                    throw error
                }
            }

            // Last, so that a failure configuring anything above leaves the signer
            // unconsumed and freed as usual. The native call validates the builder handle
            // first, then untracks the signer and owns it from there on. Only a failure of
            // that first check would leave a live signer with us, and it cannot fail for
            // the builder created above. So the signer is marked consumed before the call:
            // at worst it leaks, where freeing it could be a double free. Verified against
            // c2pa-v0.92.0, and worth re-checking whenever C2PA_VERSION moves.
            if let signer {
                _ = try unsafe guardNonNegative(
                    Int64(c2pa_context_builder_set_signer(builder, try signer.consume())))
            }
        } catch {
            _ = unsafe c2pa_free(builder)
            throw error
        }

        // c2pa_context_builder_build consumes the builder, even on failure.
        unsafe self.init(
            ptr: try guardNotNull(c2pa_context_builder_build(builder)),
            callbackBoxes: boxes,
            ownedSigner: signer)
    }

    /// Creates a context whose HTTP requests are resolved by a `URLSession`.
    ///
    /// A separate initializer rather than a defaulted parameter, so a caller cannot pass
    /// both this and a custom `httpResolver`.
    ///
    /// Each request blocks the calling thread until the session's completion handler
    /// fires. That cannot deadlock against a session using the default delegate queue,
    /// but a session created with `delegateQueue: .main` (or whose delegate does work on
    /// the main thread) will deadlock if the operation runs on the main thread. Pass a
    /// session whose delegate queue is a background queue.
    ///
    /// A session delivering on `OperationQueue.main` is rejected here rather than left to
    /// hang at first use. A delegate that merely hops to the main thread itself cannot be
    /// detected, so the caller still owns that half of the requirement.
    ///
    /// - Parameters:
    ///   - settings: The ``C2PASettings`` to configure this context with.
    ///   - signer: A ``Signer`` the context takes ownership of. See
    ///     ``init(settings:signer:onProgress:httpResolver:)``.
    ///   - onProgress: Observes operation progress. See ``init(settings:signer:onProgress:httpResolver:)``.
    ///   - urlSession: The session used to perform each request. Must not deliver its
    ///     callbacks on the main queue, and must stay valid for as long as this context
    ///     does: an invalidated session hands back tasks whose completion handler never
    ///     runs, which would block a resolving thread indefinitely. Request timeouts are
    ///     taken from the session's own configuration; nothing is imposed on top.
    ///
    /// - Throws: ``C2PAError`` if `urlSession` delivers on the main queue, if `signer` was
    ///   already consumed by another owner, or if the context cannot be created.
    public convenience init(
        settings: C2PASettings? = nil,
        signer: sending Signer? = nil,
        onProgress: (@Sendable (ProgressUpdate) -> ProgressDisposition)? = nil,
        urlSession: URLSession
    ) throws(C2PAError) {
        guard urlSession.delegateQueue !== OperationQueue.main else {
            throw C2PAError.api(
                "URLSession delivers on the main queue, which would deadlock the resolver")
        }
        try self.init(
            settings: settings,
            signer: signer,
            onProgress: onProgress,
            httpResolver: { request in
                var urlRequest = URLRequest(url: request.url)
                urlRequest.httpMethod = request.method
                for (name, value) in request.headers {
                    urlRequest.setValue(value, forHTTPHeaderField: name)
                }
                urlRequest.httpBody = request.body

                // The native resolver call is synchronous, so block until the task lands.
                // URLSession delivers on its own queue, so waiting here cannot deadlock it.
                //
                // The wait is deliberately unbounded. Timeout policy belongs to the caller's
                // URLSessionConfiguration, which already carries both knobs, and this has no
                // basis for overriding them: timeoutIntervalForRequest is an idle timeout, so
                // a slow but progressing transfer legitimately outlives it.
                //
                // The signal/wait pair orders every access to `result`, which is what makes
                // the unchecked capture below sound.
                let semaphore = DispatchSemaphore(value: 0)
                nonisolated(unsafe) var result: Result<HTTPResponse, Error>?
                let task = urlSession.dataTask(with: urlRequest) { data, response, error in
                    if let error {
                        unsafe result = .failure(
                            C2PAError.api("HTTP resolver request failed: \(error)"))
                    } else if let http = response as? HTTPURLResponse {
                        unsafe result = .success(HTTPResponse(
                            status: http.statusCode, body: data ?? Data()))
                    } else {
                        // Every request the SDK makes here is HTTP. Reporting status 0 for
                        // anything else would look like a successful fetch of nothing.
                        unsafe result = .failure(C2PAError.api(
                            "HTTP resolver got a non-HTTP response for \(request.url)"))
                    }
                    semaphore.signal()
                }
                task.resume()
                semaphore.wait()

                // Unreachable: the semaphore is only signalled after `result` is set. Present
                // because the compiler cannot see that.
                guard let result = unsafe result else {
                    throw C2PAError.api("HTTP resolver produced no response")
                }
                return try result.get()
            })
    }

    deinit { _ = unsafe c2pa_free(ptr) }

    /// Cancels every signing or reading operation on this context, now and from now on.
    ///
    /// Operations in progress stop at their next checkpoint with an error. The cancellation
    /// does not end with them: every later operation on this context fails the same way,
    /// even one started after everything in flight has stopped, and even when nothing was
    /// in flight. Create a new context to sign or read again. The native library offers no
    /// way to clear the request.
    ///
    /// The scope is the context, not one operation. A context is shareable and one may back
    /// several ``Builder`` and ``Reader`` instances at once, so this reaches all of them.
    /// Give an operation its own context when it has to be cancellable on its own.
    ///
    /// To stop a single operation and keep the context usable, return
    /// ``ProgressDisposition/cancel`` from the progress observer passed to
    /// ``init(settings:signer:onProgress:httpResolver:)``.
    ///
    /// - Throws: ``C2PAError`` if the cancellation request fails.
    public func cancel() throws(C2PAError) {
        guard unsafe c2pa_context_cancel(ptr) == 0 else {
            throw C2PAError.api(lastC2PAError())
        }
    }
}
