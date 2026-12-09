# Changelog

A trimmed copy of contentauth/c2pa-rs's c2pa_c_ffi/CHANGELOG.md, for the
tests of c2pa-rs-changes.sh.

## [Unreleased]

## [0.92.2](https://github.com/contentauth/c2pa-rs/compare/c2pa-c-ffi-v0.92.1...c2pa-c-ffi-v0.92.2)

## [0.92.0](https://github.com/contentauth/c2pa-rs/compare/c2pa-c-ffi-v0.91.11...c2pa-c-ffi-v0.92.0)
_11 November 2026_

### Breaking changes

* **C functions deprecated in 0.91 are removed** ([#2751](https://github.com/contentauth/c2pa-rs/pull/2751)) — use the context-based calls.

> [!NOTE]
> Callers of the removed functions must move to contexts.

### Added

* Expose a dedicated (C FFI) API to set a label on the Builder ([#2781](https://github.com/contentauth/c2pa-rs/pull/2781))
* Staple OCSP responses for the signing certificate chain ([#2954](https://github.com/contentauth/c2pa-rs/pull/2954))

### Fixed

* Use scrambled opaque IDs instead of real addresses for c_ffi handles ([#2559](https://github.com/contentauth/c2pa-rs/pull/2559))
* Header comments match the [C API guide](docs/usage.md) ([#2560](https://github.com/contentauth/c2pa-rs/pull/2560))

## [0.91.10](https://github.com/contentauth/c2pa-rs/compare/c2pa-c-ffi-v0.91.9...c2pa-c-ffi-v0.91.10)
_08 November 2026_

### Added

* Only in the C API changelog ([#2960](https://github.com/contentauth/c2pa-rs/pull/2960))
