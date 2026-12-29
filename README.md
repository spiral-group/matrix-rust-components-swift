<!-- Modified by the Spiral authors, 2026: what this fork is and where to ask. -->

# Spiral's fork

This is the Swift package that brings [Spiral's Matrix Rust SDK](https://github.com/spiral-group/matrix-rust-sdk) into [Spiral for iPhone](https://github.com/spiral-group/ios): a fork of [element-hq/matrix-rust-components-swift](https://github.com/element-hq/matrix-rust-components-swift) under the same licence, Apache-2.0.

The Swift files and the framework of each release are generated; `PROVENANCE.json` names the exact commit they were built from.

NOTICE lists what was changed. Questions, source requests and security reports: support@spiral.md. Please don't take problems of this fork to Element.

The upstream text follows.

# Element's build of the Matrix Rust SDK for Swift

This repository provides a cutdown Swift Package for distributing releases of the [Matrix Rust SDK](https://github.com/matrix-org/matrix-rust-sdk) for use by Element. It only supports iOS and the iOS simulator. The official components provide documentation and support more Apple platforms. These can be found here: https://github.com/matrix-org/matrix-rust-components-swift/

Note: The versioning used for this package does not correspond in any way with the official package.

## Spiral's versions

_Added by the Spiral authors, 2026._

This package is there twice:

- **The package in the root** (`Package.swift`, `Sources`, `PROVENANCE.json`) is the published one. Only a publishing run of the release tool fills it, and its GitHub release carries the framework. A Spiral app's release branch takes it by URL and exact version.
- **Local versions** are for development, side by side in `build/dist/<version>/matrix-rust-components-swift`, each a whole package with its own framework. Git ignores them. A branch of the app names the one it builds from by path, so a new version changes nothing for the others. See the [release tool](Tools/Release/README.md#a-local-version).

## Releasing

Whenever a new release of the underlying components is available, we need to tag a new release in this repo to make them available to Swift components. This is done with the [release script](Tools/Release/README.md) found in the Tools directory.
