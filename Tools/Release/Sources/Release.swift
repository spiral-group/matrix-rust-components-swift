// Modified by the Spiral authors, 2026: local-only builds, side by side by version
// (LocalPackage.swift), PROVENANCE.json, and publishing only to an explicitly named
// Spiral owner.

import ArgumentParser
import CommandLineTools
import Foundation

@main
struct Release: AsyncParsableCommand {
    @Option(help: "An optional build number that will be appended to the generated version (e.g. 25.12.31-123). This option is ignored when a custom version is specified.")
    var buildNumber: Int? = nil

    @Option(help: "A custom version to use instead of generating a calendar version. This option takes precedence over --build-number.")
    var customVersion: String? = nil

    var version: String {
        customVersion ?? Date.now.calendarVersion(buildNumber: buildNumber)
    }

    @Flag(help: "Builds a version for local development, <dist>/<version>/matrix-rust-components-swift, beside the ones already there. Pushes nothing and leaves this checkout's package as it is.")
    var localOnly = false

    @Option(help: "The folder --local-only puts versions in. Defaults to build/dist of this checkout.", completion: .directory)
    var distDirectory: String?

    @Option(help: "The GitHub owner of both Spiral forks. Required unless --local-only is used.")
    var githubOwner: String?

    @Option(help: "The release asset base URL written to Package.swift. Required unless --local-only is used.")
    var releaseBaseURL: String?

    @Flag(help: "Skips building the framework and uses the one already in the build directory.")
    var skipBuild = false

