# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Until the 1.0.0 version is released, breaking changes bump the minor version (incrementing the `x` in `0.x.0`) and everything else bumps the patch version (incrementing the `y` in `0.x.y`). Each release names the c2pa-rs version it pins, since that decides which C2PA features, formats and fixes are available.

## [Unreleased]

<!-- Hand-written notes for the next release go here, chiefly migration
guidance for breaking changes. The per-change lines are generated from
commit subjects when the release is made; do not add them by hand.
When a change moves C2PA_VERSION, summarise what consumers gain or must
change under ### Changes from c2pa-rs; the release adds the c2pa-rs
entries and fails without the summary. -->

### Changes from c2pa-rs

* HTTP requests made while signing or validating, such as time-stamp and OCSP requests, now time out by default instead of waiting indefinitely.
* A C2PA manifest that is cut short in a JPEG is reported as incomplete instead of being read in part.
* Validation reports a collection hash with no URIs as malformed, and applies the trust allow-list only to the kinds of trust that support one.

## [0.1.0](https://github.com/contentauth/c2pa-swift/compare/v0.0.16...v0.1.0)
_12 November 2026_

Pins [c2pa-rs v0.92.0](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.92.0), up from v0.91.7.

### Upgrading

* Building now needs Swift 6.3 and Xcode 26.4 or later. The deployment targets are unchanged: iOS 16 and macOS 14.
* c2pa-rs 0.92 removed the C calls behind several Swift APIs, so they are gone:
  * `Builder.dataHashedPlaceholder(reservedSize:format:)` and `Builder.signDataHashedEmbeddable(signer:dataHash:format:asset:)`. Use `placeholder(format:)`, `setDataHashExclusions(_:)`, `updateHashFromStream(format:stream:)`, then `signEmbeddable(format:)`, with the signer set on the builder's `C2PAContext`.
  * `Builder.formatEmbeddable(_:format:)`. Use `composeManifest(_:format:)` on a builder, or the static `Builder.composeManifest(_:format:context:)` when you hold manifest bytes and no builder.
  * `Signer(settingsJSON:)`, `Signer(settingsTOML:)`, `Signer.loadSettings(_:format:)`, `Signer.SettingsFormat` and `C2PASettings.createSigner()`. A signer configured in settings now lives on the context: create a `C2PAContext` from the settings, create the builder from it with `Builder(context:manifestJSON:)`, and sign with `sign(format:source:destination:)`. A builder created without a context gets a default one, which has no signer.
* The closure passed to `Signer(algorithm:certificateChainPEM:tsa:sign:)` must be `@Sendable`.
* A `Signer` passed to `C2PAContext(signer:)` belongs to the context from then on; using it anywhere else throws. A signer passed in replaces any signer the settings configure, including `cawg_x509_signer`. Use `Signer.withCawgIdentity` for a signer that should add a `cawg.identity` assertion.

### Changes from c2pa-rs

* The C functions deprecated in 0.91 are removed, which removes the Swift APIs listed under Upgrading.
* Signing staples OCSP responses for the signing certificate chain into the manifest, and OCSP checking during validation is stricter about expired, future-dated and oversized responses.
* Validation enforces certificate key usage and the configured extended key usage list, and the CAWG interim certificate policy.
* Signing C2PA v1 claims is deprecated and logs a warning; c2pa-rs removes it in 0.93.0.
* Legacy MOV files without an `ftyp` box can be read and signed.

<details>
<summary>c2pa-rs changes from v0.91.7 to v0.92.0</summary>

[0.92.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.11...c2pa-v0.92.0)

