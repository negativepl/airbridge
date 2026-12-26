import Foundation

/// Packs a folder into one ZIP before it goes to the phone, so its subfolders
/// survive the trip and the phone asks about a single file.
enum FolderArchive {
    struct Failure: Error {}

    /// Archives live here only until they are sent.
    static let directory = (DemoMode.isEnabled ? DemoMode.scratchDirectory : FileManager.default.temporaryDirectory)
        .appendingPathComponent("airbridge-outgoing", isDirectory: true)

    static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// `<folder>.zip` with the folder inside, as Finder's Compress makes it.
    /// Cancelling the task stops the packing and throws.
    static func make(of folder: URL) async throws -> URL {
        let home = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let archive = home.appendingPathComponent(folder.lastPathComponent + ".zip")
        do {
            let status = try await runTar(of: folder, to: archive)
            try Task.checkCancellation()
            guard status == 0 else { throw Failure() }
            return archive
        } catch {
            discard([archive])
            throw error
        }
    }

    /// Deletes the archives among `urls`. The user's own files are never
    /// touched: only what lies in `directory` counts.
    static func discard(_ urls: [URL]) {
        for url in urls {
            let home = url.deletingLastPathComponent()
            guard home.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path else { continue }
            try? FileManager.default.removeItem(at: home)
        }
    }

    /// What a previous run left behind when it quit in the middle of sending.
    static func removeLeftovers() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// tar rather than ditto or zip: it is the one that marks names as UTF-8
    /// (without the mark, other programs may garble Polish letters), and it can
    /// leave out the Mac's own metadata.
    private static func runTar(of folder: URL, to archive: URL) async throws -> Int32 {
        let name = folder.lastPathComponent
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = [
            "--format", "zip", "--options", "hdrcharset=UTF-8",
            "--no-xattrs", "--no-mac-metadata", "--no-acls", "--no-fflags", "--exclude", ".DS_Store",
            "-cf", archive.path, "-C", folder.deletingLastPathComponent().path,
            // A name starting like this would be taken for an option or an archive.
            name.hasPrefix("-") || name.hasPrefix("@") ? "./" + name : name,
        ]
        process.environment = ["LC_ALL": "en_US.UTF-8"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    done.resume(throwing: error)
                    return
                }
                // Cancelled before it was running, when there was nothing to stop.
                if Task.isCancelled { process.terminate() }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
