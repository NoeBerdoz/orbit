import Darwin
import Foundation

/// Read-only, local queries scoped to a mounted OrbStack instance. Never
/// consult the selected Docker context, the default socket or a shell.
public enum OrbReader {
    public enum Failure: Error { case unavailable, oversized, timedOut, unsupported }

    private static func request(_ version: String) async throws -> Data {
        let socket = URL.homeDirectory.appendingPathComponent(".orbstack/run/docker.sock", isDirectory: false)
        var info = stat()
        guard lstat(socket.path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK,
            info.st_uid == geteuid()
        else { throw Failure.unavailable }
        return try await run(
            "/usr/bin/curl",
            [
                "-q", "--silent", "--fail", "--noproxy", "*", "--unix-socket", socket.path,
                "--max-time", "60", "--max-filesize", "67108864",
                "http://localhost/v" + version + "/system/df?verbose=true",
            ])
    }

    public static func docker() async throws -> [OrbGroup] {
        guard mounted else { throw Failure.unavailable }
        do {
            return try OrbReport.docker(await request("1.54"))
        } catch Failure.unsupported {
            // Pre-1.54 engines supply per-resource arrays instead of summary records.
            return try OrbReport.docker(await request("1.44"))
        }
    }

    public static func machines() async throws -> OrbGroup {
        guard mounted else { throw Failure.unavailable }
        let data = try await run(
            "/usr/bin/timeout",
            [
                "-k", "2", "7",
                "/Applications/OrbStack.app/Contents/MacOS/bin/orbctl", "list", "--format", "json",
            ])
        return try OrbReport.machines(data)
    }

    private static var mounted: Bool {
        !VolumeMonitor.guestMounts().isEmpty
    }

    /// Reject stale paths after an unmount and never traverse a link in
    /// the shared folder hierarchy. This check belongs on the scan worker.
    public static func isMountedVolume(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let parent = url.deletingLastPathComponent()
        let docker = parent.deletingLastPathComponent()
        let mount = docker.deletingLastPathComponent()
        let name = url.lastPathComponent
        guard VolumeMonitor.guestMounts().contains(where: { $0.url.path == mount.path }),
            OrbItem(name, "", nil, volume: name).folder(on: mount)?.path == url.path
        else { return false }
        var metadata = stat()
        return [mount, docker, parent, url].allSatisfy { path in
            lstat(path.path, &metadata) == 0 && metadata.st_mode & S_IFMT == S_IFDIR
        }
    }

    // Caller runs on a worker. Kill only the report subprocess on cancellation.
    private static func run(_ binary: String, _ args: [String]) async throws -> Data {
        let job = Process()
        job.executableURL = URL(fileURLWithPath: binary)
        job.arguments = args
        job.environment = ["HOME": URL.homeDirectory.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        let pipe = Pipe()
        job.standardInput = FileHandle.nullDevice
        job.standardOutput = pipe
        job.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try job.run()
        return try await withTaskCancellationHandler {
            defer {
                try? pipe.fileHandleForReading.close()
                if job.isRunning { job.terminate() }
                job.waitUntilExit()
            }
            var data = Data()
            while let part = try pipe.fileHandleForReading.read(upToCount: 65536), !part.isEmpty {
                try Task.checkCancellation()
                guard data.count + part.count <= 64 * 1024 * 1024 else { throw Failure.oversized }
                data.append(part)
            }
            job.waitUntilExit()
            try Task.checkCancellation()
            switch job.terminationStatus {
            case 0: return data
            case 22: throw Failure.unsupported
            case 63: throw Failure.oversized
            case 28, 124: throw Failure.timedOut
            default: throw Failure.unavailable
            }
        } onCancel: {
            if job.isRunning { job.terminate() }
        }
    }
}
