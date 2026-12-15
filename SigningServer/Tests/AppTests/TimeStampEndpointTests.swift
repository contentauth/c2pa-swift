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
import Foundation
import Testing
import VaporTesting

extension ServerTests {

    /// The time-stamp authority over HTTP, as c2pa reaches it. The server reads
    /// its URL and bearer token from the environment, which is shared by the
    /// whole process, so every test here sets the same values, and
    /// ``ServerTests`` keeps every other suite from running alongside.
    struct TimeStampEndpointTests {
        static let serverURL = "http://127.0.0.1:8080"
        static let token = "endpoint-test-token"

        init() {
            setenv("SIGNING_SERVER_URL", Self.serverURL, 1)
            setenv("SIGNING_SERVER_TOKEN", Self.token, 1)
        }

        @Test func answersAQueryWithAReply() async throws {
            try await withApp(configure: configure) { app in
                try await app.testing().test(
                    .POST, "api/v1/timestamp", headers: Self.queryHeaders, body: ByteBuffer(bytes: try Self.query())
                ) { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.contentType == HTTPMediaType(type: "application", subType: "timestamp-reply"))
                    let reply = try TokenReader(Array(buffer: response.body))
                    #expect(reply.status == 0)
                }
            }
        }

        /// A rejection is an answer from the authority, not an HTTP error.
        @Test func answersARejectionWithHTTP200() async throws {
            try await withApp(configure: configure) { app in
                try await app.testing().test(
                    .POST, "api/v1/timestamp", headers: Self.queryHeaders, body: ByteBuffer(bytes: [0x01, 0x02])
                ) { response in
                    #expect(response.status == .ok)
                    let reply = try TokenReader(Array(buffer: response.body))
                    #expect(reply.status == 2)
                }
            }
        }

        @Test func refusesAnotherContentType() async throws {
            try await withApp(configure: configure) { app in
                try await app.testing().test(
                    .POST, "api/v1/timestamp", headers: ["Content-Type": "application/octet-stream"],
                    body: ByteBuffer(bytes: try Self.query())
                ) { response in
                    #expect(response.status == .unsupportedMediaType)
                }
            }
        }

        @Test func refusesAMissingContentType() async throws {
            try await withApp(configure: configure) { app in
                try await app.testing().test(.POST, "api/v1/timestamp", body: ByteBuffer(bytes: try Self.query())) { response in
                    #expect(response.status == .unsupportedMediaType)
                }
            }
        }

        /// Time-stamp clients send no credentials, so the route is outside the
        /// bearer-token group even when a token is configured.
        @Test func needsNoBearerToken() async throws {
            try await withApp(configure: configure) { app in
                try await app.testing().test(
                    .POST, "api/v1/timestamp", headers: Self.queryHeaders, body: ByteBuffer(bytes: try Self.query())
                ) { response in
                    #expect(response.status == .ok)
                }
            }
        }

        /// Over a real connection, as c2pa signing on several threads would send them.
        @Test func answersFortyConcurrentRequests() async throws {
            try await withApp(configure: configure) { app in
                app.http.server.configuration.port = 0
                try await app.server.start(address: nil)
                // Shut the server down on both paths: on a throw, withApp drops
                // a server still running, and the server's deinit asserts.
                let replies: [(HTTPStatus, [UInt8])]
                do {
                    let port = try #require(app.http.server.shared.localAddress?.port)
                    let url = URI(string: "http://127.0.0.1:\(port)/api/v1/timestamp")

                    replies = try await withThrowingTaskGroup(of: (HTTPStatus, [UInt8]).self) { group in
                        for _ in 0..<40 {
                            group.addTask {
                                let response = try await app.client.post(url, headers: Self.queryHeaders) { request in
                                    request.body = ByteBuffer(bytes: try Self.query())
                                }
                                return (response.status, response.body.map { Array(buffer: $0) } ?? [])
                            }
                        }
                        return try await group.reduce(into: [(HTTPStatus, [UInt8])]()) { $0.append($1) }
                    }
                } catch {
                    await app.server.shutdown()
                    throw error
                }
                await app.server.shutdown()

                #expect(replies.count == 40)
                #expect(replies.allSatisfy { $0.0 == .ok })
                let serials = try replies.map { try TokenReader($0.1).tstInfo.serialNumber }
                #expect(Set(serials).count == 40, "every token has its own serial number")
            }
        }

        @Test func configurationNamesTheLocalAuthority() async throws {
            try await withApp(configure: configure) { app in
                try await app.testing().test(
                    .GET, "api/v1/c2pa/configuration", headers: ["Authorization": "Bearer \(Self.token)"]
                ) { response in
                    #expect(response.status == .ok)
                    let configuration = try response.content.decode(C2PAConfiguration.self)
                    #expect(configuration.timestamp_url == "\(Self.serverURL)/api/v1/timestamp")
                }
            }
        }

        // MARK: - Helpers

        static let queryHeaders: HTTPHeaders = ["Content-Type": "application/timestamp-query"]

        static func query() throws -> [UInt8] {
            try TimeStampQuery(
                algorithm: TimeStampOID.sha256, digest: [UInt8](repeating: 9, count: 32), nonce: [0x05],
                certificateRequested: true
            ).encoded()
        }
    }
}
