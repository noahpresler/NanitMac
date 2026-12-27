import AppKit
import Combine
import Foundation
import NanitMacCore

/// Preserves pre-configured Info.plist bridge credentials into UserDefaults so replacing
/// the app bundle with a clean public GitHub Release never loses a user's bridge config.
public enum BridgeSettingsMigrator {
    public static func migratePlistToUserDefaultsIfNeeded(
        info: [String: Any] = Bundle.main.infoDictionary ?? [:],
        defaults: UserDefaults = .standard
    ) {
        if (defaults.string(forKey: "NanitBridgeURL") ?? "").isEmpty,
           let plistURL = info["NanitBridgeURL"] as? String,
           !plistURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaults.set(plistURL, forKey: "NanitBridgeURL")
        }
        if (defaults.string(forKey: "NanitBridgeFallbacks") ?? "").isEmpty,
           let plistFallbacks = info["NanitBridgeFallbacks"] as? String,
           !plistFallbacks.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaults.set(plistFallbacks, forKey: "NanitBridgeFallbacks")
        }
        if (defaults.string(forKey: "NanitBridgeToken") ?? "").isEmpty,
           let plistToken = info["NanitBridgeToken"] as? String,
           !plistToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaults.set(plistToken, forKey: "NanitBridgeToken")
        }
    }
}

public enum UpdatePhase: Equatable {
    case idle
    case checking(manual: Bool)
    case upToDate
    case downloading(version: String, progress: Double)
    case readyToInstall(manifest: AppUpdateManifest, stagedAppURL: URL, stagingDir: URL)
    case readOnlyAvailable(manifest: AppUpdateManifest)
    case installing(version: String)
    case failed(message: String, isVerificationFailure: Bool)

    public var isInstalling: Bool {
        if case .installing = self { return true }
        return false
    }

    public var showsExpandedCard: Bool {
        switch self {
        case .downloading, .readyToInstall, .readOnlyAvailable, .installing, .failed:
            return true
        case .idle, .checking, .upToDate:
            return false
        }
    }
}

@MainActor
public final class AppUpdater: ObservableObject {
    @Published public private(set) var phase: UpdatePhase = .idle

    public let currentVersion: String
    public let currentBuild: Int
    public let feedURL: URL

    private weak var model: MonitorAppModel?
    private let session: URLSession
    private var periodicTimer: Timer?
    private var initialCheckTask: Task<Void, Never>?
    private var activeCheckTask: Task<Void, Never>?
    private var idleInstallTask: Task<Void, Never>?
    private var upToDateResetTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    public init(
        model: MonitorAppModel,
        feedURLString: String? = nil
    ) {
        self.model = model
        let info = Bundle.main.infoDictionary ?? [:]
        self.currentVersion = (info["CFBundleShortVersionString"] as? String) ?? "1.0.3"
        self.currentBuild = Int((info["CFBundleVersion"] as? String) ?? "") ?? 4

        let envFeed = ProcessInfo.processInfo.environment["NANIT_UPDATE_FEED_URL"]
        let plistFeed = info["NanitUpdateFeedURL"] as? String
        let resolvedFeed = feedURLString ?? envFeed ?? plistFeed ?? AppUpdateDefaults.feedURLString
        self.feedURL = URL(string: resolvedFeed) ?? URL(string: AppUpdateDefaults.feedURLString)!

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: cfg)

