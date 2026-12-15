// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.

import Vapor

/// Serves RFC 3161 time-stamp requests over HTTP, as a time-stamp client expects.
struct TimeStampController {
    static let queryType = HTTPMediaType(type: "application", subType: "timestamp-query")
    static let replyType = HTTPMediaType(type: "application", subType: "timestamp-reply")

    /// Answers a `POST` of a DER `TimeStampReq` with a DER `TimeStampResp`.
    /// The reply is HTTP 200 whether the request is granted or rejected; only
    /// a body of another content type, or of none, gets an HTTP error.
    func timestamp(req: Request) async throws -> Response {
        guard let type = req.headers.contentType, type == Self.queryType else {
            throw Abort(.unsupportedMediaType, reason: "Expected Content-Type: \(Self.queryType.serialize())")
        }
        let body = req.body.data.map { Array(buffer: $0) } ?? []
        let reply = req.application.timeStampAuthority.respond(to: body)
        var headers = HTTPHeaders()
        headers.contentType = Self.replyType
        return Response(status: .ok, headers: headers, body: .init(data: Data(reply)))
    }
}
