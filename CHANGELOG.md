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

## [0.1.0](https://github.com/contentauth/c2pa-swift/compare/v0.0.16...v0.1.0)
_12 November 2026_

Pins [c2pa-rs v0.92.0](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.92.0).

### Upgrading

* Building now needs Swift 6.3 and Xcode 26.4 or later. The deployment targets are unchanged: iOS 16 and macOS 14.
* c2pa-rs 0.92 removed the C calls behind several Swift APIs, so they are gone:
  * `Builder.dataHashedPlaceholder(reservedSize:format:)` and `Builder.signDataHashedEmbeddable(signer:dataHash:format:asset:)`. Use `placeholder(format:)`, `setDataHashExclusions(_:)`, `updateHashFromStream(format:stream:)`, then `signEmbeddable(format:)`, with the signer set on the builder's `C2PAContext`.
  * `Builder.formatEmbeddable(_:format:)`. Use `composeManifest(_:format:)` on a builder, or the static `Builder.composeManifest(_:format:context:)` when you hold manifest bytes and no builder.
  * `Signer(settingsJSON:)`, `Signer(settingsTOML:)`, `Signer.loadSettings(_:format:)`, `Signer.SettingsFormat` and `C2PASettings.createSigner()`. A signer configured in settings now lives on the context: create a `C2PAContext` from the settings, create the builder from it with `Builder(context:manifestJSON:)`, and sign with `sign(format:source:destination:)`. A builder created without a context gets a default one, which has no signer.
* The closure passed to `Signer(algorithm:certificateChainPEM:tsa:sign:)` must be `@Sendable`.
* A `Signer` passed to `C2PAContext(signer:)` belongs to the context from then on; using it anywhere else throws. A signer passed in replaces any signer the settings configure, including `cawg_x509_signer`. Use `Signer.withCawgIdentity` for a signer that should add a `cawg.identity` assertion.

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

Pins [c2pa-rs v0.91.7](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.91.7).

### Updated dependencies

* Track c2pa-rs v0.91.7 ([#187](https://github.com/contentauth/c2pa-swift/pull/187))

## [0.0.15](https://github.com/contentauth/c2pa-swift/compare/v0.0.14...v0.0.15)
_18 October 2026_

Pins [c2pa-rs v0.91.3](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.91.3).

### Fixed

* *(build)* Patch the opaque `C2paStream` declaration in the C2PAC header so Swift can name it ([#181](https://github.com/contentauth/c2pa-swift/pull/181))

### Updated dependencies

* Track c2pa-rs v0.91.3 ([#184](https://github.com/contentauth/c2pa-swift/pull/184))

## [0.0.14](https://github.com/contentauth/c2pa-swift/compare/v0.0.13...v0.0.14)
_07 October 2026_

Pins [c2pa-rs v0.91.2](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.91.2).

### Upgrading

* From c2pa-rs 0.91, signing verifies the manifest it has just signed and fails if the first action is not `c2pa.created` (a new asset, with a `digitalSourceType`) or `c2pa.opened` (derived from a parent ingredient). Declare that action in the manifest's `c2pa.actions` assertion, or call `Builder.setIntent(_:)` and let the builder add it.

### Other

* *(ci)* Address review feedback on the c2pa-rs tracker workflows ([#169](https://github.com/contentauth/c2pa-swift/pull/169))
* *(test)* Give the test manifests a `c2pa.created` first action ([#176](https://github.com/contentauth/c2pa-swift/pull/176))

### Updated dependencies

* Track c2pa-rs v0.90.22 ([#168](https://github.com/contentauth/c2pa-swift/pull/168))
* [**breaking**] Track c2pa-rs v0.91.2 ([#178](https://github.com/contentauth/c2pa-swift/pull/178))

## [0.0.13](https://github.com/contentauth/c2pa-swift/compare/v0.0.12...v0.0.13)
_08 September 2026_

Pins [c2pa-rs v0.90.0](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.90.0).

### Upgrading

* `C2PA.readFile(at:dataDir:)` and `C2PA.signFile(source:destination:manifestJSON:signerInfo:dataDir:)` lose their `dataDir` parameter. Drop the argument; to extract a resource, use `Reader.resource(uri:to:)`.
* `C2PA.readIngredient(at:dataDir:)` is removed. Add an ingredient from its file with `Builder.addIngredient(json:format:from:)`, or from an ingredient archive with `Builder.addIngredient(fromArchive:)`.
* Settings no longer apply to the whole process. Creating a `C2PASettings` used to load it for every later reader and signer; now it applies only where it is used. Pass it to a `C2PAContext` and create readers and builders from that context, or the default settings apply, including for trust and verification.
* `C2PAError.ingredientDataNotFound` is removed, so a `case .ingredientDataNotFound` no longer compiles.
* `C2PA.readFile(at:)` and `C2PA.signFile` take the format from the file extension and throw for an extension with no known MIME type.
* The swift-crypto floor moves to 4.5.1, from 3.0.0 with a `< 4.0.0` cap, which picks up the fix for CVE-2026-43823. A package that pins swift-crypto 3.x must move to 4.x.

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