        // When a verified update is staged while monitoring, auto-install once the monitor hides.
        model.$state
            .map(\.shouldShowMonitor)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] showing in
                self?.handleMonitorVisibilityChanged(showing: showing)
            }
            .store(in: &cancellables)
    }

    public func start() {
        initialCheckTask?.cancel()
        initialCheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.checkForUpdates(manual: false)
        }

        periodicTimer?.invalidate()
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 4 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkForUpdates(manual: false)
            }
        }
    }

    public func stop() {
        initialCheckTask?.cancel()
        initialCheckTask = nil
        activeCheckTask?.cancel()
        activeCheckTask = nil
        idleInstallTask?.cancel()
        idleInstallTask = nil
        upToDateResetTask?.cancel()
        upToDateResetTask = nil
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    public func clearErrorIfNeeded() {
        if case .failed = phase {
            phase = .idle
        }
    }

    public func checkForUpdates(manual: Bool) {
        switch phase {
        case .checking, .downloading, .installing:
            return
        case .readyToInstall:
            return
        default:
            break
        }

        upToDateResetTask?.cancel()
        upToDateResetTask = nil
        activeCheckTask?.cancel()

        phase = .checking(manual: manual)
        activeCheckTask = Task { [weak self] in
            await self?.runCheck(manual: manual)
        }
    }

    public func openDownloadPage(for manifest: AppUpdateManifest) {
        let target = URL(string: manifest.downloadURL) ?? URL(string: AppUpdateDefaults.releasesPageURLString)
        if let target {
            NSWorkspace.shared.open(target)
        }
    }

    public func installAndRelaunch() {
        guard case .readyToInstall(let manifest, let stagedAppURL, let stagingDir) = phase else {
            return
        }
        guard let targetAppURL = currentWritableAppBundleURL() else {
            phase = .readOnlyAvailable(manifest: manifest)
            return
        }

        idleInstallTask?.cancel()
        idleInstallTask = nil

        // Preserve any Info.plist bridge settings into UserDefaults before swapping the bundle.
        BridgeSettingsMigrator.migratePlistToUserDefaultsIfNeeded()

        phase = .installing(version: manifest.version)

        // Brief pause so the popover renders "Installing..." before terminating.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self else { return }
            do {
                try self.spawnAtomicSwapAndRelaunch(
                    targetAppURL: targetAppURL,
                    stagedAppURL: stagedAppURL,
                    stagingDir: stagingDir
                )
                NSApp.terminate(nil)
            } catch {
                self.phase = .failed(
                    message: "Could not install update: \(error.localizedDescription)",
                    isVerificationFailure: false
                )
            }
        }
    }

    // MARK: - Private

    private func handleMonitorVisibilityChanged(showing: Bool) {
        if showing {
            idleInstallTask?.cancel()
            idleInstallTask = nil
            return
        }
        guard case .readyToInstall = phase else { return }
        scheduleIdleAutoInstall()
    }

    private func scheduleIdleAutoInstall() {
        idleInstallTask?.cancel()
        idleInstallTask = Task { [weak self] in
            // Calm grace period in case user immediately re-opens manual watch.
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self else { return }
            let showing = self.model?.state.shouldShowMonitor ?? false
            guard AppUpdateDecision.shouldAutoInstallNow(
                shouldShowMonitor: showing,
                isBundleWritable: self.currentWritableAppBundleURL() != nil
            ) else {
                return
            }
            self.installAndRelaunch()
        }
    }

    private func runCheck(manual: Bool) async {
        do {
            var req = URLRequest(url: feedURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("NanitMac/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw UpdaterError.network("Unexpected server response.")
            }
            if http.statusCode == 404 {
                finishUpToDate(manual: manual)
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                throw UpdaterError.network("Update server returned HTTP \(http.statusCode).")
            }

            let manifest = try AppUpdateManifest.decode(from: data)
            guard AppUpdateComparator.isNewer(
                manifest: manifest,
                currentVersion: currentVersion,
                currentBuild: currentBuild
            ) else {
                finishUpToDate(manual: manual)
                return
            }

            guard currentWritableAppBundleURL() != nil else {
                phase = .readOnlyAvailable(manifest: manifest)
                return
            }

            try await downloadAndStage(manifest: manifest, manual: manual)
        } catch is CancellationError {
            phase = .idle
        } catch let err as UpdaterError {
            handleError(err, manual: manual)
        } catch let urlErr as URLError {
            handleError(.network(Self.friendlyURLError(urlErr)), manual: manual)
        } catch {
            handleError(.network(error.localizedDescription), manual: manual)
        }
    }

    private func downloadAndStage(manifest: AppUpdateManifest, manual: Bool) async throws {
        guard let downloadURL = URL(string: manifest.downloadURL) else {
            throw UpdaterError.network("Invalid update download URL.")
        }

        phase = .downloading(version: manifest.version, progress: 0.05)

        var req = URLRequest(url: downloadURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (asyncBytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw UpdaterError.network("Download failed.")
        }

        let expectedBytes = http.expectedContentLength
        var zipData = Data()
        if expectedBytes > 0 {
            zipData.reserveCapacity(Int(expectedBytes))
        }

        var lastProgressUpdate = Date.distantPast
        for try await byte in asyncBytes {
            zipData.append(byte)
            if expectedBytes > 0 && zipData.count % 32_768 == 0 {
                let now = Date()
                if now.timeIntervalSince(lastProgressUpdate) >= 0.08 {
                    lastProgressUpdate = now
                    let pct = min(0.95, Double(zipData.count) / Double(expectedBytes))
                    phase = .downloading(version: manifest.version, progress: pct)
                }
            }
        }
        phase = .downloading(version: manifest.version, progress: 0.98)

        // Verify SHA-256 and Ed25519 signature before touching disk.
        let verifyResult = AppUpdateVerifier.verify(
            zipData: zipData,
            expectedSHA256Hex: manifest.sha256,
            signatureBase64: manifest.signature
        )
        if case .failure(let verifyErr) = verifyResult {
            throw UpdaterError.verification("\(verifyErr.localizedDescription) Kept v\(currentVersion).")
        }

        // Extract into a clean temporary staging directory.
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory
            .appendingPathComponent("NanitMac-Update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let zipFileURL = stagingDir.appendingPathComponent("NanitMac.zip")
        try zipData.write(to: zipFileURL, options: .atomic)

        let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        try await runDittoExtract(zipURL: zipFileURL, destinationDir: extractDir)

        guard let stagedAppURL = findAppBundle(in: extractDir) else {
            try? fm.removeItem(at: stagingDir)
            throw UpdaterError.verification("Archive did not contain a valid app bundle. Kept v\(currentVersion).")
        }

        // Confirm bundle identifier matches com.getmiara.nanitmac.
        let stagedPlistURL = stagedAppURL.appendingPathComponent("Contents/Info.plist")
        if let plistData = try? Data(contentsOf: stagedPlistURL),
           let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
           let bundleID = plist["CFBundleIdentifier"] as? String,
           bundleID != AppUpdateDefaults.bundleIdentifier {
            try? fm.removeItem(at: stagingDir)
            throw UpdaterError.verification("Bundle identifier mismatch. Kept v\(currentVersion).")
        }

        phase = .readyToInstall(manifest: manifest, stagedAppURL: stagedAppURL, stagingDir: stagingDir)

        let showingMonitor = model?.state.shouldShowMonitor ?? false
        if AppUpdateDecision.shouldAutoInstallNow(shouldShowMonitor: showingMonitor, isBundleWritable: true) {
            if manual {
                // User explicitly triggered check while idle: install promptly.
                installAndRelaunch()
            } else {
                // Quiet background update while idle: brief check then install cleanly.
                scheduleIdleAutoInstall()
            }
        }
    }

    private func finishUpToDate(manual: Bool) {
        if manual {
            phase = .upToDate
            upToDateResetTask?.cancel()
            upToDateResetTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                if self?.phase == .upToDate {
                    self?.phase = .idle
                }
            }
        } else {
            phase = .idle
        }
    }

    private func handleError(_ err: UpdaterError, manual: Bool) {
        if !manual {
            // Keep background failures completely quiet.
            phase = .idle
            return
        }
        switch err {
        case .network(let msg):
            phase = .failed(message: msg, isVerificationFailure: false)
        case .verification(let msg):
            phase = .failed(message: msg, isVerificationFailure: true)
        }
    }

    private func currentWritableAppBundleURL() -> URL? {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return nil }
        let parentDir = bundleURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else { return nil }
        // Never attempt to overwrite a read-only mounted DMG volume.
        if bundleURL.path.hasPrefix("/Volumes/") {
            return nil
        }
        return bundleURL
    }

    private func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            if let direct = items.first(where: { $0.pathExtension == "app" }) {
                return direct
            }
            for item in items {
                if let sub = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil),
                   let nested = sub.first(where: { $0.pathExtension == "app" }) {
                    return nested
                }
            }
        }
        return nil
    }

    private func runDittoExtract(zipURL: URL, destinationDir: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            proc.arguments = ["-xk", zipURL.path, destinationDir.path]
            proc.terminationHandler = { process in
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: UpdaterError.verification("Could not extract update archive."))
                }
            }
            do {
                try proc.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private func spawnAtomicSwapAndRelaunch(
        targetAppURL: URL,
        stagedAppURL: URL,
        stagingDir: URL
    ) throws {
        let script = """
        PID="$PARENT_PID"
        i=0
        while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 100 ]; do
          sleep 0.1
          i=$((i + 1))
        done

        BACKUP="${TARGET_APP}.backup.$$"
        rm -rf "$BACKUP"
        if mv "$TARGET_APP" "$BACKUP"; then
          if mv "$STAGED_APP" "$TARGET_APP"; then
            xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
            rm -rf "$BACKUP" "$STAGING_DIR"
            open -n "$TARGET_APP" --args --background
            exit 0
          else
            mv "$BACKUP" "$TARGET_APP" 2>/dev/null || true
          fi
        fi
        rm -rf "$STAGING_DIR"
        open -n "$TARGET_APP" --args --background
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script]
        var env = ProcessInfo.processInfo.environment
        env["PARENT_PID"] = String(ProcessInfo.processInfo.processIdentifier)
        env["TARGET_APP"] = targetAppURL.path
        env["STAGED_APP"] = stagedAppURL.path
        env["STAGING_DIR"] = stagingDir.path
        proc.environment = env
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    private static func friendlyURLError(_ err: URLError) -> String {
        switch err.code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "No internet connection."
        case .timedOut:
            return "Update check timed out."
        case .cannotFindHost, .cannotConnectToHost:
            return "Update server unreachable."
        default:
            return err.localizedDescription
        }
    }
}

private enum UpdaterError: Error {
    case network(String)
    case verification(String)
}
