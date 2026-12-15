# C2PA Signing Server

A local signing server for C2PA content authentication, built with Vapor.

## Features

- Remote signing API for C2PA manifests
- Certificate management
- Secure Enclave integration support (when running on macOS)
- RESTful API endpoints

## Running from Xcode

1. Open the main workspace: `C2PA.xcworkspace`
2. Select the **SigningServer** scheme from the scheme selector
3. Click Run (⌘R) to start the server
4. The server will start on `http://127.0.0.1:8080` by default

## Running from Command Line

```bash
cd signing-server
swift run SigningServer --port 8080 --host 127.0.0.1
```

## Command Line Options

- `--port, -p`: Port to listen on (default: 8080)
- `--host, -h`: Host to bind to (default: 127.0.0.1)
- `--certificate, -c`: Path to certificate file
- `--private-key, -k`: Path to private key file
- `--debug`: Enable debug logging

## API Endpoints

The `c2pa` endpoints need `Authorization: Bearer <SIGNING_SERVER_TOKEN>` when
that variable is set. The others need no credentials.

### GET /health
Answers 200 once the server is up.

### POST /api/v1/certificates/sign
Issues a certificate for a PEM certificate signing request, from the server's
test intermediate CA, and returns the chain.

### GET /api/v1/c2pa/configuration
The configuration a `WebServiceSigner` reads: the algorithm, the signing URL,
the certificate chain, and the time-stamp authority URL, which is this
server's own `/api/v1/timestamp`.

### POST /api/v1/c2pa/sign
Signs the bytes c2pa hands a remote signer.

### POST /api/v1/timestamp
An RFC 3161 time-stamp authority for tests. It takes a DER `TimeStampReq`
with `Content-Type: application/timestamp-query` and returns a DER
`TimeStampResp` as `application/timestamp-reply`.

- A request with a SHA-256, SHA-384 or SHA-512 message imprint, and either no
  policy or the test policy `1.2.3.4.1`, gets a token. The token echoes the
  nonce and includes the certificate chain when the request sets `certReq`.
- Anything else gets a rejection, still with HTTP 200: a body that is not a
  request, another imprint algorithm, a digest of the wrong length, or another
  policy.
- A body of another content type, or of none, gets HTTP 415.

The tokens are signed with a P-256 key whose certificate the server's test
intermediate CA issues at startup, with `id-kp-timeStamping` as its only
extended key usage, marked critical. No trust list includes the test CA, so
c2pa reports a token from this server as `timeStamp.untrusted` when it reads
the manifest, and still reports the time.

## Tests

```bash
make signing-server-test
```

## Development

The server uses:
- **Vapor 4** - Web framework
- **Swift Certificates** - X.509 certificate handling
- **Swift Crypto** - Cryptographic operations
- **C2PA** - Content authentication library

## Environment Variables

- `LOG_LEVEL`: Set to `debug`, `info`, `warning`, or `error`
- `SERVER_PORT`: Override default port
- `SERVER_HOST`: Override default host