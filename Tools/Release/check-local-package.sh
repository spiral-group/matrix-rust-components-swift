#!/bin/bash
# Copyright 2026 the Spiral authors.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Checks a local version, <version>/matrix-rust-components-swift, as `release --local-only` makes it:
# every piece is there, PROVENANCE.json names the version of its folder, and the framework and the Swift
# bindings are the ones recorded at the build (bindings of another build compile, then crash at the first
# SDK call).
#
#   check-local-package.sh <package>            says what it is, or `error: …` and exits 1
#   check-local-package.sh --digest <folder>    prints the checksum the build records for a folder
#
# The tool puts a copy of this file into every version, so an app can check the one it builds from whatever
# branch the components checkout is on.

set -euo pipefail

fail() { echo "error: $*" >&2; exit 1; }

# One checksum for a folder: of its files' checksums and paths, in one order everywhere.
digest() {
    (cd "$1" && find . -type f ! -name .DS_Store -print0 | LC_ALL=C sort -z | xargs -0 /usr/bin/shasum -a 256) \
        | /usr/bin/shasum -a 256 | cut -d' ' -f1
}

if [ $# -eq 2 ] && [ "$1" = --digest ]; then
    digest "$2"
    exit
fi
[ $# -eq 1 ] || fail "usage: $0 <package> | --digest <folder>"

package=$(cd "$1" 2>/dev/null && pwd -P) || fail "there is no SDK package at $1"
[ "$(basename "$package")" = matrix-rust-components-swift ] \
    || fail "$package is not named matrix-rust-components-swift, the name SwiftPM knows the package by"

for piece in Package.swift PROVENANCE.json LICENSE NOTICE Sources/MatrixRustSDK/matrix_sdk_ffi.swift \
    MatrixSDKFFI.xcframework/Info.plist \
    MatrixSDKFFI.xcframework/ios-arm64/libmatrix_sdk_ffi.a \
    MatrixSDKFFI.xcframework/ios-arm64/Headers/MatrixSDKFFI/module.modulemap \
    MatrixSDKFFI.xcframework/ios-arm64-simulator/libmatrix_sdk_ffi.a \
    MatrixSDKFFI.xcframework/ios-arm64-simulator/Headers/MatrixSDKFFI/module.modulemap; do
    [ -s "$package/$piece" ] || fail "$package has no $piece"
done

recorded() {
    /usr/bin/plutil -extract "$1" raw -o - "$package/PROVENANCE.json" 2>/dev/null \
        || fail "$package/PROVENANCE.json has no $1"
}
version=$(recorded packageVersion)
commit=$(recorded sourceCommit)
framework=$(recorded frameworkSHA256)
sources=$(recorded sourcesSHA256)

folder=$(basename "$(dirname "$package")")
[ "$version" = "$folder" ] || fail "$package is $version, not $folder"
[ "$(digest "$package/MatrixSDKFFI.xcframework")" = "$framework" ] \
    || fail "$package/MatrixSDKFFI.xcframework is not the one built for $version"
[ "$(digest "$package/Sources")" = "$sources" ] \
    || fail "$package/Sources are not the ones built for $version"
echo "ok: $version, SDK ${commit:0:9}"
