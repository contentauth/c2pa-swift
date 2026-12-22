// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.

import TestShared
import XCTest

@testable import C2PA

// XCTest wrappers for TestShared implementations

// Helper to convert TestResult to XCTest assertions
private func assertTestResult(_ result: TestResult, file: StaticString = #file, line: UInt = #line) throws {
    if result.skipped {
        throw XCTSkip(result.message)
    }
    XCTAssertTrue(result.passed, result.message, file: file, line: line)
}

// MARK: - Native Preflight Tests

final class NativePreflightTests: XCTestCase {
    func testNativeVersion() throws {
        guard let expected = ProcessInfo.processInfo.environment["C2PA_EXPECTED_VERSION"] else {
            throw XCTSkip("Pinned native version is only required by the source-build preflight")
        }

        XCTAssertEqual(C2PA.version, expected)
    }

    func testOfflineSignReadRoundTrip() throws {
        let image = try XCTUnwrap(TestUtilities.loadPexelsTestImage())
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(
            "native-preflight-\(UUID().uuidString).jpg"
        )
        defer { try? FileManager.default.removeItem(at: destination) }

        let settings = try C2PASettings(
            json: """
                {"version":1,"verify":{"remote_manifest_fetch":false,"ocsp_fetch":false}}
                """
        )
        let context = try C2PAContext(
            settings: settings,
            httpResolver: { request in
                throw C2PAError.api("Unexpected network request during offline preflight: \(request.url)")
            }
        )
        let builder = try Builder(
            context: context,
            manifestJSON: """
                {"claim_generator":"swift-preflight/1.0","title":"Native preflight"}
                """
        )

        try builder.setIntent(.create(.digitalCapture))

        let signer = try Signer(
            certsPEM: TestUtilities.testCertsPEM,
            privateKeyPEM: TestUtilities.testPrivateKeyPEM,
            algorithm: .es256,
            tsa: nil
        )
        let manifest = try builder.sign(
            format: "image/jpeg",
            source: Stream(data: image),
            destination: Stream(writeTo: destination),
            signer: signer
        )

        XCTAssertFalse(manifest.isEmpty)

        let reader = try Reader(
            context: context,
            format: "image/jpeg",
            stream: Stream(readFrom: destination)
        )
        let json = try JSONSerialization.jsonObject(with: Data(reader.json().utf8))
        let store = try XCTUnwrap(json as? [String: Any])
        let active = try XCTUnwrap(store["active_manifest"] as? String)
        let manifests = try XCTUnwrap(store["manifests"] as? [String: [String: Any]])
        let signedManifest = try XCTUnwrap(manifests[active])

        XCTAssertEqual(signedManifest["title"] as? String, "Native preflight")
        XCTAssertNotNil(signedManifest["signature_info"])

        let results = try XCTUnwrap(store["validation_results"] as? [String: Any])
        let activeResults = try XCTUnwrap(results["activeManifest"] as? [String: Any])
        let success = try XCTUnwrap(activeResults["success"] as? [[String: Any]])
        let codes = success.compactMap { $0["code"] as? String }

        XCTAssertTrue(codes.contains("claimSignature.validated"), "\(codes)")
        XCTAssertTrue(codes.contains("assertion.dataHash.match"), "\(codes)")
    }
}

// MARK: - Stream Tests

final class StreamTests: XCTestCase {
    private let tests = TestShared.StreamTests()

    func testStreamOperations() throws {
        let result = tests.testStreamOperations()
        XCTAssertTrue(result.passed, result.message)
    }

    func testStreamFileOperations() throws {
        let result = tests.testStreamFileOperations()
        XCTAssertTrue(result.passed, result.message)
    }

