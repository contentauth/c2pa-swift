// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.

import Foundation

/// Finds an openssl that can verify the authority's tokens.
///
/// The tokens carry the signing-certificate attribute RFC 5816 defines
/// (signingCertificateV2), not the SHA-1 one RFC 2634 does. OpenSSL verifies
/// either. LibreSSL verifies only the SHA-1 one before 3.6.0, and macOS ships
/// LibreSSL 3.3.6 as `/usr/bin/openssl`, so Homebrew's OpenSSL is tried first.
enum OpenSSL {
    static let candidates = [
        "/opt/homebrew/opt/openssl@3/bin/openssl",
        "/usr/local/opt/openssl@3/bin/openssl",
        "/usr/bin/openssl"
    ]

    /// The first openssl that can verify tokens, if any is installed.
    static let installedVerifier = verifier(among: candidates, versionOf: version(of:))

    /// The first of `paths` whose `openssl version` output says it can
    /// verify tokens. `versionOf` is nil for a path with no openssl.
    static func verifier(among paths: [String], versionOf: (String) -> String?) -> String? {
        paths.first { path in versionOf(path).map(verifiesSigningCertificateV2(version:)) ?? false }
    }

    /// Whether the openssl that printed `version` checks signingCertificateV2.
    static func verifiesSigningCertificateV2(version: String) -> Bool {
        let words = version.split(separator: " ")
        guard words.count >= 2 else { return false }
        switch words[0] {
        case "OpenSSL":
            return true
        case "LibreSSL":
            let parts = words[1].split(separator: ".").compactMap { Int($0) }
            guard parts.count >= 2 else { return false }
            return (parts[0], parts[1]) >= (3, 6)
        default:
            return false
        }
    }

    /// The first line `openssl version` prints, or nil when `path` is not an
    /// openssl that runs.
    private static func version(of path: String) -> String? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["version"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").first.map(String.init)
    }
}
