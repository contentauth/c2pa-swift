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
//  CertificateManager.swift
//

import Foundation
import Security
import SwiftASN1
import X509

/// A utility class for managing X.509 certificates and certificate signing requests.
///
/// `CertificateManager` provides methods for creating self-signed certificate chains
/// and certificate signing requests (CSRs), particularly for use with Secure Enclave
/// and keychain-stored keys.
///
/// ## Topics
///
/// ### Creating Certificates
/// - ``createSelfSignedCertificateChain(for:config:)``
///
/// ### Creating Certificate Signing Requests
/// - ``createCSR(for:config:)``
/// - ``createCSR(keyTag:config:)``
///
/// ### Configuration
/// - ``CertificateConfig``
///
/// ### Errors
/// - ``CertificateError``
public class CertificateManager {

    /// Errors that can occur during certificate operations.
    public enum CertificateError: LocalizedError {
        case invalidKeyData
        case unsupportedKeyFormat
        case signingFailed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidKeyData:
                return "Invalid key data"
            case .unsupportedKeyFormat:
                return "Unsupported key format"
            case .signingFailed(let details):
                return "Failed to sign: \(details)"
            }
        }
    }

    /// Configuration for creating X.509 certificates.
    ///
    /// This structure contains the distinguished name fields and validity period
    /// used when generating certificates or certificate signing requests.
    public struct CertificateConfig {
        /// The common name (CN) field, typically the name of the entity.
        public let commonName: String

        /// The organization (O) field.
        public let organization: String

        /// The organizational unit (OU) field.
        public let organizationalUnit: String

        /// The country (C) field, as a two-letter ISO code.
        public let country: String

        /// The state or province (ST) field.
        public let state: String

        /// The locality or city (L) field.
        public let locality: String

        /// Optional email address for the certificate.
        public let emailAddress: String?

        /// The number of days the certificate should be valid.
        public let validityDays: Int

        /// Creates a new certificate configuration.
        ///
        /// - Parameters:
        ///   - commonName: The common name for the certificate.
        ///   - organization: The organization name.
        ///   - organizationalUnit: The organizational unit.
        ///   - country: The two-letter country code.
        ///   - state: The state or province.
        ///   - locality: The city or locality.
        ///   - emailAddress: Optional email address.
        ///   - validityDays: Number of days the certificate is valid. Defaults to 365.
        public init(
            commonName: String,
            organization: String,
            organizationalUnit: String,
            country: String,
            state: String,
            locality: String,
            emailAddress: String? = nil,
            validityDays: Int = 365
        ) {
            self.commonName = commonName
            self.organization = organization
            self.organizationalUnit = organizationalUnit
            self.country = country
            self.state = state
            self.locality = locality
            self.emailAddress = emailAddress
            self.validityDays = validityDays
        }
    }

    /// Creates a self-signed certificate chain for testing purposes.
    ///
    /// This method generates a complete three-tier certificate chain (root CA,
    /// intermediate CA, and end-entity certificate) suitable for C2PA signing.
    /// The chain is self-signed and should only be used for testing and development.
    ///
    /// The public key can be a P-256, P-384, P-521 or RSA (2048 bits or more) key, from the
    /// keychain or the Secure Enclave. The root and intermediate CA keys are generated in memory
    /// with the same type and size as that key (a P-384 key gets P-384 CA keys, an RSA 3072 key
    /// gets RSA 3072 CA keys), and each certificate is signed with its issuer key's signature
    /// algorithm. Generating the two RSA CA keys takes noticeably longer than elliptic curve
    /// ones, and longer still at 4096 bits or more, so call this off the main thread for an
    /// RSA key.
    ///
    /// - Parameters:
    ///   - publicKey: The public key for which to create the certificate chain.
    ///   - config: The certificate configuration containing distinguished name fields.
    ///
    /// - Returns: A PEM-encoded string containing the complete certificate chain
    ///   (end-entity, intermediate, and root certificates).
    ///
    /// - Throws: ``CertificateError/unsupportedKeyFormat`` if the key is not one of the
    ///   supported types, including an RSA key under 2048 bits. Another ``CertificateError``
    ///   or an encoding error from the certificate library can also be thrown if certificate
    ///   generation fails.
    ///
    /// ## Example
    ///
    /// ```swift
    /// let config = CertificateManager.CertificateConfig(
    ///     commonName: "Test Signer",
    ///     organization: "Example Inc",
    ///     organizationalUnit: "Engineering",
    ///     country: "US",
    ///     state: "California",
    ///     locality: "San Francisco"
    /// )
    ///
    /// let certChain = try CertificateManager.createSelfSignedCertificateChain(
    ///     for: publicKey,
    ///     config: config
    /// )
    /// ```
    ///
    /// - Important: This creates self-signed certificates that are not trusted by default.
    ///   For production use, obtain certificates from a trusted Certificate Authority.
    ///
    /// - SeeAlso: ``createCSR(for:config:)``
    public static func createSelfSignedCertificateChain(
        for publicKey: SecKey,
        config: CertificateConfig
    ) throws -> String {
        guard let keyType = KeychainKeyType(of: publicKey) else {
            throw CertificateError.unsupportedKeyFormat
        }

        // The CA keys are regular in-memory keys of the leaf key's type and size, so a chain for
        // a non-P-256 key carries no P-256 key.
        let leafPublicKey: Certificate.PublicKey
        let rootPrivateKey: Certificate.PrivateKey
        let intermediatePrivateKey: Certificate.PrivateKey
        do {
            leafPublicKey = try keyType.certificatePublicKey(of: publicKey)
            rootPrivateKey = try keyType.makePrivateKey()
            intermediatePrivateKey = try keyType.makePrivateKey()
        } catch {
            throw CertificateError.unsupportedKeyFormat
        }
        let signatureAlgorithm = keyType.signatureAlgorithm

        let rootConfig = CertificateConfig(
            commonName: "\(config.organization) Root CA",
            organization: config.organization,
            organizationalUnit: config.organizationalUnit,
            country: config.country,
            state: config.state,
            locality: config.locality,
            validityDays: config.validityDays * 10
        )

        let rootCert = try createRootCA(
            privateKey: rootPrivateKey,
            signatureAlgorithm: signatureAlgorithm,
            config: rootConfig
        )

        let intermediateConfig = CertificateConfig(
            commonName: "\(config.organization) Intermediate CA",
            organization: config.organization,
            organizationalUnit: config.organizationalUnit,
            country: config.country,
            state: config.state,
            locality: config.locality,
            validityDays: config.validityDays * 5
        )

        let intermediateCert = try createIntermediateCA(
            privateKey: intermediatePrivateKey,
            config: intermediateConfig,
            issuerCertificate: rootCert,
            issuerPrivateKey: rootPrivateKey,
            signatureAlgorithm: signatureAlgorithm
        )

        let endEntityCert = try createEndEntityCertificate(
            publicKey: leafPublicKey,
            config: config,
            issuerCertificate: intermediateCert,
            issuerPrivateKey: intermediatePrivateKey,
            signatureAlgorithm: signatureAlgorithm
        )

        let endEntity = try endEntityCert.serializeAsPEM().pemString
        let intermediate = try intermediateCert.serializeAsPEM().pemString
        let root = try rootCert.serializeAsPEM().pemString

        return endEntity + "\n" + intermediate + "\n" + root
    }

    /// Creates a Certificate Signing Request (CSR) for a public key.
    ///
    /// This method generates a PKCS#10 certificate signing request that can be
    /// submitted to a Certificate Authority (CA) to obtain a signed certificate.
    /// It works with regular keychain keys of type P-256, P-384, P-521 and RSA (2048 bits or
    /// more), and with Secure Enclave P-256 keys. The request is signed with the key's own
    /// signature algorithm (ECDSA with SHA-256, SHA-384 or SHA-512 for the curves, SHA-256 with
    /// RSA for RSA keys).
    ///
    /// - Parameters:
    ///   - publicKey: The public key for which to create the CSR.
    ///   - config: The certificate configuration containing subject information.
    ///
    /// - Returns: A PEM-encoded certificate signing request.
    ///
    /// - Throws: ``CertificateError/unsupportedKeyFormat`` if the key is an RSA key under 2048
    ///   bits or of another unsupported type, or another ``CertificateError`` if the CSR cannot
    ///   be created.
    ///
    /// ## Example
    ///
    /// ```swift
    /// let config = CertificateManager.CertificateConfig(
    ///     commonName: "My Signing Key",
    ///     organization: "Example Inc",
    ///     organizationalUnit: "Security",
    ///     country: "US",
    ///     state: "California",
    ///     locality: "San Francisco",
    ///     emailAddress: "security@example.com"
    /// )
    ///
    /// let csrPEM = try CertificateManager.createCSR(
    ///     for: publicKey,
    ///     config: config
    /// )
    /// // Submit csrPEM to your CA
    /// ```
    ///
    /// - Note: A Secure Enclave key signs through the same path as any other keychain key,
    ///   without exposing its private key: the private key never leaves the hardware.
    ///
    /// - SeeAlso: ``createCSR(keyTag:config:)``
    public static func createCSR(
        for publicKey: SecKey,
        config: CertificateConfig
    ) throws -> String {
        // Find the corresponding private key reference (not the key material)
        guard let privateKey = try findPrivateKey(for: publicKey) else {
            throw CertificateError.invalidKeyData
        }

        return try signCSR(with: privateKey, config: config)
    }

    /// Creates a Certificate Signing Request (CSR) for a keychain-stored key.
    ///
    /// This convenience method creates a CSR for a key stored in the keychain,
    /// identified by its tag. The key is retrieved from the keychain and a CSR
    /// is generated for it. The key can be a P-256, P-384, P-521 or RSA (2048 bits or more) key,
    /// or a Secure Enclave P-256 key, which signs without exposing its private key.
    ///
    /// When the tag holds several keys, the request is for the first one that can sign, so an
    /// RSA key under 2048 bits next to a usable key is passed over. Between several keys that
    /// can sign, such as a P-256 and an RSA key, the keychain's order decides, so keep one key
    /// per tag when the certificate has to match the key a keychain signer uses, or pass that
    /// key's public key to ``createCSR(for:config:)``.
    ///
    /// - Parameters:
    ///   - keyTag: The keychain tag identifying the private key.
    ///   - config: The certificate configuration containing subject information.
    ///
    /// - Returns: A PEM-encoded certificate signing request.
    ///
    /// - Throws: ``CertificateError/unsupportedKeyFormat`` if the key is an RSA key under 2048
    ///   bits or of another unsupported type, or another ``CertificateError`` if the key cannot
    ///   be found or the CSR cannot be created.
    ///
    /// ## Example
    ///
    /// ```swift
    /// let csrPEM = try CertificateManager.createCSR(
    ///     keyTag: "com.example.signing.key",
    ///     config: config
    /// )
    /// ```
    ///
    /// - SeeAlso: ``createCSR(for:config:)``
    public static func createCSR(
        keyTag: String,
        config: CertificateConfig
    ) throws -> String {
        guard let privateKey = KeychainKeyType.preferredPrivateKey(tag: keyTag).key else {
            throw CertificateError.invalidKeyData
        }

        return try signCSR(with: privateKey, config: config)
    }

    // MARK: - Private Methods

    private static func createRootCA(
        privateKey: Certificate.PrivateKey,
        signatureAlgorithm: Certificate.SignatureAlgorithm,
        config: CertificateConfig
    ) throws -> Certificate {
        let subject = try createDistinguishedName(from: config)

        let extensions = try Certificate.Extensions {
            BasicConstraints.isCertificateAuthority(maxPathLength: 1)
            KeyUsage(keyCertSign: true, cRLSign: true)
            SubjectKeyIdentifier(hash: privateKey.publicKey)
        }

        let certificate = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: privateKey.publicKey,
            notValidBefore: Date().addingTimeInterval(-5 * 60),  // 5 minutes ago for clock skew
            notValidAfter: Date().addingTimeInterval(
                TimeInterval(config.validityDays * 24 * 60 * 60)),
            issuer: subject,
            subject: subject,
            signatureAlgorithm: signatureAlgorithm,
            extensions: extensions,
            issuerPrivateKey: privateKey
        )

        return certificate
    }

    private static func createIntermediateCA(
        privateKey: Certificate.PrivateKey,
        config: CertificateConfig,
        issuerCertificate: Certificate,
        issuerPrivateKey: Certificate.PrivateKey,
        signatureAlgorithm: Certificate.SignatureAlgorithm
    ) throws -> Certificate {
        let subject = try createDistinguishedName(from: config)
        let issuerKeyIdentifier = try authorityKeyIdentifier(issuedBy: issuerCertificate)

        let extensions = try Certificate.Extensions {
            BasicConstraints.isCertificateAuthority(maxPathLength: 0)
            KeyUsage(keyCertSign: true, cRLSign: true)
            SubjectKeyIdentifier(hash: privateKey.publicKey)
            issuerKeyIdentifier
        }

        let certificate = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: privateKey.publicKey,
            notValidBefore: Date().addingTimeInterval(-5 * 60),  // 5 minutes ago for clock skew
            notValidAfter: Date().addingTimeInterval(
                TimeInterval(config.validityDays * 24 * 60 * 60)),
            issuer: issuerCertificate.subject,
            subject: subject,
            signatureAlgorithm: signatureAlgorithm,
            extensions: extensions,
            issuerPrivateKey: issuerPrivateKey
        )

        return certificate
    }

    private static func createEndEntityCertificate(
        publicKey: Certificate.PublicKey,
        config: CertificateConfig,
        issuerCertificate: Certificate,
        issuerPrivateKey: Certificate.PrivateKey,
        signatureAlgorithm: Certificate.SignatureAlgorithm
    ) throws -> Certificate {
        let subject = try createDistinguishedName(from: config)
        let issuerKeyIdentifier = try authorityKeyIdentifier(issuedBy: issuerCertificate)

        let extensions = try Certificate.Extensions {
            BasicConstraints.notCertificateAuthority
            KeyUsage(digitalSignature: true)
            try ExtendedKeyUsage([.emailProtection])
            SubjectKeyIdentifier(hash: publicKey)
            issuerKeyIdentifier
        }

        let certificate = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: publicKey,
            notValidBefore: Date().addingTimeInterval(-5 * 60),  // 5 minutes ago for clock skew
            notValidAfter: Date().addingTimeInterval(
                TimeInterval(config.validityDays * 24 * 60 * 60)),
            issuer: issuerCertificate.subject,
            subject: subject,
            signatureAlgorithm: signatureAlgorithm,
            extensions: extensions,
            issuerPrivateKey: issuerPrivateKey
        )

        return certificate
    }

    // The authority key identifier of a certificate issued by `issuer`, copied from the issuer's
    // subject key identifier so the two agree by construction.
    private static func authorityKeyIdentifier(issuedBy issuer: Certificate) throws
        -> AuthorityKeyIdentifier
    {
        guard let subjectKeyIdentifier = try issuer.extensions.subjectKeyIdentifier else {
            throw CertificateError.signingFailed("the issuer certificate has no subject key identifier")
        }
        return AuthorityKeyIdentifier(keyIdentifier: subjectKeyIdentifier.keyIdentifier)
    }

    private static func createDistinguishedName(from config: CertificateConfig) throws
        -> DistinguishedName
    {
        try DistinguishedName {
            CommonName(config.commonName)
            OrganizationName(config.organization)
            OrganizationalUnitName(config.organizationalUnit)
            CountryName(config.country)
            StateOrProvinceName(config.state)
            LocalityName(config.locality)
            if let email = config.emailAddress {
                EmailAddress(email)
            }
        }
    }

    // Builds a request for a keychain private key and signs it through swift-certificates. A
    // Secure Enclave key signs the same way, because SecKeyCreateSignature never exposes the
    // private key material.
    private static func signCSR(with privateKey: SecKey, config: CertificateConfig) throws
        -> String
    {
        guard let keyType = KeychainKeyType(of: privateKey) else {
            throw CertificateError.unsupportedKeyFormat
        }

        // swift-crypto refuses an RSA key under 2048 bits here, which is a key format problem,
        // the same one createSelfSignedCertificateChain reports.
        let certificateKey: Certificate.PrivateKey
        do {
            certificateKey = try Certificate.PrivateKey(privateKey)
        } catch {
            throw CertificateError.unsupportedKeyFormat
        }

        do {
            let request = try CertificateSigningRequest(
                version: .v1,
                subject: createDistinguishedName(from: config),
                privateKey: certificateKey,
                attributes: .init(),
                signatureAlgorithm: keyType.signatureAlgorithm
            )
            return try request.serializeAsPEM().pemString
        } catch let error as CertificateError {
            throw error
        } catch {
            throw CertificateError.signingFailed(String(describing: error))
        }
    }

    // Finds the private key corresponding to a public key
    private static func findPrivateKey(for publicKey: SecKey) throws -> SecKey? {
        guard let publicKeyData = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
            throw CertificateError.invalidKeyData
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]

        var items: CFTypeRef?
        let status = unsafe SecItemCopyMatching(query as CFDictionary, &items)

        guard status == errSecSuccess,
            let keys = items as? [SecKey]
        else {
            return nil
        }

        for privateKey in keys {
            if let candidatePublicKey = SecKeyCopyPublicKey(privateKey),
                let candidatePublicKeyData = SecKeyCopyExternalRepresentation(
                    candidatePublicKey, nil) as Data?,
                candidatePublicKeyData == publicKeyData
            {
                return privateKey
            }
        }

        return nil
    }
}
