# Changelog

A trimmed copy of contentauth/c2pa-rs's CHANGELOG.md, for the tests of
c2pa-rs-changes.sh. Sections are out of version order on purpose, as
backport releases make the real file.

## [Unreleased]

## [0.92.2](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.92.1...c2pa-v0.92.2)
_16 November 2026_

### Fixed

* Allowed list only goes to trust kind supporting it (C2PA 2.5 13.4.3) (backport #3091) ([#3094](https://github.com/contentauth/c2pa-rs/pull/3094))
* If collection hash has no URIs, report malformed error ([#3092](https://github.com/contentauth/c2pa-rs/pull/3092))

## [0.92.1](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.92.0...c2pa-v0.92.1)
_13 November 2026_

### Fixed

* Apply a default timeout to SDK HTTP requests ([#3082](https://github.com/contentauth/c2pa-rs/pull/3082))
* Document the request timeouts in the [timeout guide](docs/timeouts.md) ([#3083](https://github.com/contentauth/c2pa-rs/pull/3083))

## [0.92.0-rc.1](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.11...c2pa-rc-v0.92.0-rc.1)
_01 November 2026_

### Added

* Only in the release candidate ([#3100](https://github.com/contentauth/c2pa-rs/pull/3100))

## [0.92.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.11...c2pa-v0.92.0)
_11 November 2026_

### Breaking changes

* **Settings and trust configuration must be passed explicitly** ([#2751](https://github.com/contentauth/c2pa-rs/pull/2751)) — replace `Settings::from_file` with a context.
* **Embeddable-signing APIs replaced** ([#2751](https://github.com/contentauth/c2pa-rs/pull/2751)) — replace `Builder::data_hashed_placeholder`.

### Added

* Staple OCSP responses for the signing certificate chain ([#2954](https://github.com/contentauth/c2pa-rs/pull/2954))
* Add cawg.metadata label and test. ([#3213](https://github.com/contentauth/c2pa-rs/pull/3213))
* Read trust 1.1 lists from settings ([#3214](https://github.com/contentauth/c2pa-rs/pull/3214))

### Documented

* Note that missing and non-UTF8 Organization both become None ([#2665](https://github.com/contentauth/c2pa-rs/pull/2665))

### Fixed

* *(c2pa_c_ffi)* Validate callback signature length ([#2758](https://github.com/contentauth/c2pa-rs/pull/2758))
* Rust 1.99 Clippy warning (backport #2749) ([#3201](https://github.com/contentauth/c2pa-rs/pull/3201))
* NOOP PR for release-plz trigger ([#3202](https://github.com/contentauth/c2pa-rs/pull/3202))
* Remove dbg! call used for testing ([#3203](https://github.com/contentauth/c2pa-rs/pull/3203))
* Pin Emscripten to the last-green Rust nightly ([#3204](https://github.com/contentauth/c2pa-rs/pull/3204))
* Mock connected identities DID on Wasm32 ([#3205](https://github.com/contentauth/c2pa-rs/pull/3205))
* Preserve C header output with Cargo 1.100 ([#3206](https://github.com/contentauth/c2pa-rs/pull/3206))
* Refactor is_zero implementation ([#3207](https://github.com/contentauth/c2pa-rs/pull/3207))
* Do not log::error! validation error when hashed URI is dangling, instead log::debug! ([#3208](https://github.com/contentauth/c2pa-rs/pull/3208))
* Repair broken intra-doc link in Settings doc comment ([#3209](https://github.com/contentauth/c2pa-rs/pull/3209))
* *(sdk)* Use time-stamp genTime as attested time ([#3210](https://github.com/contentauth/c2pa-rs/pull/3210))
* *(sdk)* Send signer TSA headers with timestamp assertion requests ([#3211](https://github.com/contentauth/c2pa-rs/pull/3211))
* [**breaking**] Drop the test-only signer from the public API ([#3212](https://github.com/contentauth/c2pa-rs/pull/3212))

### Other

* [**breaking**] Remove the legacy trust path ([#2702](https://github.com/contentauth/c2pa-rs/pull/2702))
* Fix miri errors in tests ([#3013](https://github.com/contentauth/c2pa-rs/pull/3013))

### Deprecated

* Signing C2PA v1 claims is deprecated and will be removed in a release
  scheduled for mid-January 2027. Omit `claim_version` to sign v2 claims. ([#2990](https://github.com/contentauth/c2pa-rs/pull/2990))

## [0.91.9](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.8...c2pa-v0.91.9)
_05 November 2026_

### Documented

* Only documentation here ([#2950](https://github.com/contentauth/c2pa-rs/pull/2950))

### Other

* And only other changes ([#2951](https://github.com/contentauth/c2pa-rs/pull/2951))

## [0.91.8](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.7...c2pa-v0.91.8)
_02 November 2026_

### Fixed

* *(c2pa_c_ffi)* Validate callback signature length (backport #2758) ([#2947](https://github.com/contentauth/c2pa-rs/pull/2947))

## [0.91.7](https://github.com/contentauth/c2pa-rs/compare/c2pa-v0.91.6...c2pa-v0.91.7)
_25 October 2026_

### Fixed

* Already released with the previous pin ([#2900](https://github.com/contentauth/c2pa-rs/pull/2900))
