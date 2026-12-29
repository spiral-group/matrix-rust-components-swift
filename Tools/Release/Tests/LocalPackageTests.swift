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

@testable import Release
import XCTest

/// The file steps of a local version, on a small made-up build: no Rust, no network.
final class LocalPackageTests: XCTestCase {
    private let files = FileManager.default
    /// This checkout, whose real manifest, licence and check are used.
    private let checkout = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var temporary: URL!
    private var dist: URL { temporary.appending(components: "with space", "dist") }
    private var framework: URL { temporary.appending(components: "generated", "MatrixSDKFFI.xcframework") }
    private var swiftSources: URL { temporary.appending(components: "generated", "swift") }

    override func setUpWithError() throws {
        temporary = files.temporaryDirectory.appending(component: "LocalPackageTests-\(UUID().uuidString)")
        for slice in ["ios-arm64", "ios-arm64-simulator"] {
            try write("library \(slice)", to: framework.appending(components: slice, "libmatrix_sdk_ffi.a"))
            try write("module", to: framework.appending(components: slice, "Headers", "MatrixSDKFFI", "module.modulemap"))
        }
        try write("plist", to: framework.appending(component: "Info.plist"))
        try write("// bindings", to: swiftSources.appending(component: "matrix_sdk_ffi.swift"))
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: temporary)
    }

    func testInstallsAWholeCheckedPackage() throws {
        let root = try ["Package.swift", "PROVENANCE.json"].map { try Data(contentsOf: checkout.appending(component: $0)) }
        let package = try install("1.2.3-spiral.4")

        XCTAssertEqual(try names(in: dist), [".gitignore", "1.2.3-spiral.4"])
        XCTAssertEqual(try names(in: package.versionDirectory), ["matrix-rust-components-swift"])
        XCTAssertEqual(try names(in: package.directory), ["LICENSE", "MatrixSDKFFI.xcframework", "NOTICE", "PROVENANCE.json",
                                                          "Package.swift", "Sources", "check-local-package.sh"])
        let provenance = try JSONDecoder().decode(BuildProvenance.self, from: Data(contentsOf: package.directory.appending(component: "PROVENANCE.json")))
        XCTAssertEqual(provenance.packageVersion, "1.2.3-spiral.4")
        XCTAssertNil(provenance.artifactSHA256)
        let manifest = try String(contentsOf: package.directory.appending(component: "Package.swift"), encoding: .utf8)
        XCTAssert(manifest.contains("\nlet version = \"1.2.3-spiral.4\"\n"))
        XCTAssert(manifest.contains("\nlet checksum = \"\"\n"))

        let check = check(package.directory)
        XCTAssertEqual(check.status, 0, check.output)
        XCTAssertEqual(check.output, "ok: 1.2.3-spiral.4, SDK 012345678\n")
        // The checkout's own package is what other checkouts may be building from.
        XCTAssertEqual(try ["Package.swift", "PROVENANCE.json"].map { try Data(contentsOf: checkout.appending(component: $0)) }, root)
    }

    func testVersionsLieSideBySideAndNoneIsOverwritten() throws {
        let first = try install("1.0.0-spiral.1")
        try write("// other bindings", to: swiftSources.appending(component: "matrix_sdk_ffi.swift"))
        let second = try install("1.0.0-spiral.2")
        XCTAssertThrowsError(try install("1.0.0-spiral.1")) {
            XCTAssertEqual($0 as? LocalPackage.Error, .exists(first.versionDirectory.filePath))
        }

        XCTAssertEqual(try bindings(of: first), "// bindings")
        XCTAssertEqual(try bindings(of: second), "// other bindings")
        XCTAssertEqual(try names(in: dist), [".gitignore", "1.0.0-spiral.1", "1.0.0-spiral.2"])
    }

    func testAMissingPieceLeavesNothing() throws {
        for piece in [framework.appending(components: "ios-arm64", "libmatrix_sdk_ffi.a"), framework, swiftSources] {
            let aside = temporary.appending(component: "aside")
            try files.moveItem(at: piece, to: aside)
            XCTAssertThrowsError(try install("1.0.0-spiral.1"), piece.filePath)
            XCTAssertEqual(try names(in: dist), [".gitignore"])
            try files.moveItem(at: aside, to: piece)
        }
        try install("1.0.0-spiral.1")
    }

    func testAnInterruptedRunIsNotAVersionAndTheNextOneReplacesIt() throws {
        let package = localPackage("1.0.0-spiral.1")
        try write("half", to: package.partialDirectory.appending(components: package.version, LocalPackage.packageName, "Sources", "leftover.swift"))
        XCTAssertFalse(files.fileExists(atPath: package.versionDirectory.filePath))

        try install(package.version)
        XCTAssertEqual(try names(in: dist), [".gitignore", package.version])
        XCTAssertEqual(check(package.directory).status, 0)
        XCTAssertFalse(files.fileExists(atPath: package.directory.appending(components: "Sources", "leftover.swift").filePath))
    }

    func testAVersionThatIsNotAFolderNameIsRefused() throws {
        for version in ["", "..", ".hidden", "../1.0.0", "1.0.0/2", "1'0"] {
            XCTAssertThrowsError(try localPackage(version).validate(), version) {
                XCTAssertEqual($0 as? LocalPackage.Error, .invalidVersion(version))
            }
        }
    }

    func testTheCheckRefusesWhatIsNotTheRecordedBuild() throws {
        let package = try install("1.0.0-spiral.1")
        let other = try install("1.0.0-spiral.2")
        func expectRefusal(_ message: String, of folder: URL, file: StaticString = #filePath, line: UInt = #line) {
            let result = check(folder)
            XCTAssertEqual(result.status, 1, file: file, line: line)
            XCTAssert(result.output.hasPrefix("error: ") && result.output.contains(message), result.output, file: file, line: line)
        }

        // Finder's own file is not a change.
        try write("finder", to: package.directory.appending(components: "MatrixSDKFFI.xcframework", ".DS_Store"))
        XCTAssertEqual(check(package.directory).status, 0)

        let library = package.directory.appending(components: "MatrixSDKFFI.xcframework", "ios-arm64-simulator", "libmatrix_sdk_ffi.a")
        try write("library of another build", to: library)
        expectRefusal("MatrixSDKFFI.xcframework is not the one built for 1.0.0-spiral.1", of: package.directory)
        try files.removeItem(at: library)
        expectRefusal("has no MatrixSDKFFI.xcframework/ios-arm64-simulator/libmatrix_sdk_ffi.a", of: package.directory)
        try write("library ios-arm64-simulator", to: library)
        XCTAssertEqual(check(package.directory).status, 0)

        try write("// bindings of another build", to: package.directory.appending(components: "Sources", "MatrixRustSDK", "matrix_sdk_ffi.swift"))
        expectRefusal("Sources are not the ones built for 1.0.0-spiral.1", of: package.directory)

        let renamed = dist.appending(components: "1.0.0-spiral.3")
        try files.moveItem(at: other.versionDirectory, to: renamed)
        expectRefusal("is 1.0.0-spiral.2, not 1.0.0-spiral.3", of: renamed.appending(component: LocalPackage.packageName))
        expectRefusal("there is no SDK package", of: other.directory)
        expectRefusal("is not named matrix-rust-components-swift", of: renamed)
    }

    // MARK: -

    private func localPackage(_ version: String) -> LocalPackage {
        LocalPackage(version: version, packageDirectory: checkout, distDirectory: dist)
    }

    @discardableResult
    private func install(_ version: String) throws -> LocalPackage {
        let package = localPackage(version)
        try package.install(framework: framework, swiftSources: swiftSources,
                            provenance: BuildProvenance(packageVersion: version, sourceCommit: "0123456789abcdef", sourceBranch: "main", sourceUpstreamURL: nil))
        return package
    }

    /// The check of this checkout; the packages carry a copy of it.
    private func check(_ package: URL) -> (status: Int32, output: String) {
        let process = Process()
        let output = Pipe()
        process.executableURL = checkout.appending(components: "Tools", "Release", LocalPackage.checkName)
        process.arguments = [package.filePath]
        process.standardOutput = output
        process.standardError = output
        do { try process.run() } catch { return (-1, "\(error)") }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func bindings(of package: LocalPackage) throws -> String {
        try String(contentsOf: package.directory.appending(components: "Sources", "MatrixRustSDK", "matrix_sdk_ffi.swift"), encoding: .utf8)
    }

    private func names(in folder: URL) throws -> [String] {
        try files.contentsOfDirectory(atPath: folder.filePath).sorted()
    }

    private func write(_ text: String, to file: URL) throws {
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
}
