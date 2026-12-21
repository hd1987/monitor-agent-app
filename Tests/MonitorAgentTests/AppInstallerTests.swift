import XCTest
@testable import MonitorAgent

final class AppInstallerTests: XCTestCase {
    private enum ReplacementError: Error {
        case failed
    }

    func testFailedExtractionPreservesInstalledApp() throws {
        let directory = try makeTemporaryDirectory()
        let destination = directory.appendingPathComponent("MonitorAgent.app", isDirectory: true)
        let existingMarker = destination.appendingPathComponent("existing.txt")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingMarker)

        let installed = AppInstaller.install(
            zipURL: directory.appendingPathComponent("update.zip"),
            destinationURL: destination,
            extractor: { _, _ in false }
        )

        XCTAssertThrowsError(try installed.get()) {
            XCTAssertEqual($0 as? AppInstaller.Failure, .extraction)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingMarker.path))
    }

    func testValidatedAppReplacesInstalledApp() throws {
        let directory = try makeTemporaryDirectory()
        let destination = directory.appendingPathComponent("MonitorAgent.app", isDirectory: true)
        let existingMarker = destination.appendingPathComponent("existing.txt")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingMarker)

        let installed = AppInstaller.install(
            zipURL: directory.appendingPathComponent("update.zip"),
            destinationURL: destination,
            extractor: { _, stagingDirectory in
                self.createValidApp(in: stagingDirectory)
            }
        )

        try installed.get()
        XCTAssertFalse(FileManager.default.fileExists(atPath: existingMarker.path))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: destination.appendingPathComponent("Contents/MacOS/MonitorAgent").path
            )
        )
    }

    func testReplacementFailureRestoresInstalledAppFromBackup() throws {
        let directory = try makeTemporaryDirectory()
        let destination = directory.appendingPathComponent("MonitorAgent.app", isDirectory: true)
        let existingMarker = destination.appendingPathComponent("existing.txt")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingMarker)

        let installed = AppInstaller.install(
            zipURL: directory.appendingPathComponent("update.zip"),
            destinationURL: destination,
            extractor: { _, stagingDirectory in
                self.createValidApp(in: stagingDirectory)
            },
            replacer: { fileManager, destinationURL, _, backupName in
                let backupURL = destinationURL.deletingLastPathComponent()
                    .appendingPathComponent(backupName)
                try fileManager.moveItem(at: destinationURL, to: backupURL)
                throw ReplacementError.failed
            }
        )

        XCTAssertThrowsError(try installed.get()) {
            XCTAssertEqual($0 as? AppInstaller.Failure, .replacement)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingMarker.path))
    }

    func testInvalidBundlePreservesInstalledApp() throws {
        let directory = try makeTemporaryDirectory()
        let destination = directory.appendingPathComponent("MonitorAgent.app", isDirectory: true)
        let existingMarker = destination.appendingPathComponent("existing.txt")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingMarker)

        let installed = AppInstaller.install(
            zipURL: directory.appendingPathComponent("update.zip"),
            destinationURL: destination,
            extractor: { _, stagingDirectory in
                self.createValidApp(in: stagingDirectory, bundleIdentifier: "invalid.bundle")
            }
        )

        XCTAssertThrowsError(try installed.get()) {
            XCTAssertEqual($0 as? AppInstaller.Failure, .invalidApp)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingMarker.path))
    }

    func testNonExecutableBundlePreservesInstalledApp() throws {
        let directory = try makeTemporaryDirectory()
        let destination = directory.appendingPathComponent("MonitorAgent.app", isDirectory: true)
        let existingMarker = destination.appendingPathComponent("existing.txt")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingMarker)

        let installed = AppInstaller.install(
            zipURL: directory.appendingPathComponent("update.zip"),
            destinationURL: destination,
            extractor: { _, stagingDirectory in
                self.createValidApp(in: stagingDirectory, makeExecutable: false)
            }
        )

        XCTAssertThrowsError(try installed.get()) {
            XCTAssertEqual($0 as? AppInstaller.Failure, .invalidApp)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingMarker.path))
    }

    func testBundleWithoutSwiftPMResourcesPreservesInstalledApp() throws {
        let directory = try makeTemporaryDirectory()
        let destination = directory.appendingPathComponent("MonitorAgent.app", isDirectory: true)
        let existingMarker = destination.appendingPathComponent("existing.txt")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingMarker)

        let installed = AppInstaller.install(
            zipURL: directory.appendingPathComponent("update.zip"),
            destinationURL: destination,
            extractor: { _, stagingDirectory in
                self.createValidApp(in: stagingDirectory, includeResources: false)
            }
        )

        XCTAssertThrowsError(try installed.get()) {
            XCTAssertEqual($0 as? AppInstaller.Failure, .invalidResources)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingMarker.path))
    }

    func testMissingDestinationParentReportsStagingFailure() throws {
        let directory = try makeTemporaryDirectory()
        let result = AppInstaller.install(
            zipURL: directory.appendingPathComponent("update.zip"),
            destinationURL: directory.appendingPathComponent("missing/MonitorAgent.app")
        )
        XCTAssertThrowsError(try result.get()) {
            XCTAssertEqual($0 as? AppInstaller.Failure, .staging)
        }
    }

    func testNestedResourcesWithoutLegacyLinkReplaceFlatBundle() throws {
        let directory = try makeTemporaryDirectory()
        XCTAssertTrue(createValidApp(in: directory))
        let destination = directory.appendingPathComponent("MonitorAgent.app")
        let resources = "Contents/Resources/MonitorAgent_MonitorAgent.bundle"
        let oldBundle = try XCTUnwrap(Bundle(url: destination.appendingPathComponent(resources)))
        XCTAssertNotNil(oldBundle.url(forResource: "menubar", withExtension: "svg", subdirectory: "Icons"))
        try withExtendedLifetime(oldBundle) {
            try AppInstaller.install(
                zipURL: directory.appendingPathComponent("update.zip"),
                destinationURL: destination,
                extractor: { _, staging in self.createValidApp(in: staging, nested: true) }
            ).get()
        }
        let nestedIcon = destination.appendingPathComponent(resources + "/Contents/Resources/Icons/menubar.svg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: nestedIcon.path))
    }

    private func createValidApp(
        in stagingDirectory: URL,
        bundleIdentifier: String = "com.hd1987.monitor-agent",
        makeExecutable: Bool = true,
        includeResources: Bool = true,
        nested: Bool = false
    ) -> Bool {
        let app = stagingDirectory.appendingPathComponent("MonitorAgent.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let executableDirectory = contents.appendingPathComponent("MacOS", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: executableDirectory, withIntermediateDirectories: true)
            let executable = executableDirectory.appendingPathComponent("MonitorAgent")
            try Data("binary".utf8).write(to: executable)
            if makeExecutable {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o755],
                    ofItemAtPath: executable.path
                )
            }
            if includeResources {
                let bundle = contents.appendingPathComponent("Resources/MonitorAgent_MonitorAgent.bundle")
                let iconDirectory = bundle.appendingPathComponent(nested ? "Contents/Resources/Icons" : "Icons")
                try FileManager.default.createDirectory(at: iconDirectory, withIntermediateDirectories: true)
                if nested {
                    let metadata: NSDictionary = ["CFBundlePackageType": "BNDL"]
                    guard metadata.write(to: bundle.appendingPathComponent("Contents/Info.plist"), atomically: true)
                    else { return false }
                }
                try Data("icon".utf8).write(to: iconDirectory.appendingPathComponent("menubar.svg"))
            }
            let info: NSDictionary = [
                "CFBundleIdentifier": bundleIdentifier,
                "CFBundleExecutable": "MonitorAgent",
                "CFBundlePackageType": "APPL",
            ]
            return info.write(to: contents.appendingPathComponent("Info.plist"), atomically: true)
        } catch {
            return false
        }
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MonitorAgentInstallerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
