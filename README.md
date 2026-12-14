# C2PA Swift

[![Tests](https://github.com/contentauth/c2pa-swift/actions/workflows/test.yml/badge.svg)](https://github.com/contentauth/c2pa-swift/actions/workflows/test.yml)

This project provides Apple platform bindings to the [Content Authenticity Initiative SDK](https://opensource.contentauthenticity.org/docs/). It wraps [c2pa-rs Rust library](https://github.com/contentauth/c2pa-rs) using its C API bindings.

## Overview

C2PA Swift offers:

- iOS and macOS support via Swift Package/XCFramework
- Native Swift APIs for reading, verifying, and signing content with C2PA manifests
- Stream-based APIs for flexible data handling
- Builder APIs for creating custom manifests
- Comprehensive test suite with example application
- Hardware-backed signing with Secure Enclave (iOS devices, Apple Silicon Macs)

For information on contributing to the project, see [Project contributions](https://github.com/contentauth/c2pa-swift/tree/main/docs/project-contributions.md).

## API documentation

The [API documentation](https://contentauth.github.io/c2pa-swift/) is generated
with DocC from selected published releases. Use the version selector in the
navigation bar to switch releases. For information on building the docs, see [Contributing to the project](https://github.com/contentauth/c2pa-swift/blob/main/docs/project-contributions.md).

## Repository structure

```
c2pa-swift/
├── Library/              # Swift Package containing the C2PA library
│   ├── Sources/         # Library source code
│   │   └── C2PA/       # Main library implementation
│   ├── Frameworks/     # Pre-built XCFramework
│   │   └── C2PAC.xcframework/
│   ├── Tests/          # Swift Testing suites (C2PATests) and their fixtures
│   └── TestHost/       # Minimal app that hosts the tests on a device
├── ExampleApp/         # Sample iOS app for implementation reference
├── SigningServer/      # Local test server for signing operations
├── C2PA.xcworkspace/   # Xcode workspace tying everything together
└── Makefile           # Build automation (wraps xcodebuild/swift commands)
```

## Requirements

### Runtime

- iOS 16.0+ / macOS 14.0+

### Development

- Xcode 26.4+
- Swift 6.3+
- Xcode Command Line Tools
- Make

## Supported platforms

| Platform | Status | Notes |
|----------|--------|-------|
| iOS 16.0+ | Supported | Full support including Secure Enclave signing |
| macOS 14.0+ | Supported | Full support; Secure Enclave on Apple Silicon only |
| Mac Catalyst 16.0+ | Supported | iOS-style API surface; Secure Enclave on Apple Silicon only |

## Quick start

### Building the library

```bash
# Build the multi-platform XCFramework (iOS device + simulator + macOS)
make library

# Run all tests
make test

# Run library tests only (iOS)
make test-library

# Run library tests on macOS
make test-library-macos

# Run library tests on a connected iPhone (Secure Enclave and keychain suites run there)
make test-device DEVICE_ID=<device id from `xcrun xctrace list devices`>

# Generate test coverage
make coverage
```

The tests run inside `TestHost`, a minimal app in `Library.xcodeproj` that gives
them a keychain entitlement. On a simulator or macOS the Secure Enclave suites
are skipped with a stated reason; on a physical device they always run, and so
do the keychain and signing-server suites. A simulator build keeps its ad-hoc
signature, so the keychain suites run there too; `make` builds the macOS tests
unsigned, which skips them. Tests that sign through the public DigiCert
timestamp authority are skipped when it does not answer.

To run on a phone from Xcode instead of `make test-device`, start the signing
server on the LAN first, then run the Library scheme's tests against the phone:

```bash
make device-setup              # sets this Mac's .local URL in Configurations/Local.xcconfig
make signing-server-start-lan  # binds the server to this Mac's LAN address
```

The first run on a phone asks for local network access, and macOS may ask
whether SigningServer may accept incoming connections; allow both.

### Building against a local c2pa-rs checkout

By default the C2PAC framework build phase downloads prebuilt archives for the
c2pa-rs release pinned by `C2PA_VERSION` in `Configurations/Base.xcconfig`. To
build against an unreleased c2pa-rs instead, build the seven Apple archives
from a checkout and point the build at them:

```bash
# Uses upstream's own `make release TARGET=<triple>`; needs rustup and Xcode
.github/scripts/build-c2pa-archives.sh ~/src/c2pa-rs /tmp/c2pa-archives

make clean
make test-library C2PA_ARCHIVE_DIR=/tmp/c2pa-archives
```

`C2PA_ARCHIVE_DIR` works with `make library`, `make test-library` and
`make test-library-macos`. Run `make clean` when switching between directories
or back to release mode; Xcode does not notice when only the archive contents
change. This is also how the `track/c2pa-rs-main` branch is built in CI.

### Keeping the models in step with c2pa-rs

The settings and manifest types are hand-written counterparts of the JSON
schemas c2pa-rs exports. c2pa-rs ignores keys it does not know, so a model that
falls behind loses values without an error. Two test suites,
`SettingsSchemaConformanceTests` and `ManifestSchemaConformanceTests`, check
every model against a copy of those schemas in `Library/Tests/Resources`.

After changing `C2PA_VERSION`, regenerate the copy and run the tests:

```bash
# Needs git, python3 and the Rust toolchain c2pa-rs asks for
make update-schemas

make test-library
```

A failure names the schema definition and the key, value or enumeration case
that no longer matches. A definition or key that is deliberately left without a
Swift counterpart is listed in the suite with the reason.

A scheduled workflow, `check-schema-changes.yml`, compares that copy with the
schemas of the latest stable c2pa-rs release. While they differ it keeps one
issue labelled `schema-change` open, listing what changed, and closes it once
they match again. It goes by the release stamped in the copy, so changing
`C2PA_VERSION` alone does not close the issue; regenerating the copy does.

### Strict memory safety

The library is built with Swift's strict memory safety checking, so every use
of an unsafe construct in `Library/Sources` is acknowledged in the source:

- An expression that uses one is marked `unsafe`. That includes every call
  into the C API, since those take and return raw pointers.
- The classes that own a native handle (`Reader`, `Builder`, `Stream`,
  `Signer`, `C2PAContext` and `C2PASettings`) are marked `@safe`. Each stores a
  raw pointer and keeps it valid for its own lifetime, so code that uses them
  needs no marker.

The two ways of building the library check this differently:

| Build | Setting | An unmarked unsafe use |
|-------|---------|------------------------|
| Xcode project (the `make` targets, CI) | `-strict-memory-safety -Werror StrictMemorySafety` | fails the build |
| Swift package (`swift build`, apps that depend on the package) | `.strictMemorySafety()` | is a warning |

A change that builds with `swift build` can therefore still fail in CI. Build
with `make library` or `make test-library` before opening a pull request.

From Swift 6.4, the compiler no longer counts a call that hands a pointer to a
closure, such as `withCString`, `withUnsafeBytes` or `withUnsafeBufferPointer`,
as unsafe in itself, and reports the marker in front of it:

```
warning: no unsafe operations occur within 'unsafe' expression
```

Leave those markers in place. Swift 6.3, the oldest toolchain the package
supports, requires them, and the warning is not one the Xcode build treats as
an error.

### Running applications

```bash
# Run the example app in iOS Simulator
make run-example-app

# Build entire workspace
make workspace-build
```

### Working with the signing server

```bash
# Start the local signing server
make signing-server-start

# Check server status
make signing-server-status

# Stop the server
make signing-server-stop

# Run tests with signing server
make tests-with-server
```

## Installation

### Swift package manager

You can add C2PA Swift as a Swift Package Manager dependency:

```swift
dependencies: [
    .package(url: "https://github.com/contentauth/c2pa-swift.git", from: "0.0.1")
]
```

In your target, add the dependency:

```swift
targets: [
    .target(
        name: "YourTarget",
        dependencies: [.product(name: "C2PA", package: "c2pa-swift")]
    )
]
```

### Local development

For local development without using a released version:

1. Clone the repository
2. Open `C2PA.xcworkspace` in Xcode
3. Build using the workspace schemes or use the Makefile commands

## Usage

### Basic file operations

```swift
import C2PA

// Read C2PA data from a file
do {
    let manifestJSON = try C2PA.readFile(at: imageURL)
    print("C2PA manifest: \(manifestJSON)")
} catch {
    print("Error reading C2PA data: \(error)")
}

// Sign a file with C2PA data
let signerInfo = SignerInfo(
    algorithm: .es256,
    certificatePEM: certificatePEM,
    privateKeyPEM: privateKeyPEM,
    tsaURL: nil
)

// The first action must be c2pa.created (new asset) or c2pa.opened (derived
// from a parent ingredient); the signed manifest is verified and rejected otherwise.
let manifestJSON = """
{
    "claim_generator": "MyApp/1.0",
    "title": "Signed Image",
    "format": "image/jpeg",
    "assertions": [
        {
            "label": "c2pa.actions",
            "data": {
                "actions": [
                    {
                        "action": "c2pa.created",
                        "digitalSourceType": "http://cv.iptc.org/newscodes/digitalsourcetype/digitalCapture"
                    }
                ]
            }
        }
    ]
}
"""

try C2PA.signFile(
    source: inputURL,
    destination: outputURL,
    manifestJSON: manifestJSON,
    signerInfo: signerInfo
)
```

### Stream-based APIs

```swift
// Create stream from data
let imageData = try Data(contentsOf: imageURL)
let stream = try Stream(data: imageData)

// Read with Reader API
let reader = try Reader(format: "image/jpeg", stream: stream)
let manifestJSON = try reader.json()

// Sign with Builder API
let builder = try Builder(manifestJSON: manifestJSON)
let signer = try Signer(info: signerInfo)

let sourceStream = try Stream(data: imageData)
let destStream = try Stream(writeTo: outputURL)

let manifestData = try builder.sign(
    format: "image/jpeg",
    source: sourceStream,
    destination: destStream,
    signer: signer
)
```

Foundation declares a `Stream` too. Calls such as `Stream(data:)` resolve on their
own, but where the type itself is written, as in `let stream: Stream`, the compiler
reports the name as ambiguous. Write `C2PA::Stream` there. `C2PA.Stream` does not
work, because the module also contains a type named `C2PA`.

## Makefile targets

The project includes a comprehensive Makefile with various targets:

- `library` - Build multi-platform XCFramework (iOS device + simulator + macOS)
- `use-dev-package` / `use-release-package` - Toggle Package.swift between local-path and URL-based binary target
- `test` - Run all tests (alias for test-library)
- `test-library` - Run library unit tests only (iOS)
- `test-library-macos` - Run library unit tests on macOS
- `test-device` - Run library tests on a connected device (`DEVICE_ID=<id>`)
- `coverage` - Generate test coverage report
- `workspace-build` - Build entire workspace
- `run-example-app` - Run example app in simulator
- `signing-server-start` - Start signing server
- `signing-server-stop` - Stop signing server
- `signing-server-status` - Check server status
- `tests-with-server` - Run tests with signing server
- `clean` - Clean build artifacts
- `lint` - Run SwiftLint on the codebase
- `help` - Show all available targets

## Test signing server

For testing certificate enrollment and C2PA signing, a Swift-based signing server is included:

```bash
# Start the test server
make signing-server-start
```

The server runs on `http://localhost:8080` and provides:

- **Certificate Authority**: Signs Certificate Signing Requests (CSRs) for testing
- **C2PA Signing**: Server-side C2PA manifest signing
- **Bearer Token Authentication**: For development/testing only

### Key Endpoints

- `GET /health` - Health check
- `POST /api/v1/certificates/sign` - Sign a CSR
- `POST /api/v1/c2pa/sign` - Sign image with C2PA manifest

**Warning**: This server is intended for development and testing only. For production use, implement proper authentication and security measures.

## License

This project is licensed under the Apache License, Version 2.0 and MIT License. See the [LICENSE-APACHE](https://github.com/contentauth/c2pa-swift/blob/main/LICENSE-APACHE) and [LICENSE-MIT](https://github.com/contentauth/c2pa-swift/blob/main/LICENSE-MIT) files for details.
