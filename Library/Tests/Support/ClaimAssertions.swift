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
//  ClaimAssertions.swift
//

import C2PA
import Foundation

enum ClaimAssertionsError: Error, Equatable {
    case notAnObject
    case missingClaim(String)
}

/// The created and gathered assertions of one manifest's claim, read from a
/// Reader's crJSON. The manifest store JSON lists assertions without saying
/// which is which; a version 2 claim in crJSON lists the two apart.
struct ClaimAssertions {
    /// Assertion labels as the claim names them, version included and
    /// instance suffix dropped (for example c2pa.actions.v2).
    let created: [String]
    let gathered: [String]

    init(crJSON: String, manifest label: String) throws {
        guard let object = try JSONSerialization.jsonObject(with: Data(crJSON.utf8)) as? [String: Any] else {
            throw ClaimAssertionsError.notAnObject
        }
        let manifests = object["manifests"] as? [[String: Any]] ?? []
        guard let manifest = manifests.first(where: { $0["label"] as? String == label }),
            let claim = manifest["claim.v2"] as? [String: Any]
        else {
            throw ClaimAssertionsError.missingClaim(label)
        }
        created = Self.labels(claim["created_assertions"])
        gathered = Self.labels(claim["gathered_assertions"])
    }

    /// Whether an ingredient assertion is in `labels`.
    static func hasIngredient(_ labels: [String]) -> Bool {
        labels.contains { $0.hasPrefix("c2pa.ingredient") }
    }

    /// The label at the end of each hashed URI, as in
    /// self#jumbf=c2pa.assertions/c2pa.test, without an __1 instance suffix.
    private static func labels(_ references: Any?) -> [String] {
        (references as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }.map { url in
            let last = url.split(separator: "/").last.map(String.init) ?? url
            return last.components(separatedBy: "__").first ?? last
        }
    }
}

extension Fixtures {
    /// Signs a fixture with `builder` and reads back how the active manifest's
    /// claim splits its assertions into created and gathered.
    static func signAndReadClaimAssertions(
        _ builder: Builder,
        source: String = pexelsJPEG,
        format: String = "image/jpeg",
        signer: Signer? = nil
    ) throws -> ClaimAssertions {
        let output = tempURL(extension: (source as NSString).pathExtension)
        defer { try? FileManager.default.removeItem(at: output) }
        _ = try builder.sign(
            format: format, source: stream(source), destination: Stream(writeTo: output),
            signer: signer ?? self.signer())
        let reader = try Reader(format: format, stream: Stream(readFrom: output))
        return try ClaimAssertions(crJSON: reader.crJSON(), manifest: ManifestStore(json: reader.json()).activeLabel)
    }
}
