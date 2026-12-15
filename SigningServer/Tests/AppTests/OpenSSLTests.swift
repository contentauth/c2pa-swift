// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.

import Testing

extension ServerTests {

    /// Which openssl the interoperability test may verify tokens with.
    struct OpenSSLTests {

        @Test(arguments: [
            ("OpenSSL 3.0.13 30 Jan 2024", true),
            ("OpenSSL 1.1.1w  11 Sep 2023", true),
            ("LibreSSL 3.6.0", true),
            ("LibreSSL 4.0.0", true),
            // macOS ships this one as /usr/bin/openssl. It checks only the
            // first signing-certificate attribute, which the tokens do not carry.
            ("LibreSSL 3.3.6", false),
            ("LibreSSL 2.8.3", false),
            ("", false)
        ])
        func verifiesTheSecondSigningCertificateAttribute(version: String, supported: Bool) {
            #expect(OpenSSL.verifiesSigningCertificateV2(version: version) == supported)
        }

        @Test func choosesTheFirstOpenSSLThatCanVerify() {
            let versions = ["/usr/bin/openssl": "LibreSSL 3.3.6", "/opt/homebrew/bin/openssl": "OpenSSL 3.5.0 8 Apr 2025"]
            let chosen = OpenSSL.verifier(among: ["/missing/openssl", "/usr/bin/openssl", "/opt/homebrew/bin/openssl"]) {
                versions[$0]
            }
            #expect(chosen == "/opt/homebrew/bin/openssl")
        }

        @Test func choosesNoneWhenNoneCanVerify() {
            #expect(OpenSSL.verifier(among: ["/usr/bin/openssl"]) { _ in "LibreSSL 3.3.6" } == nil)
        }
    }
}
