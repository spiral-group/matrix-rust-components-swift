# Scripts

_Modified by the Spiral authors, 2026: local versions side by side, provenance,
and publishing only to an explicitly named Spiral owner._

## Release

Builds the sibling `matrix-rust-sdk` checkout at the commit it is on and makes
either a local version or a GitHub release of the package.

### A local version

No credential, commit, push or release API call is used:

```sh
swift run release --custom-version 26.12.17-spiral.15 --local-only
```

This adds `build/dist/26.12.17-spiral.15/matrix-rust-components-swift` to the
versions already there: `Package.swift`, the generated `Sources`,
`MatrixSDKFFI.xcframework`, `PROVENANCE.json`, `LICENSE`, `NOTICE` and
`check-local-package.sh`. The package in the root of the checkout is not
touched. An app takes a version by its path:

```yaml
path: ../matrix-rust-components-swift/build/dist/26.12.17-spiral.15/matrix-rust-components-swift
```

The last folder has the same name in every version because SwiftPM takes a path
package's identity from it.

- A version is put together under a hidden name (`.<version>.partial`), checked
  and then renamed, so it is there whole or not at all.
- A version that exists is refused, never overwritten. Build the next number.
- `--dist-directory` puts the version into another checkout's `build/dist`.
- `PROVENANCE.json` names the SDK commit and the checksums of the framework and
  of `Sources`. To check a version against them (the copy inside a version does
  the same, whatever branch this checkout is on):

  ```sh
  Tools/Release/check-local-package.sh build/dist/26.12.17-spiral.15/matrix-rust-components-swift
  ```

- To see what a version changed in the bindings, `diff -r` its `Sources` with
  the other version's.
- **Deleting old versions.** Nothing deletes them; each takes about 180 MB. A
  version is safe to delete by hand (its whole `build/dist/<version>` folder)
  once no app branch still in work and no checkout or slot names it. Ask both
  before deleting:

  ```sh
  git -C ../agent-x-ios grep -h 'build/dist/' $(git -C ../agent-x-ios for-each-ref --format='%(refname)' refs/heads) -- project.yml | sort | uniq -c
  grep -H 'build/dist/' ../agent-x-ios*/project.yml
  ```

  `git clean -x` here deletes every version: don't run it.

### A GitHub release

A publishing run fills the package in the root of the checkout: it regenerates
`Sources`, writes `Package.swift` and `PROVENANCE.json` (with the zip's
checksum), commits and pushes them, and uploads the zip.

Publishing is deliberately fail-closed. It requires an explicit Spiral GitHub
owner, asset URL and a matching `origin`; the tool never pushes to `upstream`:

```sh
swift run release \
  --custom-version 26.07.28-spiral.1 \
  --github-owner <spiral-owner> \
  --release-base-url https://github.com/<spiral-owner>/matrix-rust-components-swift/releases/download
```

For all options: `swift run release --help`. The file steps of a local version
have tests that need neither Rust nor a network: `swift test`.

## Requirements

To make the release you will need the following installed:
1. cargo + rustup https://www.rust-lang.org/tools/install
2. `matrix-rust-sdk` cloned next to this repository.
3. Checkout the exact SDK branch/commit to build.
4. Install the Apple targets and dependencies listed in the [Apple platforms readme](https://github.com/matrix-org/matrix-rust-sdk/blob/main/bindings/apple/README.md).
5. Publishing only: configure `api.github.com` in `~/.netrc` and a matching
   Spiral `origin` remote. Local-only builds require neither.