    var packageDirectory = URL(fileURLWithPath: #file)
        .deletingLastPathComponent() // Release.swift
        .deletingLastPathComponent() // Sources
        .deletingLastPathComponent() // Release
        .deletingLastPathComponent() // Tools
    var buildDirectory: URL {
        packageDirectory
            .deletingLastPathComponent() // matrix-rust-components-swift
            .appending(component: "matrix-rust-sdk")
    }

    var sourceRepo: Repository {
        Repository(owner: githubOwner ?? "spiral-local", name: "matrix-rust-sdk")
    }

    var packageRepo: Repository {
        Repository(owner: githubOwner ?? "spiral-local", name: "matrix-rust-components-swift")
    }

    mutating func validate() throws {
        guard !localOnly else { return }

        guard distDirectory == nil else {
            throw ValidationError("--dist-directory is for --local-only.")
        }
        guard githubOwner?.isEmpty == false else {
            throw ValidationError("--github-owner is required for publishing.")
        }
        guard releaseBaseURL?.isEmpty == false else {
            throw ValidationError("--release-base-url is required for publishing.")
        }
    }

    mutating func run() async throws {
        guard !localOnly else {
            try buildLocalPackage()
            return
        }

        let apiToken = try githubAPIToken()
        let package = Package(repository: packageRepo, directory: packageDirectory, apiToken: apiToken)
        Zsh.defaultDirectory = package.directory

        Log.info("Build directory: \(buildDirectory.path())")

        let product = try build()
        let (zipFileURL, checksum) = try package.zipBinary(with: product)

        try updateGeneratedSources(with: product)
        try provenance(for: product, checksum: checksum).write(to: packageDirectory)
        try await updateManifest(package, with: product, checksum: checksum)
        try validatePublishRemote()
        try commitAndPush(package, with: product)
        try await package.makeRelease(with: product, uploading: zipFileURL)
    }

    mutating func buildLocalPackage() throws {
        let distDirectory = distDirectory.map { URL(filePath: $0, directoryHint: .isDirectory).absoluteURL }
            ?? packageDirectory.appending(components: "build", "dist", directoryHint: .isDirectory)
        let localPackage = LocalPackage(version: version, packageDirectory: packageDirectory, distDirectory: distDirectory)
        // Before the build, which takes minutes; install() asks again.
        try localPackage.validate()

        let product = try build()
        try localPackage.install(framework: product.directory.appending(component: product.frameworkName, directoryHint: .isDirectory),
                                 swiftSources: product.directory.appending(component: "swift", directoryHint: .isDirectory),
                                 provenance: provenance(for: product, checksum: nil))
        Log.info("Local package ready: \(localPackage.directory.filePath)")
    }

    mutating func build() throws -> BuildProduct {
        let git = Git(directory: buildDirectory)
        let commitHash = try git.commitHash
        let branch = try git.branchName

        try requireCleanSource()

        Log.info("Building \(branch) at \(commitHash)")

        if skipBuild {
            Log.info("Skipping build for --skip-build")
        } else {
            // unset fixes an issue where swift compilation prevents building for targets other than macOS
            let cargoCommand = "cargo xtask swift build-framework --release --target aarch64-apple-ios --target aarch64-apple-ios-sim"
            try Zsh.run(command: "unset SDKROOT && \(cargoCommand)", directory: buildDirectory)

            // The checkout is shared: a merge or an edit during the build would make the provenance untrue.
            try requireCleanSource()
            guard try git.commitHash == commitHash else {
                throw ValidationError("The matrix-rust-sdk checkout moved off \(commitHash) during the build: build again.")
            }
        }

        return BuildProduct(sourceRepo: sourceRepo,
                            version: version,
                            commitHash: commitHash,
                            branch: branch,
                            directory: buildDirectory.appending(component: "bindings/apple/generated/"),
                            frameworkName: "MatrixSDKFFI.xcframework")
    }

    func requireCleanSource() throws {
        let sourceChanges = try Zsh.run(command: "git status --porcelain", directory: buildDirectory)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard sourceChanges?.isEmpty != false else {
            throw ValidationError("The matrix-rust-sdk checkout must be clean so provenance identifies the exact source.")
        }
    }

    func updateGeneratedSources(with product: BuildProduct) throws {
        Log.info("Copying sources")
        let source = product.directory.appending(component: "swift", directoryHint: .isDirectory)
        let destination = packageDirectory.appending(component: "Sources/MatrixRustSDK", directoryHint: .isDirectory)
        try Zsh.run(command: "rsync -a --delete '\(source.path())' '\(destination.path())'")
    }

    func updateManifest(_ package: Package, with product: BuildProduct, checksum: String) async throws {
        try await package.updateManifest(with: product, checksum: checksum)

        guard let releaseBaseURL else {
            throw ValidationError("Missing release base URL after validation.")
        }

        let manifestURL = package.directory.appending(component: "Package.swift")
        let manifest = try String(contentsOf: manifestURL, encoding: .utf8)
        let lines = manifest.split(separator: "\n", omittingEmptySubsequences: false)
        let updatedManifest = lines.map { line in
            line.starts(with: "let releaseBaseURL = ")
                ? "let releaseBaseURL = \"\(releaseBaseURL)\""
                : String(line)
        }.joined(separator: "\n")
        try updatedManifest.write(to: manifestURL, atomically: true, encoding: .utf8)
    }

    func provenance(for product: BuildProduct, checksum: String?) throws -> BuildProvenance {
        // A checkout cloned from the published fork has only `origin`.
        let upstreamURL = try Zsh.run(command: "git remote get-url upstream 2>/dev/null || git remote get-url origin", directory: buildDirectory)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return BuildProvenance(packageVersion: product.version,
                               sourceCommit: product.commitHash,
                               sourceBranch: product.branch,
                               sourceUpstreamURL: upstreamURL,
                               artifactName: checksum.map { _ in "\(product.frameworkName).zip" },
                               artifactSHA256: checksum)
    }

    func validatePublishRemote() throws {
        guard let githubOwner else {
            throw ValidationError("Missing GitHub owner after validation.")
        }

        let expectedSuffix = "/\(githubOwner)/matrix-rust-components-swift.git"
        let originURL = try Zsh.run(command: "git remote get-url origin", directory: packageDirectory)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard originURL?.hasSuffix(expectedSuffix) == true else {
            throw ValidationError("Refusing to publish: origin must end with \(expectedSuffix).")
        }
    }

    func commitAndPush(_ package: Package, with product: BuildProduct) throws {
        Log.info("Pushing changes")

        let git = Git(directory: package.directory)
        try git.add(files: "Package.swift", "PROVENANCE.json", "Sources")
        try git.commit(message: "Bump to version \(version) (\(product.sourceRepo.name)/\(product.branch) \(product.commitHash))")
        try Zsh.run(command: "git push origin HEAD", directory: package.directory)
    }

    func githubAPIToken() throws -> String {
        let netrcURL = FileManager.default.homeDirectoryForCurrentUser.appending(component: ".netrc")
        guard let netrc = try? NetrcParser.parse(file: netrcURL),
              let authorization = netrc.authorization(for: URL(string: "https://api.github.com")!)
        else {
            throw ValidationError("A GitHub API token for api.github.com is required in ~/.netrc when publishing.")
        }
        return authorization.password
    }
}
