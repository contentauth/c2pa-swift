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

/// Every suite of the server's tests, one at a time. The endpoint suite sets
/// the server's environment variables, and `setenv` must not run while another
/// thread reads the environment, which suites running alongside it would.
@Suite(.serialized) enum ServerTests {}
