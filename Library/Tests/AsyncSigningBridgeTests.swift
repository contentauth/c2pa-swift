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
//  AsyncSigningBridgeTests.swift
//

import Foundation
import Testing

@testable import C2PA

/// The bridge between an async signer's closure and the synchronous native signing
/// callback, which has to block its thread until the closure finishes.
@Suite struct AsyncSigningBridgeTests {

    private struct Failure: Error {}

    /// Counts the calls of a concurrent test that started and that failed.
    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var starts = 0
        private var failures = 0

        func recordStart() {
            lock.lock()
            defer { lock.unlock() }
            starts += 1
        }

        func recordFailure() {
            lock.lock()
            defer { lock.unlock() }
            failures += 1
        }

        var started: Int {
            lock.lock()
            defer { lock.unlock() }
            return starts
        }

        var failed: Int {
            lock.lock()
            defer { lock.unlock() }
            return failures
        }
    }

    /// Suspends for a moment and is resumed from a serial dispatch queue of its own, the way
    /// a network request or a keychain callback resumes a signer.
    ///
    /// Not `DispatchQueue.global()`: on the iOS simulator, work queued there did not run until
    /// the blocked cooperative threads were released, up to 40 seconds later, whatever the
    /// bridge did. A serial queue always gets a thread.
    private static func waitForCallback() async {
        let queue = DispatchQueue(label: "org.contentauth.c2pa.tests.callback")
        await withCheckedContinuation { continuation in
            queue.asyncAfter(deadline: .now() + .milliseconds(10)) {
                continuation.resume()
            }
        }
    }

    /// Whether this OS runs a task on an executor of its own choosing.
    static var hasTaskExecutors: Bool {
        if #available(iOS 18, macOS 15, macCatalyst 18, *) {
            return true
        }
        return false
    }

    @Test func returnsTheValue() throws {
        #expect(try AsyncSigningBridge.wait { 42 } == 42)
    }

    @Test func rethrowsTheError() {
        #expect(throws: Failure.self) {
            _ = try AsyncSigningBridge.wait { () async throws -> Int in throw Failure() }
        }
    }

    /// The closure runs at the priority of the code waiting for it, so a user-initiated
    /// signing does not wait on work that runs at a lower priority.
    @Test func runsAtTheCallersPriority() async throws {
        let observed = try await Task(priority: .userInitiated) {
            try AsyncSigningBridge.wait { Task.currentPriority }
        }.value
        #expect(observed == .userInitiated)
    }

    @Test func givesUpAtItsLimit() {
        #expect(throws: C2PAError.self) {
            _ = try AsyncSigningBridge.wait(limit: .now() + .milliseconds(50)) { () async throws -> Int in
                try await Task.sleep(for: .seconds(5))
                return 0
            }
        }
    }

    /// Each caller blocks its thread until its closure finishes. When the callers are the
    /// cooperative pool's threads, the closures must not need one: with more callers than
    /// the pool has threads, none would ever get to run, and every caller would wait for good.
    ///
    /// The calls are given a limit so that, if they deadlock, they give up and the run can
    /// go on. With no deadlock each finishes in milliseconds and none reaches it.
    ///
    /// The closures do not use `Task.sleep` or `DispatchQueue.global()`: both need threads
    /// that the blocked callers hold, whatever executor the task prefers. The initializer
    /// documents that limit.
    @Test(.enabled(if: hasTaskExecutors, "Needs task executors: iOS 18, Mac Catalyst 18 or macOS 15"))
    func completesMoreCallsThanThePoolHasThreads() async {
        let callers = ProcessInfo.processInfo.activeProcessorCount * 2 + 2
        let tally = Tally()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<callers {
                group.addTask {
                    do {
                        _ = try AsyncSigningBridge.wait(limit: .now() + .seconds(20)) {
                            tally.recordStart()
                            await Self.waitForCallback()
                            return Data([1])
                        }
                    } catch {
                        tally.recordFailure()
                    }
                }
            }
        }
        #expect(
            tally.failed == 0,
            "\(tally.failed) of \(callers) concurrent calls never finished; \(tally.started) of them started")
    }
}