    func testWriteOnlyStreams() throws {
        let result = tests.testWriteOnlyStreams()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCustomStreamCallbacks() throws {
        let result = tests.testCustomStreamCallbacks()
        XCTAssertTrue(result.passed, result.message)
    }

    func testStreamWithLargeData() throws {
        let result = tests.testStreamWithLargeData()
        XCTAssertTrue(result.passed, result.message)
    }

    func testMultipleStreams() throws {
        let result = tests.testMultipleStreams()
        XCTAssertTrue(result.passed, result.message)
    }

    func testFileStreamOptions() throws {
        let result = tests.testFileStreamOptions()
        XCTAssertTrue(result.passed, result.message)
    }

    func testStreamWithReader() throws {
        let result = tests.testStreamWithReader()
        XCTAssertTrue(result.passed, result.message)
    }

    func testStreamWithBuilder() throws {
        let result = tests.testStreamWithBuilder()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Stream Error Propagation Tests

// Signs into an in-memory destination whose write and flush go through the same
// adapters as the file-backed streams, so a failing operation must fail the signing.
final class StreamErrorPropagationTests: XCTestCase {
    private struct InjectedFailure: Error {}

    private final class MemoryFile {
        var data = Data()
        var position = 0

        func read(_ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
            let available = max(0, min(count, data.count - position))
            if available > 0 {
                data.withUnsafeBytes { bytes in
                    buffer.copyMemory(from: bytes.baseAddress!.advanced(by: position), byteCount: available)
                }
                position += available
            }
            return available
        }

        func seek(_ offset: Int, from base: Int) -> Int {
            position = max(0, base + offset)
            return position
        }

        func write(_ bytes: Data) {
            let end = position + bytes.count
            if end > data.count {
                data.append(Data(count: end - data.count))
            }
            data.replaceSubrange(position..<end, with: bytes)
            position = end
        }
    }

    private func sign(
        into destination: MemoryFile,
        write: @escaping (Data) throws -> Void,
        synchronize: @escaping () throws -> Void
    ) throws {
        let imageData = try XCTUnwrap(TestUtilities.loadPexelsTestImage())
        let source = try Stream(data: imageData)
        let stream = try Stream(
            read: destination.read,
            seek: { offset, origin in
                switch origin.rawValue {
                case 0:  // Start
                    return destination.seek(offset, from: 0)
                case 1:  // Current
                    return destination.seek(offset, from: destination.position)
                case 2:  // End
                    return destination.seek(offset, from: destination.data.count)
                default:
                    return -1
                }
            },
            write: Stream.writer(write),
            flush: Stream.flusher(synchronize)
        )

        let manifestJSON = TestUtilities.createTestManifestJSON(claimGenerator: "stream_error_test/1.0")
        let builder = try Builder(manifestJSON: manifestJSON)
        let signer = try TestUtilities.createTestSigner()

        _ = try builder.sign(format: "image/jpeg", source: source, destination: stream, signer: signer)
    }

    func testSignSucceedsWhenDestinationSucceeds() throws {
        let destination = MemoryFile()

        try sign(into: destination, write: destination.write, synchronize: {})

        XCTAssertFalse(destination.data.isEmpty)
    }

    func testSignFailsWhenDestinationWriteFails() throws {
        let destination = MemoryFile()

        XCTAssertThrowsError(try sign(into: destination, write: { _ in throw InjectedFailure() }, synchronize: {}))
    }

    func testSignFailsWhenDestinationFlushFails() throws {
        let destination = MemoryFile()

        XCTAssertThrowsError(
            try sign(into: destination, write: destination.write, synchronize: { throw InjectedFailure() }))
        XCTAssertFalse(destination.data.isEmpty, "Writes should succeed so that the failure comes from the flush")
    }
}

// MARK: - Builder Tests

final class BuilderTests: XCTestCase {
    private let tests = TestShared.BuilderTests()

    func testBuilderAPI() throws {
        let result = tests.testBuilderAPI()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderNoEmbed() throws {
        let result = tests.testBuilderNoEmbed()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderAddResource() throws {
        let result = tests.testBuilderAddResource()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderAddIngredient() throws {
        let result = tests.testBuilderAddIngredient()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderFromArchive() throws {
        let result = tests.testBuilderFromArchive()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderRemoteURL() throws {
        let result = tests.testBuilderRemoteURL()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderSetIntentCreate() throws {
        let result = tests.testBuilderSetIntentCreate()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderSetIntentEdit() throws {
        let result = tests.testBuilderSetIntentEdit()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderSetIntentUpdate() throws {
        let result = tests.testBuilderSetIntentUpdate()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReadIngredient() throws {
        let result = tests.testReadIngredient()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderSetBasePath() throws {
        let result = tests.testBuilderSetBasePath()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderSupportedMimeTypes() throws {
        let result = tests.testBuilderSupportedMimeTypes()
        XCTAssertTrue(result.passed, result.message)
    }

    func testIngredientArchiveRoundtrip() throws {
        let result = tests.testIngredientArchiveRoundtrip()
        XCTAssertTrue(result.passed, result.message)
    }

    func testNeedsPlaceholder() throws {
        let result = tests.testNeedsPlaceholder()
        XCTAssertTrue(result.passed, result.message)
    }

    func testDataHashSigningWorkflow() throws {
        let result = tests.testDataHashSigningWorkflow()
        XCTAssertTrue(result.passed, result.message)
    }

    func testComposeManifest() throws {
        let result = tests.testComposeManifest()
        XCTAssertTrue(result.passed, result.message)
    }

    func testComposeManifestRejectsUnsupportedFormat() throws {
        let result = tests.testComposeManifestRejectsUnsupportedFormat()
        XCTAssertTrue(result.passed, result.message)
    }

    func testDataHashFlowWithCallbackSigner() throws {
        let result = tests.testDataHashFlowWithCallbackSigner()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderContextManifestDefinition() throws {
        let result = tests.testBuilderContextManifestDefinition()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderAddAction() throws {
        let result = tests.testBuilderAddAction()
        XCTAssertTrue(result.passed, result.message)
    }

    func testAddIngredientFromArchive() throws {
        let result = tests.testAddIngredientFromArchive()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderFromArchiveRoundtrip() throws {
        let result = tests.testBuilderFromArchiveRoundtrip()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderHashType() throws {
        let result = tests.testBuilderHashType()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBmffMerkleHashing() throws {
        let result = tests.testBmffMerkleHashing()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderArchiveFromContext() throws {
        let result = tests.testBuilderArchiveFromContext()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Reader Tests

final class ReaderTests: XCTestCase {
    private let tests = TestShared.ReaderTests()

    func testReaderResourceErrorHandling() throws {
        let result = tests.testReaderResourceErrorHandling()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderWithManifestData() throws {
        let result = tests.testReaderWithManifestData()
        XCTAssertTrue(result.passed, result.message)
    }

    func testResourceReading() throws {
        let result = tests.testResourceReading()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderValidation() throws {
        let result = tests.testReaderValidation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderThumbnailExtraction() throws {
        let result = tests.testReaderThumbnailExtraction()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderIngredientExtraction() throws {
        let result = tests.testReaderIngredientExtraction()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderJSONParsing() throws {
        let result = tests.testReaderJSONParsing()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderWithMultipleStreams() throws {
        let result = tests.testReaderWithMultipleStreams()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderRemoteURL() throws {
        let result = tests.testReaderRemoteURL()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderIsEmbedded() throws {
        let result = tests.testReaderIsEmbedded()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderDetailedJSON() throws {
        let result = tests.testReaderDetailedJSON()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderDetailedJSONComparison() throws {
        let result = tests.testReaderDetailedJSONComparison()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderSupportedMimeTypes() throws {
        let result = tests.testReaderSupportedMimeTypes()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderFromContext() throws {
        let result = tests.testReaderFromContext()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderCrJSON() throws {
        let result = tests.testReaderCrJSON()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Signing Tests

final class SigningTests: XCTestCase {
    private let tests = TestShared.SigningTests()

    func testSignerCreation() throws {
        let result = tests.testSignerCreation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignerWithCallback() throws {
        let result = tests.testSignerWithCallback()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSigningAlgorithms() throws {
        let result = tests.testSigningAlgorithms()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignerWithTimestampAuthority() throws {
        let result = tests.testSignerWithTimestampAuthority()
        XCTAssertTrue(result.passed, result.message)
    }

    func testWebServiceSignerCreation() async throws {
        let result = await tests.testWebServiceSignerCreation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignerWithActualSigning() throws {
        let result = tests.testSignerWithActualSigning()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSettingsSignerSignsThroughContextTOML() throws {
        let result = tests.testSettingsSignerSignsThroughContextTOML()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSettingsSignerSignsThroughContextJSON() throws {
        let result = tests.testSettingsSignerSignsThroughContextJSON()
        XCTAssertTrue(result.passed, result.message)
    }

    // Edge case tests
    func testDoubleSigningImage() throws {
        let result = tests.testDoubleSigningImage()
        XCTAssertTrue(result.passed, result.message)
    }

    func testZeroByteFile() throws {
        let result = tests.testZeroByteFile()
        XCTAssertTrue(result.passed, result.message)
    }

    func testInvalidCertificateChain() throws {
        let result = tests.testInvalidCertificateChain()
        XCTAssertTrue(result.passed, result.message)
    }

    func testInvalidPrivateKey() throws {
        let result = tests.testInvalidPrivateKey()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Comprehensive Tests

final class ComprehensiveTests: XCTestCase {
    private let tests = TestShared.ComprehensiveTests()

    func testLibraryVersion() throws {
        let result = tests.testLibraryVersion()
        XCTAssertTrue(result.passed, result.message)
    }

    func testErrorHandling() throws {
        let result = tests.testErrorHandling()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReadImageWithManifest() throws {
        let result = tests.testReadImageWithManifest()
        XCTAssertTrue(result.passed, result.message)
    }

    func testStreamFromData() throws {
        let result = tests.testStreamFromData()
        XCTAssertTrue(result.passed, result.message)
    }

    func testStreamFromFile() throws {
        let result = tests.testStreamFromFile()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderCreation() throws {
        let result = tests.testBuilderCreation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderNoEmbed() throws {
        let result = tests.testBuilderNoEmbed()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderRemoteURL() throws {
        let result = tests.testBuilderRemoteURL()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderAddResource() throws {
        let result = tests.testBuilderAddResource()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderCreation() throws {
        let result = tests.testReaderCreation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReaderWithTestImage() throws {
        let result = tests.testReaderWithTestImage()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSigningAlgorithms() throws {
        let result = tests.testSigningAlgorithms()
        XCTAssertTrue(result.passed, result.message)
    }

    func testErrorEnumCases() throws {
        let result = tests.testErrorEnumCases()
        XCTAssertTrue(result.passed, result.message)
    }

    func testEndToEndSigning() throws {
        let result = tests.testEndToEndSigning()
        XCTAssertTrue(result.passed, result.message)
    }

    func testInvalidFileHandling() throws {
        let result = tests.testInvalidFileHandling()
        XCTAssertTrue(result.passed, result.message)
    }

    func testStreamFileOptions() throws {
        let result = tests.testStreamFileOptions()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Hardware Signing Tests
// These tests require real hardware (Secure Enclave) and keychain entitlements.
// On macOS, the xctest runner lacks the entitlements to access the Secure Enclave
// and Keychain, so these tests are skipped. They run via TestApp on iOS devices.

final class HardwareSigningTests: XCTestCase {
    private let tests = TestShared.HardwareSigningTests()

    private func skipOnMacOS() throws {
        #if os(macOS)
        throw XCTSkip("Hardware signing tests require a host app with Keychain entitlements")
        #endif
    }

    func testSecureEnclaveSignerCreation() throws {
        try skipOnMacOS()
        try assertTestResult(tests.testSecureEnclaveSignerCreation())
    }

    func testSecureEnclaveCSRSigning() async throws {
        try skipOnMacOS()
        try assertTestResult(await tests.testSecureEnclaveCSRSigning())
    }

    func testKeychainSignerCreation() throws {
        try skipOnMacOS()
        try assertTestResult(tests.testKeychainSignerCreation())
    }
}

// MARK: - Manifest Tests

final class ManifestTests: XCTestCase {
    private let tests = TestShared.ManifestTests()

    func testMinimal() throws {
        let result = tests.testMinimal()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCreated() throws {
        let result = tests.testCreated()
        XCTAssertTrue(result.passed, result.message)
    }

    func testEnumRendering() throws {
        let result = tests.testEnumRendering()
        XCTAssertTrue(result.passed, result.message)
    }

    func testRegionOfInterest() throws {
        let result = tests.testRegionOfInterest()
        XCTAssertTrue(result.passed, result.message)
    }

    func testResourceRef() throws {
        let result = tests.testResourceRef()
        XCTAssertTrue(result.passed, result.message)
    }

    func testHashedUri() throws {
        let result = tests.testHashedUri()
        XCTAssertTrue(result.passed, result.message)
    }

    func testUriOrResource() throws {
        let result = tests.testUriOrResource()
        XCTAssertTrue(result.passed, result.message)
    }

    func testMassInit() throws {
        let result = tests.testMassInit()
        XCTAssertTrue(result.passed, result.message)
    }
    func testNewPredefinedActions() throws {
        XCTAssertTrue(tests.testNewPredefinedActions().passed)
    }
    func testActionV2SoftwareAgent() throws {
        XCTAssertTrue(tests.testActionV2SoftwareAgent().passed)
    }
    func testActionNewFields() throws {
        XCTAssertTrue(tests.testActionNewFields().passed)
    }
    func testActionWireKeys() throws {
        let result = tests.testActionWireKeys()
        XCTAssertTrue(result.passed, result.message)
    }
    func testManifestWireKeyDrift() throws {
        let result = tests.testManifestWireKeyDrift()
        XCTAssertTrue(result.passed, result.message)
    }
    func testClaimGeneratorInfoPreservesUnknownFields() throws {
        let result = tests.testClaimGeneratorInfoPreservesUnknownFields()
        XCTAssertTrue(result.passed, result.message)
    }
    func testClaimGeneratorInfoOperatingSystemAlias() throws {
        let result = tests.testClaimGeneratorInfoOperatingSystemAlias()
        XCTAssertTrue(result.passed, result.message)
    }
    func testMetadataPreservesUnknownFields() throws {
        let result = tests.testMetadataPreservesUnknownFields()
        XCTAssertTrue(result.passed, result.message)
    }
    func testValidateAndLog() throws {
        XCTAssertTrue(tests.testValidateAndLog().passed)
    }
    func testCustomAssertionLabelValidation() throws {
        XCTAssertTrue(tests.testCustomAssertionLabelValidation().passed)
    }
    func testCreatedFactory() throws {
        XCTAssertTrue(tests.testCreatedFactory().passed)
    }
    func testEditedFactory() throws {
        XCTAssertTrue(tests.testEditedFactory().passed)
    }
    func testMixedAssertions() throws {
        XCTAssertTrue(tests.testMixedAssertions().passed)
    }
    func testAssertionLabels() throws {
        XCTAssertTrue(tests.testAssertionLabels().passed)
    }
    func testToJSON() throws {
        XCTAssertTrue(tests.testToJSON().passed)
    }
    func testToPrettyJSON() throws {
        XCTAssertTrue(tests.testToPrettyJSON().passed)
    }
    func testFromJSON() throws {
        XCTAssertTrue(tests.testFromJSON().passed)
    }
    func testDescription() throws {
        XCTAssertTrue(tests.testDescription().passed)
    }
    func testIngredientParentFactory() throws {
        XCTAssertTrue(tests.testIngredientParentFactory().passed)
    }
    func testIngredientComponentFactory() throws {
        XCTAssertTrue(tests.testIngredientComponentFactory().passed)
    }
    func testIngredientInputToFactory() throws {
        XCTAssertTrue(tests.testIngredientInputToFactory().passed)
    }
    func testValidatorEmptyTitle() throws {
        XCTAssertTrue(tests.testValidatorEmptyTitle().passed)
    }
    func testValidatorEmptyClaimGeneratorInfo() throws {
        XCTAssertTrue(tests.testValidatorEmptyClaimGeneratorInfo().passed)
    }
    func testValidatorOldClaimVersion() throws {
        XCTAssertTrue(tests.testValidatorOldClaimVersion().passed)
    }
    func testValidatorDeprecatedAssertionLabels() throws {
        XCTAssertTrue(tests.testValidatorDeprecatedAssertionLabels().passed)
    }
    func testValidatorCawgAssertionAccepted() throws {
        XCTAssertTrue(tests.testValidatorCawgAssertionAccepted().passed)
    }
    func testValidatorMultipleParents() throws {
        XCTAssertTrue(tests.testValidatorMultipleParents().passed)
    }
    func testValidateJSON() throws {
        XCTAssertTrue(tests.testValidateJSON().passed)
    }
    func testValidateJSONInvalid() throws {
        XCTAssertTrue(tests.testValidateJSONInvalid().passed)
    }
    func testBuilderInitManifestValid() throws {
        XCTAssertTrue(tests.testBuilderInitManifestValid().passed)
    }
    func testBuilderInitManifestInvalid() throws {
        XCTAssertTrue(tests.testBuilderInitManifestInvalid().passed)
    }
    func testBuilderInitJSONInvalid() throws {
        XCTAssertTrue(tests.testBuilderInitJSONInvalid().passed)
    }
}

// MARK: - Certificate Manager Tests

final class CertificateManagerTests: XCTestCase {
    private let tests = TestShared.CertificateManagerTests()

    func testSelfSignedCertificateChainCreation() throws {
        let result = tests.testSelfSignedCertificateChainCreation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCSRCreationWithPublicKey() throws {
        let result = tests.testCSRCreationWithPublicKey()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCSRCreationWithKeyTag() throws {
        let result = tests.testCSRCreationWithKeyTag()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCSRCreationWithInvalidKeyTag() throws {
        let result = tests.testCSRCreationWithInvalidKeyTag()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSelfSignedChainDirectCall() throws {
        let result = tests.testSelfSignedChainDirectCall()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCSRCreationRejectsEphemeralKeys() throws {
        let result = tests.testCSRCreationRejectsEphemeralKeys()
        XCTAssertTrue(result.passed, result.message)
    }

    func testPersistentKeychainKey() throws {
        let result = tests.testPersistentKeychainKey()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSelfSignedChainWithPersistentKey() throws {
        let result = tests.testSelfSignedChainWithPersistentKey()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Keychain Signer Tests

final class KeychainSignerTests: XCTestCase {
    private let tests = TestShared.KeychainSignerTests()

    func testEd25519RejectedByKeychainSigner() throws {
        let result = tests.testEd25519RejectedByKeychainSigner()
        XCTAssertTrue(result.passed, result.message)
    }

    func testNonExistentKeyFailure() throws {
        let result = tests.testNonExistentKeyFailure()
        XCTAssertTrue(result.passed, result.message)
    }

    func testES256WithKeychainKey() throws {
        let result = tests.testES256WithKeychainKey()
        XCTAssertTrue(result.passed, result.message)
    }

    func testES384AlgorithmMismatchDetection() throws {
        let result = tests.testES384AlgorithmMismatchDetection()
        XCTAssertTrue(result.passed, result.message)
    }

    func testES512AlgorithmMismatchDetection() throws {
        let result = tests.testES512AlgorithmMismatchDetection()
        XCTAssertTrue(result.passed, result.message)
    }

    func testPS256AlgorithmMismatchDetection() throws {
        let result = tests.testPS256AlgorithmMismatchDetection()
        XCTAssertTrue(result.passed, result.message)
    }

    func testPS384AlgorithmMismatchDetection() throws {
        let result = tests.testPS384AlgorithmMismatchDetection()
        XCTAssertTrue(result.passed, result.message)
    }

    func testPS512AlgorithmMismatchDetection() throws {
        let result = tests.testPS512AlgorithmMismatchDetection()
        XCTAssertTrue(result.passed, result.message)
    }

    func testKeychainSigningWorkflow() throws {
        let result = tests.testKeychainSigningWorkflow()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Secure Enclave Signer Tests
// Tests that touch real Secure Enclave hardware are skipped on macOS xctest runner
// (no Keychain entitlements). They run via TestApp on iOS devices.

final class SecureEnclaveSignerTests: XCTestCase {
    private let tests = TestShared.SecureEnclaveSignerTests()

    private func skipHardwareOnMacOS() throws {
        #if os(macOS)
        throw XCTSkip("Secure Enclave tests require a host app with Keychain entitlements")
        #endif
    }

    func testSecureEnclaveSignerConfigCreation() throws {
        try assertTestResult(tests.testSecureEnclaveSignerConfigCreation())
    }

    func testNonES256RejectedBySecureEnclave() throws {
        try assertTestResult(tests.testNonES256RejectedBySecureEnclave())
    }

    func testDeleteNonExistentKey() throws {
        try skipHardwareOnMacOS()
        try assertTestResult(tests.testDeleteNonExistentKey())
    }

    func testDeleteKeyIdempotent() throws {
        try skipHardwareOnMacOS()
        try assertTestResult(tests.testDeleteKeyIdempotent())
    }

    func testSecureEnclaveAvailabilityCheck() throws {
        try skipHardwareOnMacOS()
        try assertTestResult(tests.testSecureEnclaveAvailabilityCheck())
    }

    func testCreateKeyAccessControlValidation() throws {
        try skipHardwareOnMacOS()
        try assertTestResult(tests.testCreateKeyAccessControlValidation())
    }

    func testES256AcceptedBySecureEnclave() throws {
        try skipHardwareOnMacOS()
        try assertTestResult(tests.testES256AcceptedBySecureEnclave())
    }
}

// MARK: - C2PA Convenience Tests

final class ConvenienceTests: XCTestCase {
    private let tests = TestShared.ConvenienceTests()

    func testReadFileWithManifest() throws {
        let result = tests.testReadFileWithManifest()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReadFileWithoutManifest() throws {
        let result = tests.testReadFileWithoutManifest()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReadFileNonExistent() throws {
        let result = tests.testReadFileNonExistent()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReadFileUnknownExtension() throws {
        let result = tests.testReadFileUnknownExtension()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignFile() throws {
        let result = tests.testSignFile()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignFileWithInvalidManifest() throws {
        let result = tests.testSignFileWithInvalidManifest()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Signer Extended Tests

final class SignerExtendedTests: XCTestCase {
    private let tests = TestShared.SignerExtendedTests()

    func testReserveSizeES256() throws {
        let result = tests.testReserveSizeES256()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReserveSizeWithTSA() throws {
        let result = tests.testReserveSizeWithTSA()
        XCTAssertTrue(result.passed, result.message)
    }

    func testReserveSizeWithCallback() throws {
        let result = tests.testReserveSizeWithCallback()
        XCTAssertTrue(result.passed, result.message)
    }

    func testExportPublicKeyPEM() throws {
        let result = tests.testExportPublicKeyPEM()
        XCTAssertTrue(result.passed, result.message)
    }

    func testExportPublicKeyPEMNonExistentKey() throws {
        let result = tests.testExportPublicKeyPEMNonExistentKey()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignerFromSignerInfo() throws {
        let result = tests.testSignerFromSignerInfo()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignerFromSignerInfoWithTSA() throws {
        let result = tests.testSignerFromSignerInfoWithTSA()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignerCallbackInvocation() throws {
        let result = tests.testSignerCallbackInvocation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignerCallbackErrorPropagation() throws {
        let result = tests.testSignerCallbackErrorPropagation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testFailedSignerCreationReleasesCallback() throws {
        let result = tests.testFailedSignerCreationReleasesCallback()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCawgIdentitySigner() throws {
        let result = tests.testCawgIdentitySigner()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCawgIdentitySignerReserveSize() throws {
        let result = tests.testCawgIdentitySignerReserveSize()
        XCTAssertTrue(result.passed, result.message)
    }

    func testConsumedSignerIsGuarded() throws {
        let result = tests.testConsumedSignerIsGuarded()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCawgSameInstanceRejected() throws {
        let result = tests.testCawgSameInstanceRejected()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Web Service Signer Tests

final class WebServiceSignerTests: XCTestCase {
    private let tests = TestShared.WebServiceSignerTests()

    func testWebServiceSignerCreation() throws {
        let result = tests.testWebServiceSignerCreation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCreateSignerInvalidURL() async throws {
        let result = await tests.testCreateSignerInvalidURL()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCreateSignerConnectionFailure() async throws {
        let result = await tests.testCreateSignerConnectionFailure()
        XCTAssertTrue(result.passed, result.message)
    }

    func testAsyncSignerCreation() async throws {
        let result = await tests.testAsyncSignerCreation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testAsyncSignerWithTSA() throws {
        let result = tests.testAsyncSignerWithTSA()
        XCTAssertTrue(result.passed, result.message)
    }

    func testWebServiceSignerWithLocalServer() async throws {
        let result = await tests.testWebServiceSignerWithLocalServer()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Assertion Definition Tests

final class AssertionDefinitionTests: XCTestCase {
    private let tests = TestShared.AssertionDefinitionTests()

    func testActionsAssertionDecoding() throws {
        let result = tests.testActionsAssertionDecoding()
        XCTAssertTrue(result.passed, result.message)
    }

    func testActionsAssertionEncoding() throws {
        let result = tests.testActionsAssertionEncoding()
        XCTAssertTrue(result.passed, result.message)
    }

    func testEmptyActionsAssertion() throws {
        let result = tests.testEmptyActionsAssertion()
        XCTAssertTrue(result.passed, result.message)
    }

    func testAssertionMetadataDecoding() throws {
        let result = tests.testAssertionMetadataDecoding()
        XCTAssertTrue(result.passed, result.message)
    }

    func testAssetRefDecoding() throws {
        let result = tests.testAssetRefDecoding()
        XCTAssertTrue(result.passed, result.message)
    }

    func testAllAssertionTypesEncoding() throws {
        let result = tests.testAllAssertionTypesEncoding()
        XCTAssertTrue(result.passed, result.message)
    }

    func testAllAssertionTypesRoundTrip() throws {
        let result = tests.testAllAssertionTypesRoundTrip()
        XCTAssertTrue(result.passed, result.message)
    }

    func testAssertionEquality() throws {
        let result = tests.testAssertionEquality()
        XCTAssertTrue(result.passed, result.message)
    }
    func testCustomAssertionRoundTrip() throws {
        XCTAssertTrue(tests.testCustomAssertionRoundTrip().passed)
    }
    func testTrainingMiningAssertion() throws {
        XCTAssertTrue(tests.testTrainingMiningAssertion().passed)
    }
    func testCawgTrainingMiningAssertion() throws {
        XCTAssertTrue(tests.testCawgTrainingMiningAssertion().passed)
    }
    func testCawgIdentityAssertion() throws {
        XCTAssertTrue(tests.testCawgIdentityAssertion().passed)
    }
    func testCreativeWorkAssertion() throws {
        XCTAssertTrue(tests.testCreativeWorkAssertion().passed)
    }
    func testAnyCodableTypes() throws {
        XCTAssertTrue(tests.testAnyCodableTypes().passed)
    }
    func testAnyCodableEquality() throws {
        XCTAssertTrue(tests.testAnyCodableEquality().passed)
    }
    func testActionsV2Decoding() throws {
        XCTAssertTrue(tests.testActionsV2Decoding().passed)
    }
}

// MARK: - Context Tests

final class ContextTests: XCTestCase {
    private let tests = TestShared.ContextTests()

    func testContextDefaultCreation() throws {
        let result = tests.testContextDefaultCreation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextFromSettings() throws {
        let result = tests.testContextFromSettings()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextCancel() throws {
        let result = tests.testContextCancel()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextCancelFromAnotherThread() throws {
        let result = tests.testContextCancelFromAnotherThread()
        XCTAssertTrue(result.passed, result.message)
    }

    func testBuilderFromContext() throws {
        let result = tests.testBuilderFromContext()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSettingsFlowRoundtrip() throws {
        let result = tests.testSettingsFlowRoundtrip()
        XCTAssertTrue(result.passed, result.message)
    }

    func testProgressCallback() throws {
        let result = tests.testProgressCallback()
        XCTAssertTrue(result.passed, result.message)
    }

    func testProgressCallbackCancelsOperation() throws {
        let result = tests.testProgressCallbackCancelsOperation()
        XCTAssertTrue(result.passed, result.message)
    }

    func testHTTPResolver() throws {
        let result = tests.testHTTPResolver()
        XCTAssertTrue(result.passed, result.message)
    }

    func testURLSessionHTTPResolver() throws {
        let result = tests.testURLSessionHTTPResolver()
        XCTAssertTrue(result.passed, result.message)
    }

    func testHTTPResolverRemoteManifestFetch() throws {
        let result = tests.testHTTPResolverRemoteManifestFetch()
        XCTAssertTrue(result.passed, result.message)
    }

    func testHTTPResolverErrorFailsRead() throws {
        let result = tests.testHTTPResolverErrorFailsRead()
        XCTAssertTrue(result.passed, result.message)
    }

    func testHTTPResolverRejectsOutOfRangeStatus() throws {
        let result = tests.testHTTPResolverRejectsOutOfRangeStatus()
        XCTAssertTrue(result.passed, result.message)
    }

    func testURLSessionResolverRejectsMainQueueSession() throws {
        let result = tests.testURLSessionResolverRejectsMainQueueSession()
        XCTAssertTrue(result.passed, result.message)
    }

    func testURLSessionResolverFetchesRemoteManifest() throws {
        let result = tests.testURLSessionResolverFetchesRemoteManifest()
        XCTAssertTrue(result.passed, result.message)
    }

    func testHTTPResolverEmptyResponseBody() throws {
        let result = tests.testHTTPResolverEmptyResponseBody()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextSignerSigns() throws {
        let result = tests.testContextSignerSigns()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextWithoutSignerSignFails() throws {
        let result = tests.testContextWithoutSignerSignFails()
        XCTAssertTrue(result.passed, result.message)
    }

    func testProgrammaticSignerOverridesSettingsSigner() throws {
        let result = tests.testProgrammaticSignerOverridesSettingsSigner()
        XCTAssertTrue(result.passed, result.message)
    }

    func testProgrammaticSignerReplacesSettingsCawgSigner() throws {
        let result = tests.testProgrammaticSignerReplacesSettingsCawgSigner()
        XCTAssertTrue(result.passed, result.message)
    }

    func testCawgIdentitySignerSignsThroughContext() throws {
        let result = tests.testCawgIdentitySignerSignsThroughContext()
        XCTAssertTrue(result.passed, result.message)
    }

    func testSignerReuseAfterContextThrows() throws {
        let result = tests.testSignerReuseAfterContextThrows()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextRejectsConsumedSigner() throws {
        let result = tests.testContextRejectsConsumedSigner()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextReleasesCallbackSigner() throws {
        let result = tests.testContextReleasesCallbackSigner()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextSignerOutlivesCallerScope() throws {
        let result = tests.testContextSignerOutlivesCallerScope()
        XCTAssertTrue(result.passed, result.message)
    }

    func testConcurrentSignsShareContextSigner() throws {
        let result = tests.testConcurrentSignsShareContextSigner()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextSignerCallbackErrorPropagates() throws {
        let result = tests.testContextSignerCallbackErrorPropagates()
        XCTAssertTrue(result.passed, result.message)
    }

    func testContextWithSettingsAndCallbacks() throws {
        let result = tests.testContextWithSettingsAndCallbacks()
        XCTAssertTrue(result.passed, result.message)
    }
}

// MARK: - Settings Definition Tests

final class SettingsDefinitionTests: XCTestCase {
    private let tests = TestShared.SettingsDefinitionTests()

    func testRoundTrip() throws {
        XCTAssertTrue(tests.testRoundTrip().passed)
    }
    func testFromJSON() throws {
        XCTAssertTrue(tests.testFromJSON().passed)
    }
    func testPartialSettings() throws {
        XCTAssertTrue(tests.testPartialSettings().passed)
    }
    func testSignerLocalSerialization() throws {
        XCTAssertTrue(tests.testSignerLocalSerialization().passed)
    }
    func testSignerRemoteSerialization() throws {
        XCTAssertTrue(tests.testSignerRemoteSerialization().passed)
    }
    func testIntentSerialization() throws {
        XCTAssertTrue(tests.testIntentSerialization().passed)
    }
    func testEnumValues() throws {
        XCTAssertTrue(tests.testEnumValues().passed)
    }
    func testExistingSettingsJSON() throws {
        XCTAssertTrue(tests.testExistingSettingsJSON().passed)
    }
    func testPrettyJSON() throws {
        XCTAssertTrue(tests.testPrettyJSON().passed)
    }
    func testTrustSettings() throws {
        XCTAssertTrue(tests.testTrustSettings().passed)
    }
    func testCoreSettings() throws {
        XCTAssertTrue(tests.testCoreSettings().passed)
    }
    func testVerifySettings() throws {
        XCTAssertTrue(tests.testVerifySettings().passed)
    }
    func testBuilderSettings() throws {
        XCTAssertTrue(tests.testBuilderSettings().passed)
    }
    func testFullDefinitionRoundTrip() throws {
        XCTAssertTrue(tests.testFullDefinitionRoundTrip().passed)
    }
    func testC2PASettingsFromDefinition() throws {
        XCTAssertTrue(tests.testC2PASettingsFromDefinition().passed)
    }
    func testC2PASettingsLoadDefinition() throws {
        XCTAssertTrue(tests.testC2PASettingsLoadDefinition().passed)
    }
    func testC2PASettingsSetValue() throws {
        XCTAssertTrue(tests.testC2PASettingsSetValue().passed)
    }
    func testC2PASettingsSetValueErrors() throws {
        XCTAssertTrue(tests.testC2PASettingsSetValueErrors().passed)
    }
    func testSignerWithRoles() throws {
        XCTAssertTrue(tests.testSignerWithRoles().passed)
    }
    func testActionTemplateWithIndex() throws {
        XCTAssertTrue(tests.testActionTemplateWithIndex().passed)
    }
    func testTimestampParentScope() throws {
        XCTAssertTrue(tests.testTimestampParentScope().passed)
    }
}


// MARK: - Helpers Tests

// These exercise internal helpers directly, so they live here rather than in the
// shared TestShared target, which only sees the public surface.
final class CStringArrayTests: XCTestCase {

    func testEmptyArrayPassesNull() throws {
        let wasNil = try withCStringArray([]) { $0 == nil }
        XCTAssertTrue(wasNil, "an empty array should pass NULL rather than an empty list")
    }

    func testStringsAreNullTerminated() throws {
        let input = ["c2pa.actions", "cawg.training-mining"]
        let readBack = try withCStringArray(input) { pointer -> [String] in
            guard let pointer else { return [] }
            var result: [String] = []
            var index = 0
            // Read until the terminator, exactly as the C layer does.
            while let element = pointer[index] {
                result.append(String(cString: element))
                index += 1
            }
            return result
        }
        XCTAssertEqual(readBack, input, "the C layer must see every string, in order")
    }

    func testBodyErrorPropagates() {
        struct Sentinel: Error {}
        XCTAssertThrowsError(try withCStringArray(["a"]) { _ -> Int in throw Sentinel() }) { error in
            XCTAssertTrue(error is Sentinel, "an error thrown by body should reach the caller unchanged")
        }
    }
}
