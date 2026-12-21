import Foundation

enum AppInstaller {
    enum Failure: String, Error {
        case staging = "Could not create the update folder in Applications."
        case extraction = "Could not extract the update."
        case invalidApp = "The update does not contain a valid MonitorAgent app."
        case invalidResources = "The update is missing the menu bar icon or it could not be read."
        case replacement = "Could not replace the installed MonitorAgent app."
    }

    typealias Extractor = (URL, URL) -> Bool
    typealias Replacer = (FileManager, URL, URL, String) throws -> Void

    static func install(
        zipURL: URL,
        destinationURL: URL,
        fileManager: FileManager = .default,
        extractor: Extractor = extractZip,
        replacer: Replacer = replaceItem
    ) -> Result<Void, Failure> {
        let parentDirectory = destinationURL.deletingLastPathComponent()
        let stagingDirectory = parentDirectory.appendingPathComponent(
            ".MonitorAgent-update-\(UUID().uuidString)",
            isDirectory: true
        )

        do {
            try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: false)
        } catch {
            return .failure(.staging)
        }
        defer { try? fileManager.removeItem(at: stagingDirectory) }

        guard extractor(zipURL, stagingDirectory) else { return .failure(.extraction) }

        let stagedApp = stagingDirectory.appendingPathComponent(
            destinationURL.lastPathComponent,
            isDirectory: true
        )
        if let failure = validationFailure(for: stagedApp, fileManager: fileManager) {
            return .failure(failure)
        }

        do {
            if fileManager.fileExists(atPath: destinationURL.path) {
                let backupName = ".MonitorAgent-backup-\(UUID().uuidString).app"
                let backupURL = parentDirectory.appendingPathComponent(backupName)
                do {
                    try replacer(fileManager, destinationURL, stagedApp, backupName)
                    if let failure = validationFailure(for: destinationURL, fileManager: fileManager) {
                        restoreBackup(
                            backupURL,
                            destinationURL: destinationURL,
                            fileManager: fileManager
                        )
                        return .failure(failure)
                    }
                } catch {
                    restoreBackup(
                        backupURL,
                        destinationURL: destinationURL,
                        fileManager: fileManager
                    )
                    return .failure(.replacement)
                }
                try? fileManager.removeItem(at: backupURL)
            } else {
                try fileManager.moveItem(at: stagedApp, to: destinationURL)
            }
            return .success(())
        } catch {
            return .failure(.replacement)
        }
    }

    private static func validationFailure(for appURL: URL, fileManager: FileManager) -> Failure? {
        let contentsDirectory = appURL.appendingPathComponent("Contents", isDirectory: true)
        let infoURL = contentsDirectory.appendingPathComponent("Info.plist")
        let executableURL = contentsDirectory.appendingPathComponent("MacOS/MonitorAgent")
        var isDirectory: ObjCBool = false
        guard
            let info = NSDictionary(contentsOf: infoURL),
            info["CFBundleIdentifier"] as? String == "com.hd1987.monitor-agent",
            info["CFBundleExecutable"] as? String == "MonitorAgent",
            info["CFBundlePackageType"] as? String == "APPL",
            fileManager.fileExists(atPath: executableURL.path, isDirectory: &isDirectory),
            !isDirectory.boolValue,
            fileManager.isExecutableFile(atPath: executableURL.path)
        else { return .invalidApp }

        let resources = contentsDirectory.appendingPathComponent("Resources", isDirectory: true)
        guard
            let url = AppIconAsset.installedResourceBundleURL(resourceDirectory: resources),
            let icon = Bundle.url(
                forResource: "menubar", withExtension: "svg", subdirectory: "Icons", in: url
            ),
            fileManager.fileExists(atPath: icon.path, isDirectory: &isDirectory),
            !isDirectory.boolValue,
            fileManager.isReadableFile(atPath: icon.path)
        else { return .invalidResources }
        return nil
    }

    private static func replaceItem(
        fileManager: FileManager,
        destinationURL: URL,
        stagedAppURL: URL,
        backupName: String
    ) throws {
        _ = try fileManager.replaceItemAt(
            destinationURL,
            withItemAt: stagedAppURL,
            backupItemName: backupName,
            options: []
        )
    }

    private static func restoreBackup(
        _ backupURL: URL,
        destinationURL: URL,
        fileManager: FileManager
    ) {
        guard fileManager.fileExists(atPath: backupURL.path) else { return }
        if fileManager.fileExists(atPath: destinationURL.path) {
            try? fileManager.removeItem(at: destinationURL)
        }
        try? fileManager.moveItem(at: backupURL, to: destinationURL)
    }

    private static func extractZip(_ zipURL: URL, to destinationURL: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-xk", zipURL.path, destinationURL.path]
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