* Staple OCSP responses for the signing certificate chain ([#2954](https://github.com/contentauth/c2pa-rs/pull/2954))
* *(sdk)* Isolate rejected TSA profile diagnostics ([#3031](https://github.com/contentauth/c2pa-rs/pull/3031))
* *(sdk)* Bound OCSP fetch allocation and reject oversized bodies ([#3030](https://github.com/contentauth/c2pa-rs/pull/3030))
* Verify RSA-PSS and SKI timestamp signers ([#3015](https://github.com/contentauth/c2pa-rs/pull/3015))
* *(sdk)* Accept issuer-signed OCSP responses without embedded certificates ([#3019](https://github.com/contentauth/c2pa-rs/pull/3019))
* *(sdk)* Honor the configured EKU list for claim signers ([#2854](https://github.com/contentauth/c2pa-rs/pull/2854))
* Enforce CAWG interim certificate policy and cutoff ([#3024](https://github.com/contentauth/c2pa-rs/pull/3024))
* Isolate OCSP evidence collection diagnostics ([#3023](https://github.com/contentauth/c2pa-rs/pull/3023))
* *(sdk)* Find `x5chain` by either label and reject malformed chains ([#2895](https://github.com/contentauth/c2pa-rs/pull/2895))
* Preserve numeric arrays and CBOR bytes in JSON reports ([#2998](https://github.com/contentauth/c2pa-rs/pull/2998))
* Add built-in EKUs by default ([#2755](https://github.com/contentauth/c2pa-rs/pull/2755))
* Add deprecation warning log for v1 claim signing ([#2937](https://github.com/contentauth/c2pa-rs/pull/2937))
* Decrease MAX_HASH_BUF to 16MB ([#2734](https://github.com/contentauth/c2pa-rs/pull/2734))
* Ensure generator actions are created_actions ([#2720](https://github.com/contentauth/c2pa-rs/pull/2720))
* Use claim signature URI for OCSP status codes ([#2728](https://github.com/contentauth/c2pa-rs/pull/2728))
* Report CBOR byte strings correctly in crJSON output ([#2672](https://github.com/contentauth/c2pa-rs/pull/2672))
* C2PA v1 claim signing is deprecated in 0.92.0 and will be removed in 0.93.0,
  scheduled for mid-January 2027. Omit `claim_version` or set it to `2` to sign
  C2PA v2 claims. Reading and validating existing v1 claims is unaffected. See
  the [migration guide](https://github.com/contentauth/c2pa-rs/blob/c2pa-v0.92.0/docs/c2pa-v1-signing-migration.md).
* [**breaking**] Remove APIs that were marked deprecated in 0.91 ([#2751](https://github.com/contentauth/c2pa-rs/pull/2751))
* Expose a dedicated (C FFI) API to set a label on the Builder ([#2781](https://github.com/contentauth/c2pa-rs/pull/2781))
* *(c2pa_c_ffi)* Validate callback signature length ([#2758](https://github.com/contentauth/c2pa-rs/pull/2758))
* Bump id3 to 1.17.2 to cap decompressed ID3v2 frame size ([#2699](https://github.com/contentauth/c2pa-rs/pull/2699))
* Use scrambled opaque IDs instead of real addresses for c_ffi handles ([#2559](https://github.com/contentauth/c2pa-rs/pull/2559))

[0.91.11](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.10...c2pa-v0.91.11)

* Restore redacted V1/V2 ingredient compatibility (backport #3021) ([#3022](https://github.com/contentauth/c2pa-rs/pull/3022))
* Require claimSignature check for redacted Claim-v1 ingredients (backport #3006) ([#3017](https://github.com/contentauth/c2pa-rs/pull/3017))
* *(sdk)* Backport trust-purpose separation and unknown revocation to stable ([#3009](https://github.com/contentauth/c2pa-rs/pull/3009))
* Backport initial metadata request guard to stable ([#2683](https://github.com/contentauth/c2pa-rs/pull/2683)) ([#3008](https://github.com/contentauth/c2pa-rs/pull/3008))
* *(sdk)* Enforce certificate key usage rules (backport #2972) ([#2973](https://github.com/contentauth/c2pa-rs/pull/2973))
* Backport explicit raw crypto serde support to stable ([#3001](https://github.com/contentauth/c2pa-rs/pull/3001)) ([#3002](https://github.com/contentauth/c2pa-rs/pull/3002))

[0.91.10](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.9...c2pa-v0.91.10)

* Encode collection hash URIs as array and preserve backwards compatibility (backport #2753) ([#2999](https://github.com/contentauth/c2pa-rs/pull/2999))

[0.91.9](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.8...c2pa-v0.91.9)

* Port VULN fixes from main to stable branch ([#2993](https://github.com/contentauth/c2pa-rs/pull/2993))

[0.91.8](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.7...c2pa-v0.91.8)

* Backport OCSP live-fetch override to stable ([#2787](https://github.com/contentauth/c2pa-rs/pull/2787)) ([#2975](https://github.com/contentauth/c2pa-rs/pull/2975))
* Harden against BMFF Merkle validation bypass from HashMap-ordered mdat pairing (backport #2946) ([#2958](https://github.com/contentauth/c2pa-rs/pull/2958))
* Support legacy MOV files without ftyp boxes (backport #2967) ([#2969](https://github.com/contentauth/c2pa-rs/pull/2969))
* *(sdk)* Report X.509 identity signature statuses against the identity assertion (backport #2841) ([#2991](https://github.com/contentauth/c2pa-rs/pull/2991))
* Backport spec-version signature URI validation to stable ([#2971](https://github.com/contentauth/c2pa-rs/pull/2971)) ([#2990](https://github.com/contentauth/c2pa-rs/pull/2990))
* *(sdk)* Backport signature insideValidity fix to stable ([#2853](https://github.com/contentauth/c2pa-rs/pull/2853)) ([#2985](https://github.com/contentauth/c2pa-rs/pull/2985))
* *(sdk)* Backport credential rejection validation fix to stable ([#2852](https://github.com/contentauth/c2pa-rs/pull/2852)) ([#2984](https://github.com/contentauth/c2pa-rs/pull/2984))
* *(sdk)* Backport CA certificate validity reporting to stable ([#2819](https://github.com/contentauth/c2pa-rs/pull/2819)) ([#2983](https://github.com/contentauth/c2pa-rs/pull/2983))
* *(sdk)* Backport revoked credential trust fix to stable ([#2823](https://github.com/contentauth/c2pa-rs/pull/2823)) ([#2982](https://github.com/contentauth/c2pa-rs/pull/2982))
* *(sdk)* Backport OCSP good-response expiry fix to stable ([#2822](https://github.com/contentauth/c2pa-rs/pull/2822)) ([#2981](https://github.com/contentauth/c2pa-rs/pull/2981))
* *(sdk)* Report OCSP skipped for unusable staples (backport #2821) ([#2979](https://github.com/contentauth/c2pa-rs/pull/2979))
* *(sdk)* Use time-stamp genTime as attested time (backport #2816) ([#2978](https://github.com/contentauth/c2pa-rs/pull/2978))
* *(sdk)* Verify time-stamp signed attributes as encoded (backport #2815) ([#2977](https://github.com/contentauth/c2pa-rs/pull/2977))
* *(sdk)* Ignore future OCSP responses (backport #2820) ([#2974](https://github.com/contentauth/c2pa-rs/pull/2974))
* Bound remote manifest response reads (CAI-13473) (backport #2920) ([#2957](https://github.com/contentauth/c2pa-rs/pull/2957))
* *(sdk)* Send signer TSA headers with timestamp assertion requests (backport #2762) ([#2953](https://github.com/contentauth/c2pa-rs/pull/2953))
* *(sdk)* Serialize binary thumbnails with crJSON MIME fields (backport #2917) ([#2952](https://github.com/contentauth/c2pa-rs/pull/2952))
* Encode soft binding block values as CBOR bstr when supplied as JSON ([#2689](https://github.com/contentauth/c2pa-rs/pull/2689)) (backport #2757) ([#2948](https://github.com/contentauth/c2pa-rs/pull/2948))
* Don't auto-add a second actions assertion for v1 claims (CAI-13962) ([#2782](https://github.com/contentauth/c2pa-rs/pull/2782)) ([#2934](https://github.com/contentauth/c2pa-rs/pull/2934))

</details>

### Added

* *(context)* Accept a `Signer` built in code, and sign through the context's signer with `Builder.sign(format:source:destination:)` ([#200](https://github.com/contentauth/c2pa-swift/pull/200))
* *(docs)* Move the version selector into the navigation bar ([#195](https://github.com/contentauth/c2pa-swift/pull/195))

### Documented

* Add versioned Swift API documentation ([#186](https://github.com/contentauth/c2pa-swift/pull/186))
* Fix the versioned documentation pipeline ([#193](https://github.com/contentauth/c2pa-swift/pull/193))
* Update security reporting ([#192](https://github.com/contentauth/c2pa-swift/pull/192))
* Remove the remaining pointer to HackerOne and move the API documentation notes ([#196](https://github.com/contentauth/c2pa-swift/pull/196))

### Fixed

* Release the signer callback box when signer creation fails, and report stream write and flush errors ([#188](https://github.com/contentauth/c2pa-swift/pull/188))

### Other

* [**breaking**] Raise the toolchain floor to Swift 6.3 and Xcode 26.4, and make `C2PAContext` and `WebServiceSigner` `Sendable` ([#189](https://github.com/contentauth/c2pa-swift/pull/189))
* [**breaking**] Migrate off the C API calls removed in c2pa-rs 0.92 ([#200](https://github.com/contentauth/c2pa-swift/pull/200))

### Updated dependencies

* [**breaking**] Track c2pa-rs v0.92.0 ([#200](https://github.com/contentauth/c2pa-swift/pull/200))

## [0.0.16](https://github.com/contentauth/c2pa-swift/compare/v0.0.15...v0.0.16)
_27 October 2026_

Pins [c2pa-rs v0.91.7](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.91.7), up from v0.91.3.

### Changes from c2pa-rs

* Valid MOV files are no longer rejected by the BMFF type check.
* Time-stamps that use SHA-1 message imprints are ignored during validation.
* c2pa-rs moves to an updated ECDSA implementation, and its HTTPS requests use TLS libraries at versions that distrust eMudhra root certificates.

<details>
<summary>c2pa-rs changes from v0.91.3 to v0.91.7</summary>

[0.91.7](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.6...c2pa-v0.91.7)

* Enforce compatible TLS dependency minimums (backport #2930) ([#2932](https://github.com/contentauth/c2pa-rs/pull/2932))
* Require eMudhra distrust updates in TLS dependencies (backport #2928) ([#2929](https://github.com/contentauth/c2pa-rs/pull/2929))

[0.91.6](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.5...c2pa-v0.91.6)

* Adopt c2pa_raw_crypto 0.2.0 and updated ECDSA stack (backport #2908) ([#2909](https://github.com/contentauth/c2pa-rs/pull/2909))

[0.91.5](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.4...c2pa-v0.91.5)

* Bmff_io type check not allowing valid mov (backport #2894) ([#2899](https://github.com/contentauth/c2pa-rs/pull/2899))

[0.91.4](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.3...c2pa-v0.91.4)

* Ignore SHA-1 timestamp imprints (backport #2830) ([#2886](https://github.com/contentauth/c2pa-rs/pull/2886))

</details>

### Updated dependencies

* Track c2pa-rs v0.91.7 ([#187](https://github.com/contentauth/c2pa-swift/pull/187))

## [0.0.15](https://github.com/contentauth/c2pa-swift/compare/v0.0.14...v0.0.15)
_18 October 2026_

Pins [c2pa-rs v0.91.3](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.91.3), up from v0.91.2.

### Changes from c2pa-rs

* Validation rejects Ed25519 certificates that carry algorithm parameters.
* SVG assets whose root element uses a namespace prefix can be read and signed.

<details>
<summary>c2pa-rs changes from v0.91.2 to v0.91.3</summary>

[0.91.3](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.2...c2pa-v0.91.3)

* Update zip to 9.0.4 (backport #2876) ([#2877] (https://github.com/contentauth/c2pa-rs/pull/2877))
* Validate ed25519 certs have no alg params (backport #2785) ([#2873](https://github.com/contentauth/c2pa-rs/pull/2873))
* Fix namespacing on SVG root element support (backport #2801) ([#2861](https://github.com/contentauth/c2pa-rs/pull/2861))
* Expose a dedicated (C FFI) API to set a label on the Builder (backport #2781) ([#2788](https://github.com/contentauth/c2pa-rs/pull/2788))

</details>

### Fixed

* *(build)* Patch the opaque `C2paStream` declaration in the C2PAC header so Swift can name it ([#181](https://github.com/contentauth/c2pa-swift/pull/181))

### Updated dependencies

* Track c2pa-rs v0.91.3 ([#184](https://github.com/contentauth/c2pa-swift/pull/184))

## [0.0.14](https://github.com/contentauth/c2pa-swift/compare/v0.0.13...v0.0.14)
_07 October 2026_

Pins [c2pa-rs v0.91.2](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.91.2), up from v0.90.0.

### Upgrading

* From c2pa-rs 0.91, signing verifies the manifest it has just signed and fails if the first action is not `c2pa.created` (a new asset, with a `digitalSourceType`) or `c2pa.opened` (derived from a parent ingredient). Declare that action in the manifest's `c2pa.actions` assertion, or call `Builder.setIntent(_:)` and let the builder add it.

### Changes from c2pa-rs

* Signing verifies the manifest it has just signed and fails if it would not validate; see Upgrading.
* Validation follows the C2PA 2.3 and 2.4 specifications, so the same asset can report different validation statuses than before.
* New formats: ZIP-based documents (EPUB, Office Open XML, OpenDocument, OpenXPS), plain text, and writing manifests into PDFs.
* HTTP requests check every redirect hop, `did:web` resolution refuses loopback hosts, and CAWG identity credentials must come from trusted issuers.
* SVG support no longer accepts generic XML documents.
* Validation rejects BMFF Merkle proofs with out-of-order locations and thumbnails in update manifests, and reading a PDF decompresses at most 64 MB of cross-reference data.
* Many parsers are hardened against malformed input, and manifest resource paths can no longer reach files outside their folder.

<details>
<summary>c2pa-rs changes from v0.90.0 to v0.91.2</summary>

[0.91.2](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.1...c2pa-v0.91.2)

* Derive manifest box order from JUMBF type UUID, not label (backport #2739) ([#2784](https://github.com/contentauth/c2pa-rs/pull/2784))
* Reject BMFF Merkle proof boxes with non-sequential locations (backport #2702) ([#2740](https://github.com/contentauth/c2pa-rs/pull/2740))
* Limit xref-decompression in lopdf to 64 MB (CAI-13300) (backport #2744) ([#2776](https://github.com/contentauth/c2pa-rs/pull/2776))
* Reject thumbnails in update manifests (CAI-13254) (backport #2743) ([#2777](https://github.com/contentauth/c2pa-rs/pull/2777))
* Only encode claim CBOR with specVersion if it's present in claim (backport #2746) ([#2747](https://github.com/contentauth/c2pa-rs/pull/2747))

[0.91.1](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.0...c2pa-v0.91.1)

* Implement pdf manifest writing (backport #2666) ([#2700](https://github.com/contentauth/c2pa-rs/pull/2700))
* Ignore unreferenced claims when reconciling validation statuses (backport #2686) ([#2735](https://github.com/contentauth/c2pa-rs/pull/2735))
* Validate live OCSP responder certs at current time and complete claim verification on revocation (backport #2688) ([#2724](https://github.com/contentauth/c2pa-rs/pull/2724))
* Skip only the real C2PA jumb box in JPEG XL box hashing (backport #2695) ([#2723](https://github.com/contentauth/c2pa-rs/pull/2723))
* CAWG identity assertion mismatch reporting (backport #2713) ([#2719](https://github.com/contentauth/c2pa-rs/pull/2719))
* Reject invalid RSA public exponents in certificate profiles (CAI-13156) (backport #2712) ([#2718](https://github.com/contentauth/c2pa-rs/pull/2718))
* Bump id3 to 1.17.2 to cap decompressed ID3v2 frame size (backport #2699) ([#2716](https://github.com/contentauth/c2pa-rs/pull/2716))
* Check values to avoid underflow in identity flows (backport #2697) ([#2711](https://github.com/contentauth/c2pa-rs/pull/2711))
* Bound cumulative TIFF IFD entry byte counts to file size (backport #2669) ([#2706](https://github.com/contentauth/c2pa-rs/pull/2706))
* Reject oversized XMP instead of panicking on JPEG APP1 write (backport #2687) ([#2705](https://github.com/contentauth/c2pa-rs/pull/2705))
* Harden against integer underflow attacks in XMP trailer parsing (backport #2670) ([#2704](https://github.com/contentauth/c2pa-rs/pull/2704))

[0.91.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.90.22...c2pa-v0.91.0)

* Implement remote signing for CAWG X.509 identity assertions ([#2635](https://github.com/contentauth/c2pa-rs/pull/2635))
* Add native plain-text asset handler (A.8) ([#2494](https://github.com/contentauth/c2pa-rs/pull/2494))
* Credential-holder identity signer in the C API ([#2603](https://github.com/contentauth/c2pa-rs/pull/2603))
* Clean up asset_io, rename things, share common code, and add private registry through `Context` ([#2491](https://github.com/contentauth/c2pa-rs/pull/2491))
* Add ZIP support (+ EPUB, Office Open XML, Open Document, and OpenXPS) and Collection Data Hash assertion ([#499](https://github.com/contentauth/c2pa-rs/pull/499))
* Add related assertions field and validation to c2pa.actions ([#2446](https://github.com/contentauth/c2pa-rs/pull/2446))
* Add digital source type field to ingredient ([#2447](https://github.com/contentauth/c2pa-rs/pull/2447))
* Add support for general boxes hash exclusions ([#2513](https://github.com/contentauth/c2pa-rs/pull/2513))
* [**breaking**] Update for C2PA 2.3 spec ([#2545](https://github.com/contentauth/c2pa-rs/pull/2545))
* *(crjson)* Implement isUpdateManifest and isCompressedManifest fields ([#2185](https://github.com/contentauth/c2pa-rs/pull/2185))
* Add `Error::AssertionEncoding` error source to error message ([#2544](https://github.com/contentauth/c2pa-rs/pull/2544))
* Simplify error handling in `IcaSignatureVerifier` methods ([#2532](https://github.com/contentauth/c2pa-rs/pull/2532))
* Make BMFF hash exclusion of /free and /skip boxes configurable ([#2511](https://github.com/contentauth/c2pa-rs/pull/2511))
* *(sdk)* Read support for c2md (JUMBF data) manifests ([#2380](https://github.com/contentauth/c2pa-rs/pull/2380))
* New builder method to combine filtering of actions and ingredients ([#2379](https://github.com/contentauth/c2pa-rs/pull/2379))
* [**breaking**] Split out c2pa-raw-crypto, take 2 ([#2231](https://github.com/contentauth/c2pa-rs/pull/2231))
* [**breaking**] Enable verify after sign by default ([#2277](https://github.com/contentauth/c2pa-rs/pull/2277))
* *(sdk)* Gate Builder action/ingredient filtering behind experimental feature flag ([#2340](https://github.com/contentauth/c2pa-rs/pull/2340))
* *(sdk)* Add Builder action/ingredient removal API ([#2281](https://github.com/contentauth/c2pa-rs/pull/2281))
* Add manifests without out modifying and source data. ([#2276](https://github.com/contentauth/c2pa-rs/pull/2276))
* Cert-expiration check ignoring trusted timestamp for nested-ingredient claims (backport #2679) ([#2682](https://github.com/contentauth/c2pa-rs/pull/2682))
* Reject data hash exclusions that don't match the manifest location (backport) ([#2673](https://github.com/contentauth/c2pa-rs/pull/2673))
* Migrate legacy trust anchors in Settings::from_string() (backport) ([#2671](https://github.com/contentauth/c2pa-rs/pull/2671))
* Reject BMFF assets with a C2PA box that resolves to no manifest ([#2606](https://github.com/contentauth/c2pa-rs/pull/2606))
* Resolve OCSP issuer from trust anchor when x5chain omits it ([#2608](https://github.com/contentauth/c2pa-rs/pull/2608))
* Report unrecognized CAWG identity sig_type instead of silently ignoring it ([#2614](https://github.com/contentauth/c2pa-rs/pull/2614))
* Reject non-contiguous C2PA APP11 segments when computing JPEG manifest-store exclusion ([#2610](https://github.com/contentauth/c2pa-rs/pull/2610))
* Reject data hash exclusions for detached manifests without a matching C2PA box ([#2643](https://github.com/contentauth/c2pa-rs/pull/2643))
* *(sdk)* Correct two bugs in online OCSP responder validation (#2542 follow-up) ([#2616](https://github.com/contentauth/c2pa-rs/pull/2616))
* Enforce zero-content rule for all redacted assertion slots ([#2527](https://github.com/contentauth/c2pa-rs/pull/2527))
* Populate common_name in CAWG X.509 signature verification ([#2634](https://github.com/contentauth/c2pa-rs/pull/2634))
* *(sdk)* Correct label_with_instance suffix threshold in ManifestAssertion ([#2346](https://github.com/contentauth/c2pa-rs/pull/2346))
* Reject fragmented BMFF fragments matching a Merkle map without an initHash ([#2609](https://github.com/contentauth/c2pa-rs/pull/2609))
* Correct OCSP status validation-log classification ([#2620](https://github.com/contentauth/c2pa-rs/pull/2620))
* Normalize path URIs on collection hash ([#2605](https://github.com/contentauth/c2pa-rs/pull/2605))
* Reject signing certificate whose key algorithm does not match the COSE signing algorithm ([#2612](https://github.com/contentauth/c2pa-rs/pull/2612))
* Check issuing CA revocation via AIA on the online OCSP fetch path ([#2615](https://github.com/contentauth/c2pa-rs/pull/2615))
* Dynamic assertions sharing a label each get their own placeholder ([#2602](https://github.com/contentauth/c2pa-rs/pull/2602))
* X.509 cert with missing org should not be a reporting failure ([#2540](https://github.com/contentauth/c2pa-rs/pull/2540))
* Handling ingredient manifest label collisions (spec v2.4, 18.16.12) ([#2585](https://github.com/contentauth/c2pa-rs/pull/2585))
* Match BMFF hard-binding label on base, not bare prefix ([#2588](https://github.com/contentauth/c2pa-rs/pull/2588))
* Authorize the OCSP responder on the online path before accepting a response ([#2542](https://github.com/contentauth/c2pa-rs/pull/2542))
* Fix bad error message ([#2580](https://github.com/contentauth/c2pa-rs/pull/2580))
* [**breaking**] C2PA 2.4 validation ([#2578](https://github.com/contentauth/c2pa-rs/pull/2578))
* Propagate hard errors when parsing ingredient streams ([#2176](https://github.com/contentauth/c2pa-rs/pull/2176))
* Consistently use xmp.iid: instead of xmp:iid: ([#2563](https://github.com/contentauth/c2pa-rs/pull/2563))
* *(sdk)* Prevent ingredient assertions from canceling active-manifest failures (CAI-12751) ([#2535](https://github.com/contentauth/c2pa-rs/pull/2535))
* Don't abort verification on an undecodable soft-binding/cloud-data assertion ([#2512](https://github.com/contentauth/c2pa-rs/pull/2512))
* *(riff)* Support image/x-webp in WebP signing path ([#2259](https://github.com/contentauth/c2pa-rs/pull/2259))
* Apply certificate validity checks to all intermediate CAs ([#2480](https://github.com/contentauth/c2pa-rs/pull/2480))
* Filter functions did not consider `ingredient` parameter ([#2541](https://github.com/contentauth/c2pa-rs/pull/2541))
* Hash a range of 4 GiB or more without hanging on 32-bit targets (CAI-13325) ([#2524](https://github.com/contentauth/c2pa-rs/pull/2524))
* Include c2paAsset (role, sig_type, referenced_assertions) in IcaCredentialSummary ([#2534](https://github.com/contentauth/c2pa-rs/pull/2534))
* Harden against invalid  labels as CAWG identity hard bindings ([#2538](https://github.com/contentauth/c2pa-rs/pull/2538))
* Remove `validationResults` requires `activeManifest` when serializing v3 ingredients ([#2429](https://github.com/contentauth/c2pa-rs/pull/2429))
* *(sdk)* [**breaking**] Use CAWG identity assertion v1.3 status codes for X.509 signature validation ([#2516](https://github.com/contentauth/c2pa-rs/pull/2516))
* Set allActionsIncluded per C2PA 2.4 spec when opening/re-saving without other changes (CAI-13222) ([#2503](https://github.com/contentauth/c2pa-rs/pull/2503))
* Harden against unbounded memory allocation attack in JPEG XL parser ([#2453](https://github.com/contentauth/c2pa-rs/pull/2453))
* *(sdk)* [**breaking**] Block redirect SSRF via per-hop validation; add allow_redirects (CAI-12574) ([#2433](https://github.com/contentauth/c2pa-rs/pull/2433))
* Harden against arbitrary file write via manifest resource path traversal in Reader::to_folder ([#2462](https://github.com/contentauth/c2pa-rs/pull/2462))
* Hardening against potential deep recursion in update manifests with parent cycles ([#2493](https://github.com/contentauth/c2pa-rs/pull/2493))
* Harden against local_id truncation issue in accessing BMFF merkle maps ([#2454](https://github.com/contentauth/c2pa-rs/pull/2454))
* Reject BMFF update manifest without a paired original manifest ([#2471](https://github.com/contentauth/c2pa-rs/pull/2471))
* Reject BMFF Merkle map location that overflows u32 chunk index (CAI-12884) ([#2445](https://github.com/contentauth/c2pa-rs/pull/2445))
* Diamond inputTo manifest exponential reverifications depending on ingredient paths reachability ([#2492](https://github.com/contentauth/c2pa-rs/pull/2492))
* Propagate created flag to metadata assertions ([#2459](https://github.com/contentauth/c2pa-rs/pull/2459))
* Allow dc:created and dc:modified in c2pa.metadata (CAI-13221) ([#2425](https://github.com/contentauth/c2pa-rs/pull/2425))
* Avoid QoS runtime detection warning ([#2467](https://github.com/contentauth/c2pa-rs/pull/2467))
* *(sdk)* Parse PEM cert chain to DER for RemoteSigner ([#2414](https://github.com/contentauth/c2pa-rs/pull/2414))
* *(sdk)* Validate inputTo ingredients against manifest tampering ([#2455](https://github.com/contentauth/c2pa-rs/pull/2455))
* *(sdk)* Prevent panic on out-of-range timestamp in GeneralizedTime conversion ([#2469](https://github.com/contentauth/c2pa-rs/pull/2469))
* Complete OCSP responder certificate path from signer x5chain ([#2468](https://github.com/contentauth/c2pa-rs/pull/2468))
* `created` and `kind` flags should roundtrip in Builder archives ([#2460](https://github.com/contentauth/c2pa-rs/pull/2460))
* Relax field restriction requirements on ingredients ([#2450](https://github.com/contentauth/c2pa-rs/pull/2450))
* Support Xpath indices ([#2434](https://github.com/contentauth/c2pa-rs/pull/2434))
* Builder.save_to_stream was not adding timestamp assertions CAI-21732 ([#2437](https://github.com/contentauth/c2pa-rs/pull/2437))
* Ensure inception action is only auto-added once ([#2438](https://github.com/contentauth/c2pa-rs/pull/2438))
* Chain resources in `Builder::add_ingredient_from_stream` ([#2432](https://github.com/contentauth/c2pa-rs/pull/2432))
* Gate lopdf's rayon feature by real thread availability ([#2428](https://github.com/contentauth/c2pa-rs/pull/2428))
* Preserve identity assertions in split-signing paths ([#2421](https://github.com/contentauth/c2pa-rs/pull/2421))
* *(sdk)* Reject did:web documents whose id doesn't match the requested DID ([#2411](https://github.com/contentauth/c2pa-rs/pull/2411))
* Split CAWG trust config into a dedicated CawgTrust struct (CAI-12709) ([#2278](https://github.com/contentauth/c2pa-rs/pull/2278))
* Make sure the closure variables are evaluated at the right time in filter_ingredients (unstable_builder_filter) ([#2413](https://github.com/contentauth/c2pa-rs/pull/2413))
* Make URI checks for (data)boxes when going through redactions more strict ([#2390](https://github.com/contentauth/c2pa-rs/pull/2390))
* Harden against integer underflow attacks in  ID3 v2.3 frame decoder ([#2284](https://github.com/contentauth/c2pa-rs/pull/2284))
* Replace mp4 crate with hardened native BMFF sample reader (CAI-12277) ([#2357](https://github.com/contentauth/c2pa-rs/pull/2357))
* Emit empty redacted_assertions for claim.v2 with no redactions ([#2287](https://github.com/contentauth/c2pa-rs/pull/2287))
* Validate c2pa.translated action for source and target languages params ([#2378](https://github.com/contentauth/c2pa-rs/pull/2378))
* Trim whitespace padding around formats ([#2376](https://github.com/contentauth/c2pa-rs/pull/2376))
* Remove archive assertions when constructing builder from archive ([#2374](https://github.com/contentauth/c2pa-rs/pull/2374))
* Reject timed-media BMFF Merkle maps that verify against no track ([#2369](https://github.com/contentauth/c2pa-rs/pull/2369))
* Thumbnails silently dropped when format string has uppercase mimetype ([#2365](https://github.com/contentauth/c2pa-rs/pull/2365))
* Updates missing 2.2 validation steps ([#2312](https://github.com/contentauth/c2pa-rs/pull/2312))
* Harden against integer overflow attacks in exclusion subsets checks in BMFF hash processing ([#2359](https://github.com/contentauth/c2pa-rs/pull/2359))
* Reject loopback and DNS-rebinding hosts in did:web resolution (CAI-10364) ([#2349](https://github.com/contentauth/c2pa-rs/pull/2349))
* Harden against memory amplification attacks in copy of strip, tile and big table of TIFF file ([#2282](https://github.com/contentauth/c2pa-rs/pull/2282))
* Terminate crJSON b64' byte-string values with closing quote ([#2333](https://github.com/contentauth/c2pa-rs/pull/2333))
* Integer underflow panic in read_desc_box via JUMD toggle-driven field size mismatch ([#2334](https://github.com/contentauth/c2pa-rs/pull/2334))
* Support additional MP3 mime_types for compatibility ([#2320](https://github.com/contentauth/c2pa-rs/pull/2320))
* Harden against arbitrary Local file read and exfiltration via manifest relative path traversal attacks ([#2271](https://github.com/contentauth/c2pa-rs/pull/2271))
* [**breaking**] Remove generic XML support from SVG handler ([#2311](https://github.com/contentauth/c2pa-rs/pull/2311))
* [**breaking**] Enforce trusted-issuer allow-list for CAWG ICA credentials (CAI-11347) ([#2209](https://github.com/contentauth/c2pa-rs/pull/2209))
* Builder style c_ffi_api functions will now consistently consume the self parameter ([#2344](https://github.com/contentauth/c2pa-rs/pull/2344))

[0.90.21](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.90.20...c2pa-v0.90.21)

* Identity assertion validation uses the caller's cawg_trust settings (stable backport, #2599) ([#2604](https://github.com/contentauth/c2pa-rs/pull/2604))

[0.90.17](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.90.16...c2pa-v0.90.17)

* Merge vulnerability fixes ([#2579](https://github.com/contentauth/c2pa-rs/pull/2579))

[0.90.12](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.90.11...c2pa-v0.90.12)

* *(sdk)* Validate inputTo ingredients against manifest tampering (#2… ([#2476](https://github.com/contentauth/c2pa-rs/pull/2476))

[0.90.6](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.90.5...c2pa-v0.90.6)

* Upgrade lopdf to 0.44.0 and drop ttf-parser advisory exemption (backport #2417) ([#2418](https://github.com/contentauth/c2pa-rs/pull/2418))

[0.90.4](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.90.3...c2pa-v0.90.4)

* New builder method to combine filtering of actions and ingredients ([#2379](https://github.com/contentauth/c2pa-rs/pull/2379)) ([#2401](https://github.com/contentauth/c2pa-rs/pull/2401))
* Make URI checks for (data)boxes when going through redactions mo… ([#2404](https://github.com/contentauth/c2pa-rs/pull/2404))
* Unify partially-applied feature name change

</details>

### Other

* *(ci)* Address review feedback on the c2pa-rs tracker workflows ([#169](https://github.com/contentauth/c2pa-swift/pull/169))
* *(test)* Give the test manifests a `c2pa.created` first action ([#176](https://github.com/contentauth/c2pa-swift/pull/176))

### Updated dependencies

* Track c2pa-rs v0.90.22 ([#168](https://github.com/contentauth/c2pa-swift/pull/168))
* [**breaking**] Track c2pa-rs v0.91.2 ([#178](https://github.com/contentauth/c2pa-swift/pull/178))

## [0.0.13](https://github.com/contentauth/c2pa-swift/compare/v0.0.12...v0.0.13)
_08 September 2026_

Pins [c2pa-rs v0.90.0](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.90.0), up from v0.85.2.

### Upgrading

* `C2PA.readFile(at:dataDir:)` and `C2PA.signFile(source:destination:manifestJSON:signerInfo:dataDir:)` lose their `dataDir` parameter. Drop the argument; to extract a resource, use `Reader.resource(uri:to:)`.
* `C2PA.readIngredient(at:dataDir:)` is removed. Add an ingredient from its file with `Builder.addIngredient(json:format:from:)`, or from an ingredient archive with `Builder.addIngredient(fromArchive:)`.
* Settings no longer apply to the whole process. Creating a `C2PASettings` used to load it for every later reader and signer; now it applies only where it is used. Pass it to a `C2PAContext` and create readers and builders from that context, or the default settings apply, including for trust and verification.
* `C2PAError.ingredientDataNotFound` is removed, so a `case .ingredientDataNotFound` no longer compiles.
* `C2PA.readFile(at:)` and `C2PA.signFile` take the format from the file extension and throw for an extension with no known MIME type.
* The swift-crypto floor moves to 4.5.1, from 3.0.0 with a `< 4.0.0` cap, which picks up the fix for CVE-2026-43823. A package that pins swift-crypto 3.x must move to 4.x.

### Changes from c2pa-rs

* Parsers for PNG, BMFF, JPEG XL and JUMBF are hardened against integer overflows, underflows and decompression bombs in malformed assets.
* OCSP responses are bound to the signing certificate, and a server-side request forgery in CAWG `did:web` resolution is fixed.
* The C API gains the crJSON report, which `Reader.crJSON()` in this release exposes.

<details>
<summary>c2pa-rs changes from v0.85.2 to v0.90.0</summary>

[0.90.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.89.3...c2pa-v0.90.0)

* Transition release onto the new scheduled breaking-change release train (see [release process](https://github.com/contentauth/c2pa-rs/blob/main/docs/release-process.md)). This is a version-only bump: there are no `c2pa` library code changes since 0.89.3 ([#2250](https://github.com/contentauth/c2pa-rs/pull/2250)).

[0.89.3](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.89.2...c2pa-v0.89.3)

* Harden against integer underflow attacks in PNG iTxt chunks XMP parsing ([#2274](https://github.com/contentauth/c2pa-rs/pull/2274))
* Harden against integer overflow attacks in BMFF parser ([#2280](https://github.com/contentauth/c2pa-rs/pull/2280))
* Resource_to_stream returns error for unknown resource URIs instead of manifest JUMBF ([#2289](https://github.com/contentauth/c2pa-rs/pull/2289)) ([#2290](https://github.com/contentauth/c2pa-rs/pull/2290))

[0.89.2](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.89.1...c2pa-v0.89.2)

* Bind OCSP response certId to the signing certificate (CAI-11829) ([#2273](https://github.com/contentauth/c2pa-rs/pull/2273))
* Ensure created has a dst and don't add parent when actions already exist ([#2264](https://github.com/contentauth/c2pa-rs/pull/2264))
* Integer overflow panic in bmff_to_jumbf_exclusions via DataMap offset addition ([#2263](https://github.com/contentauth/c2pa-rs/pull/2263))

[0.89.1](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.89.0...c2pa-v0.89.1)

* Resolve crate audit advisories (lopdf, quick-xml, crossbeam-epoch, ttf-parser) ([#2268](https://github.com/contentauth/c2pa-rs/pull/2268))
* Don't serialize empty values ([#2254](https://github.com/contentauth/c2pa-rs/pull/2254))
* CAI-10364 (Server-Side Request Forgery (SSRF) via CAWG did:web Resolution during Post-Validation ) ([#2168](https://github.com/contentauth/c2pa-rs/pull/2168))

[0.89.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.88.0...c2pa-v0.89.0)

* Add source to `HttpResolverError::Other` error message ([#2237](https://github.com/contentauth/c2pa-rs/pull/2237))
* Auto format detect for Reader ([#2181](https://github.com/contentauth/c2pa-rs/pull/2181))
* Harden JUMBF and JPEG XL parsers against Brotli decompression bombs ([#2210](https://github.com/contentauth/c2pa-rs/pull/2210))

[0.88.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.87.0...c2pa-v0.88.0)

* Remove some long deprecated APIs ([#2206](https://github.com/contentauth/c2pa-rs/pull/2206))

[0.87.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.86.1...c2pa-v0.87.0)

* [**breaking**] Split c2pa-raw-crypto into its own crate ([#2202](https://github.com/contentauth/c2pa-rs/pull/2202))
* Improve ingredientMismatch error messages ([#2225](https://github.com/contentauth/c2pa-rs/pull/2225))

[0.86.1](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.86.0...c2pa-v0.86.1)

* CrJson binding on Reader in C FFI ([#2212](https://github.com/contentauth/c2pa-rs/pull/2212))

[0.86.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.85.2...c2pa-v0.86.0)

* [**breaking**] Remove unused `Error` variant types ([#2195](https://github.com/contentauth/c2pa-rs/pull/2195))
* Harden additional JUMBF parser sites against integer underflow ([#2201](https://github.com/contentauth/c2pa-rs/pull/2201))

</details>

### Added

* *(context)* Add `C2PAContext`, which carries settings into builders and the signers they use ([#119](https://github.com/contentauth/c2pa-swift/pull/119))
* *(builder)* Add embeddable, data-hash and fragmented BMFF signing ([#130](https://github.com/contentauth/c2pa-swift/pull/130))
* [**breaking**] Read and sign through contexts and streams, and add base-path resources, supported MIME types and ingredient archives ([#132](https://github.com/contentauth/c2pa-swift/pull/132))
* *(reader)* Add `Reader.crJSON()`, and create a builder from an archive with a context ([#137](https://github.com/contentauth/c2pa-swift/pull/137))
* *(signer)* Add CAWG identity signing with `Signer.withCawgIdentity` ([#148](https://github.com/contentauth/c2pa-swift/pull/148))
* *(manifest)* Preserve unknown fields and accept the `operatingSystem` alias ([#161](https://github.com/contentauth/c2pa-swift/pull/161))
* *(context)* Add progress and HTTP resolver callbacks ([#162](https://github.com/contentauth/c2pa-swift/pull/162))

### Fixed

* *(manifest)* Encode and decode the `digitalSourceType` and `softwareAgent` action keys in camelCase, as c2pa-rs writes them ([#153](https://github.com/contentauth/c2pa-swift/pull/153))
* Throw instead of truncating a C string array when a copy fails ([#156](https://github.com/contentauth/c2pa-swift/pull/156))

### Other

* *(ci)* Add c2pa-rs stable and release-candidate tracking branches ([#164](https://github.com/contentauth/c2pa-swift/pull/164))
* *(test)* Add the keychain entitlement to the Mac Catalyst test app ([#128](https://github.com/contentauth/c2pa-swift/pull/128))

### Updated dependencies

* [**breaking**] Raise the swift-crypto floor to 4.5.1, swift-certificates to 1.19.4 and swift-asn1 to 1.7.1 ([#154](https://github.com/contentauth/c2pa-swift/pull/154))
* Track c2pa-rs v0.90.0 ([#137](https://github.com/contentauth/c2pa-swift/pull/137))

Releases before 0.0.13 are listed on [GitHub Releases](https://github.com/contentauth/c2pa-swift/releases).
