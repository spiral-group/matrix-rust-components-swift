// Copyright 2026 the Spiral authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import CommandLineTools
import Foundation

/// A version of the package for local development: `<dist>/<version>/matrix-rust-components-swift`, whole and
/// beside the other versions, so an app's checkout names the one it builds from by path and a new version
/// changes nothing under it. SwiftPM takes a path package's identity from the last folder, so that name is fixed.
struct LocalPackage {
    enum Error: LocalizedError, Equatable {
        case invalidVersion(String)
        case exists(String)
        case manifestHasNoLine(String)
        case noDigest(String)

        var errorDescription: String? {
            switch self {
            case .invalidVersion(let version): "'\(version)' can't name a folder: use letters, digits, dots and dashes."
            case .exists(let path): "\(path) exists, and a version is never overwritten: build another one."
            case .manifestHasNoLine(let line): "Package.swift has no line starting with '\(line)'."
            case .noDigest(let path): "Couldn't take the checksum of \(path)."
            }
        }
    }

    static let packageName = "matrix-rust-components-swift"
    static let checkName = "check-local-package.sh"

    let version: String
    /// The checkout whose Package.swift, LICENSE, NOTICE and check go into the version. Only read.
    let packageDirectory: URL
    /// The folder that holds the versions.
    let distDirectory: URL

    var versionDirectory: URL { distDirectory.appending(component: version, directoryHint: .isDirectory) }
    var directory: URL { versionDirectory.appending(component: Self.packageName, directoryHint: .isDirectory) }
    /// Where a version is put together. A leftover is an interrupted run's, and the next run of the version removes it.
    var partialDirectory: URL { distDirectory.appending(component: ".\(version).partial", directoryHint: .isDirectory) }

    func validate() throws {
        guard version.wholeMatch(of: #/[0-9A-Za-z][0-9A-Za-z.\-]*/#) != nil else { throw Error.invalidVersion(version) }
        guard !FileManager.default.fileExists(atPath: versionDirectory.filePath) else { throw Error.exists(versionDirectory.filePath) }
    }

    /// Puts the version together under a hidden name, checks it and renames it into place, so it appears whole or not at all.
    func install(framework: URL, swiftSources: URL, provenance: BuildProvenance) throws {
        try validate()

        let files = FileManager.default
        try ignoreBuildDirectory()
        try? files.removeItem(at: partialDirectory)
        do {
            // The check compares a version with its folder's name, so the folder is made inside the hidden one.
            let staged = partialDirectory.appending(components: version, Self.packageName, directoryHint: .isDirectory)
            let sources = staged.appending(component: "Sources", directoryHint: .isDirectory)
            let stagedFramework = staged.appending(component: framework.lastPathComponent, directoryHint: .isDirectory)
            try files.createDirectory(at: sources, withIntermediateDirectories: true)
            try clone(framework, to: stagedFramework)
            try clone(swiftSources, to: sources.appending(component: "MatrixRustSDK"))
            for file in ["LICENSE", "NOTICE"] {
                try clone(packageDirectory.appending(component: file), to: staged.appending(component: file))
            }
            let check = staged.appending(component: Self.checkName)
            try clone(packageDirectory.appending(components: "Tools", "Release", Self.checkName), to: check)
            try localManifest().write(to: staged.appending(component: "Package.swift"), atomically: true, encoding: .utf8)

            var provenance = provenance
            provenance.frameworkSHA256 = try digest(of: stagedFramework, with: check)
            provenance.sourcesSHA256 = try digest(of: sources, with: check)
            try provenance.write(to: staged)
            try Zsh.run(command: "'\(check.filePath)' '\(staged.filePath)'")

            // rename(2) fails when the version has appeared meanwhile: it never replaces a folder with files in it.
            try files.moveItem(at: partialDirectory.appending(component: version), to: versionDirectory)
        } catch {
            try? files.removeItem(at: partialDirectory)
            throw error
        }
        try? files.removeItem(at: partialDirectory)
    }

    /// The checkout's manifest with this version and no checksum. Beside its framework it needs neither. Should the
    /// framework go missing, SwiftPM asks for the release of this version, not of the older one the checkout names.
    func localManifest() throws -> String {
        var lines = try String(contentsOf: packageDirectory.appending(component: "Package.swift"), encoding: .utf8)
            .components(separatedBy: "\n")
        for (start, value) in [("let version = ", version), ("let checksum = ", "")] {
            guard let index = lines.firstIndex(where: { $0.hasPrefix(start) }) else { throw Error.manifestHasNoLine(start) }
            lines[index] = "\(start)\"\(value)\""
        }
        return lines.joined(separator: "\n")
    }

    /// Git ignores the versions whatever branch the checkout is on: older ones have no `/build/` in .gitignore.
    private func ignoreBuildDirectory() throws {
        try FileManager.default.createDirectory(at: distDirectory, withIntermediateDirectories: true)
        let ignore = distDirectory.appending(component: ".gitignore")
        guard !FileManager.default.fileExists(atPath: ignore.filePath) else { return }
        try "*\n".write(to: ignore, atomically: true, encoding: .utf8)
    }

    /// A copy that shares its blocks with the original where the disk can (APFS).
    private func clone(_ source: URL, to destination: URL) throws {
        // Without the slash a folder ends in: cp -R would copy its contents instead.
        let paths = [source, destination].map(\.filePath).map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
        try Zsh.run(command: "cp -cR '\(paths[0])' '\(paths[1])'")
    }

    private func digest(of folder: URL, with check: URL) throws -> String {
        guard let digest = try Zsh.run(command: "'\(check.filePath)' --digest '\(folder.filePath)'")?.trimmingCharacters(in: .whitespacesAndNewlines),
              digest.count == 64
        else { throw Error.noDigest(folder.filePath) }
        return digest
    }
}

extension URL {
    /// `path()` alone percent-encodes, and a shell or FileManager needs the path as it is.
    var filePath: String { path(percentEncoded: false) }
}

struct BuildProvenance: Codable, Equatable {
    let packageVersion: String
    let sourceCommit: String
    let sourceBranch: String
    let sourceUpstreamURL: String?
    /// The release's zip; a local version has none.
    var artifactName: String?
    var artifactSHA256: String?
    /// What a local version is checked against (check-local-package.sh).
    var frameworkSHA256: String?
    var sourcesSHA256: String?

    func write(to packageDirectory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: packageDirectory.appending(component: "PROVENANCE.json"), options: .atomic)
    }
}
