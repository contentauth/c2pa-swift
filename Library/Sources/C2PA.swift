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
//  C2PA.swift
//

import C2PAC
import Foundation

/// The main entry point for C2PA operations.
///
/// `C2PA` provides static methods for reading and signing content credentials in media files.
/// It wraps the underlying C2PA Rust library with a type-safe Swift API.
///
/// ## Topics
///
/// ### Reading Manifests
/// - ``readFile(at:)``
///
/// ### Signing Files
/// - ``signFile(source:destination:manifestJSON:signerInfo:)``
public enum C2PA {

    public static var version: String {
        let p = unsafe c2pa_version()!
        defer { _ = unsafe c2pa_free(p) }
        return unsafe String(cString: p)
    }

    /// Reads the C2PA manifest from a file and returns it as JSON.
    ///
    /// Opens the file as a stream, infers its MIME type from the file extension,
    /// and returns the embedded manifest as a JSON string.
    ///
    /// - Parameter url: The URL of the file to read the manifest from.
    ///
    /// - Returns: A JSON string containing the C2PA manifest data.
    ///
    /// - Throws: ``C2PAError`` if the type is unknown or the file contains no valid
    ///   manifest, or the underlying file error if the file cannot be opened.
    ///
    /// ## Example
    ///
    /// ```swift
    /// let manifestJSON = try C2PA.readFile(at: imageURL)
    /// ```
    public static func readFile(at url: URL) throws -> String {
        let stream = try Stream(readFrom: url)
        let format = try inferredMIMEType(for: url)
        let reader = try Reader(format: format, stream: stream)
        return try reader.json()
    }

    /// Signs a media file with a C2PA manifest using PEM-encoded certificates and keys.
    ///
    /// Streams the source through a context-based ``Builder`` and writes the signed
    /// result to `destination`. The media format is inferred from the source extension.
    ///
    /// The destination is written only when signing succeeds: a call that throws leaves
    /// a file already there as it was, and creates none where there was none.
    ///
    /// - Parameters:
    ///   - source: The URL of the source file to sign.
    ///   - destination: The URL where the signed file will be written.
    ///   - manifestJSON: A JSON string defining the C2PA manifest structure and assertions.
    ///   - signerInfo: The signing credentials including certificate chain and private key.
    ///
    /// - Throws: ``C2PAError`` if signing fails due to invalid inputs, an unknown file
    ///   type, or cryptographic issues; `POSIXError(.EISDIR)` if `destination` is a
    ///   directory; or the underlying file error if the source cannot be opened or the
    ///   destination cannot be created.
    ///
    /// - Note: For advanced scenarios (hardware-backed keys, streaming), use
    ///   ``Builder`` with a ``Signer`` instance directly.
    ///
    /// - SeeAlso: ``Builder``, ``Signer``, ``SignerInfo``, ``C2PAContext``
    public static func signFile(
        source: URL,
        destination: URL,
        manifestJSON: String,
        signerInfo: SignerInfo
    ) throws {
        let format = try inferredMIMEType(for: source)
        let signer = try Signer(info: signerInfo)
        let builder = try Builder(context: C2PAContext(), manifestJSON: manifestJSON)

        // Signing can fail after the whole asset has been written, so the output is staged on the
        // destination's volume and only takes the destination's place once it is complete.
        let fileManager = FileManager.default

        // Replacing a directory would delete everything in it, so a directory is refused up front.
        var isDirectory: ObjCBool = false
        if unsafe fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory), isDirectory.boolValue {
            throw POSIXError(.EISDIR)
        }

        let staging = try fileManager.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: destination.deletingLastPathComponent(),
            create: true
        )
        defer { try? fileManager.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(destination.lastPathComponent)

        do {
            // Scoped so both file handles are closed before the staged file moves.
            let sourceStream = try Stream(readFrom: source)
            let stagedStream = try Stream(writeTo: staged)
            _ = try builder.sign(
                format: format,
                source: sourceStream,
                destination: stagedStream,
                signer: signer
            )
        }

        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: staged)
        } else {
            try fileManager.moveItem(at: staged, to: destination)
        }
    }
}
