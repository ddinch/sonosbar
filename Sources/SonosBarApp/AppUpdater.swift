import AppKit
import CryptoKit
import Foundation
import Observation
import SonosCore

enum UpdaterError: Error, LocalizedError, Sendable {
    case httpError(Int)
    case checksumMismatch
    case mountFailed
    case appMissingInDMG
    case invalidBundleIdentifier
    case signatureVerificationFailed
    case stagingFailed

    var errorDescription: String? {
        switch self {
        case .httpError(let code): return "GitHub returned HTTP \(code)."
        case .checksumMismatch: return "Downloaded update failed SHA-256 verification."
        case .mountFailed: return "Couldn’t mount downloaded disk image."
        case .appMissingInDMG: return "SonosBar.app was not found in the disk image."
        case .invalidBundleIdentifier: return "Downloaded app has an unexpected bundle ID."
        case .signatureVerificationFailed: return "Downloaded app signature check failed."
        case .stagingFailed: return "Couldn’t stage the downloaded app."
        }
    }
}

@Observable
@MainActor
final class AppUpdater {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppRelease)
        case downloading(AppRelease)
        case installing(AppRelease)
        case error(String, releaseURL: URL?)
    }

    var state: State = .idle
    let currentVersionString: String
    let currentVersion: SemanticVersion

    private static let latestReleaseURL = URL(string: "https://api.github.com/repos/ddinch/sonosbar/releases/latest")!
    private static let releasesPageURL = URL(string: "https://github.com/ddinch/sonosbar/releases/latest")!
    private nonisolated static let expectedBundleID = "io.github.ddinch.sonosbar"
    private static let lastCheckKey = "SonosBar.lastUpdateCheckDate"
    private static let checkInterval: TimeInterval = 12 * 60 * 60

    private let session: URLSession
    private var autoCheckTask: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?
    private let disabled: Bool

    init(
        currentVersionString: String? = nil,
        initialState: State = .idle,
        disabled: Bool = false
    ) {
        let bundleVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let resolved = currentVersionString ?? bundleVersion ?? "1.2.0"
        self.currentVersionString = resolved
        self.currentVersion = SemanticVersion(resolved) ?? SemanticVersion(major: 1, minor: 2, patch: 0)
        self.state = initialState
        self.disabled = disabled

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 120
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    var hasUpdateAvailable: Bool {
        if case .available = state { return true }
        return false
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }

    // MARK: - Automatic Background Checks

    func startAutomaticChecks() {
        guard !disabled, autoCheckTask == nil else { return }
        autoCheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                guard let self else { break }
                let lastCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
                let shouldCheck = lastCheck.map { Date().timeIntervalSince($0) >= Self.checkInterval } ?? true
                if shouldCheck, !self.isBusy, !self.hasUpdateAvailable {
                    await self.checkForUpdates(userInitiated: false)
                }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    // MARK: - Primary Menu Action

    func handlePrimaryAction() {
        switch state {
        case .available(let release):
            Task { await installUpdate(release) }
        case .error(_, let releaseURL):
            if let releaseURL {
                NSWorkspace.shared.open(releaseURL)
                state = .idle
            } else {
                Task { await checkForUpdates(userInitiated: true) }
            }
        case .checking, .downloading, .installing:
            break
        case .idle, .upToDate:
            Task { await checkForUpdates(userInitiated: true) }
        }
    }

    // MARK: - Check GitHub Releases

    func checkForUpdates(userInitiated: Bool = true) async {
        guard !isBusy else { return }
        resetTask?.cancel()

        if disabled {
            if userInitiated {
                state = .upToDate
                scheduleReset(after: 4)
            }
            return
        }

        let previousState = state
        if userInitiated {
            state = .checking
        }

        do {
            var request = URLRequest(url: Self.latestReleaseURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("SonosBar/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw UpdaterError.httpError(0)
            }
            guard (200..<300).contains(http.statusCode) else {
                throw UpdaterError.httpError(http.statusCode)
            }

            UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)

            if let release = try GitHubReleaseParser.parse(data: data),
               release.version > currentVersion {
                state = .available(release)
            } else if userInitiated {
                state = .upToDate
                scheduleReset(after: 4)
            } else {
                state = previousState
            }
        } catch {
            if userInitiated {
                state = .error(error.localizedDescription, releaseURL: nil)
                scheduleReset(after: 6)
            } else {
                state = previousState
            }
        }
    }

    // MARK: - Download, Verify, Replace & Relaunch

    func installUpdate(_ release: AppRelease) async {
        guard !isBusy else { return }
        resetTask?.cancel()

        guard let dmgURL = release.dmgURL,
              Bundle.main.bundleURL.pathExtension == "app" else {
            NSWorkspace.shared.open(release.htmlURL)
            state = .idle
            return
        }

        let targetAppURL = Bundle.main.bundleURL
        let parentDir = targetAppURL.deletingLastPathComponent()
        state = .downloading(release)

        do {
            var request = URLRequest(url: dmgURL)
            request.setValue("SonosBar/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
            let (tempDownloadURL, response) = try await session.download(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw UpdaterError.httpError(http.statusCode)
            }

            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("SonosBar-Update-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            let localDMG = workDir.appendingPathComponent("SonosBar.dmg")
            try FileManager.default.moveItem(at: tempDownloadURL, to: localDMG)

            // Verify SHA-256 digest when provided by GitHub Releases API
            if let expectedHash = release.dmgSHA256 {
                let actualHash = try await Task.detached(priority: .userInitiated) {
                    try Self.sha256Hex(of: localDMG)
                }.value
                guard actualHash == expectedHash else {
                    try? FileManager.default.removeItem(at: workDir)
                    throw UpdaterError.checksumMismatch
                }
            }

            // If running from a read-only location (e.g. directly inside a mounted DMG),
            // open the downloaded DMG in Finder so the user can drag-install cleanly.
            guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
                NSWorkspace.shared.open(localDMG)
                state = .idle
                return
            }

            state = .installing(release)

            let stagedApp = try await Task.detached(priority: .userInitiated) {
                try Self.extractAndVerifyApp(fromDMG: localDMG, into: workDir)
            }.value

            try Self.launchSwapAndRelaunch(
                stagedAppURL: stagedApp,
                targetAppURL: targetAppURL,
                cleanupDir: workDir
            )
            NSApplication.shared.terminate(nil)
        } catch {
            state = .error(error.localizedDescription, releaseURL: release.htmlURL)
            scheduleReset(after: 8)
        }
    }

    private func scheduleReset(after seconds: TimeInterval) {
        resetTask?.cancel()
        resetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            switch self.state {
            case .upToDate, .error:
                self.state = .idle
            default:
                break
            }
        }
    }

    // MARK: - Off-Main Verification & Swap Helpers

    private nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 256 * 1024)
            guard !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func extractAndVerifyApp(fromDMG dmgURL: URL, into workDir: URL) throws -> URL {
        // 1. Mount DMG quietly as plist so mount point parsing is exact
        let attachResult = try runProcess(
            "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-readonly", "-noverify", "-plist", dmgURL.path]
        )
        guard attachResult.status == 0,
              let plist = try? PropertyListSerialization.propertyList(from: attachResult.stdout, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPoint = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw UpdaterError.mountFailed
        }

        defer {
            _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", mountPoint, "-quiet"])
        }

        let mountedApp = URL(fileURLWithPath: mountPoint, isDirectory: true)
            .appendingPathComponent("SonosBar.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: mountedApp.path) else {
            throw UpdaterError.appMissingInDMG
        }

        // 2. Verify bundle identifier matches SonosBar
        let plistURL = mountedApp.appendingPathComponent("Contents/Info.plist")
        guard let infoData = try? Data(contentsOf: plistURL),
              let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              (info["CFBundleIdentifier"] as? String) == expectedBundleID else {
            throw UpdaterError.invalidBundleIdentifier
        }

        // 3. Verify Mach-O code signature integrity
        let verify = try runProcess("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", mountedApp.path])
        guard verify.status == 0 else {
            throw UpdaterError.signatureVerificationFailed
        }

        // 4. Copy app bundle out of DMG via ditto (preserves code signature & permissions)
        let stagedApp = workDir.appendingPathComponent("SonosBar.app", isDirectory: true)
        let copyResult = try runProcess("/usr/bin/ditto", arguments: [mountedApp.path, stagedApp.path])
        guard copyResult.status == 0 else {
            throw UpdaterError.stagingFailed
        }

        // Clear any quarantine flag on the staged bundle
        _ = try? runProcess("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedApp.path])
        return stagedApp
    }

    private nonisolated static func launchSwapAndRelaunch(
        stagedAppURL: URL,
        targetAppURL: URL,
        cleanupDir: URL
    ) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        PID="$1"
        STAGED="$2"
        TARGET="$3"
        CLEANUP="$4"
        BACKUP="${TARGET}.previous"

        for _ in $(seq 1 100); do
            kill -0 "$PID" 2>/dev/null || break
            sleep 0.1
        done

        rm -rf "$BACKUP"
        if [ -e "$TARGET" ]; then
            mv "$TARGET" "$BACKUP" || exit 1
        fi
        if /usr/bin/ditto "$STAGED" "$TARGET"; then
            rm -rf "$BACKUP" "$CLEANUP"
            /usr/bin/open "$TARGET"
        else
            rm -rf "$TARGET"
            [ -e "$BACKUP" ] && mv "$BACKUP" "$TARGET"
            exit 1
        fi
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script, "--", "\(pid)", stagedAppURL.path, targetAppURL.path, cleanupDir.path]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    private nonisolated static func runProcess(_ path: String, arguments: [String]) throws -> (status: Int32, stdout: Data) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus, data)
    }
}
