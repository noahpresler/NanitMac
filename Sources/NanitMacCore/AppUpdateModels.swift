import CryptoKit
import Foundation

public enum AppUpdateDefaults {
    public static let feedURLString = "https://github.com/noahpresler/NanitMac/releases/latest/download/latest.json"
    public static let releasesPageURLString = "https://github.com/noahpresler/NanitMac/releases/latest"
    public static let publicKeyBase64 = "0rS3Q390hkNN0NtzCrjf5Tb8w0RDsrzF3FaDU1yFylw="
    public static let bundleIdentifier = "com.getmiara.nanitmac"
}

public struct SemanticVersion: Equatable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
    }

    public init?(_ raw: String) {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^[vV]"#, with: "", options: .regularExpression)
            .split(separator: "-", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        let parts = cleaned.split(separator: ".")
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        let nums = parts.compactMap { Int($0) }
        guard nums.count == parts.count else { return nil }
        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

public struct AppUpdateManifest: Codable, Equatable, Sendable {
    public let version: String
    public let build: Int
    public let downloadURL: String
    public let sha256: String
    public let signature: String
    public let notes: String?
    public let minMacOS: String?
    public let publishedAt: Date?

    enum CodingKeys: String, CodingKey {
        case version
        case build
        case downloadURL = "download_url"
        case sha256
        case signature
        case notes
        case minMacOS = "min_macos"
        case publishedAt = "published_at"
    }

    public init(
        version: String,
        build: Int,
        downloadURL: String,
        sha256: String,
        signature: String,
        notes: String? = nil,
        minMacOS: String? = nil,
        publishedAt: Date? = nil
    ) {
        self.version = version
        self.build = build
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.signature = signature
        self.notes = notes
        self.minMacOS = minMacOS
        self.publishedAt = publishedAt
    }

    public static func decode(from data: Data) throws -> AppUpdateManifest {
        try BridgeJSONDecoder.make().decode(AppUpdateManifest.self, from: data)
    }
}

public enum AppUpdateComparator {
    /// Returns true if `manifest` represents a newer release than `(currentVersion, currentBuild)`.
    public static func isNewer(
        manifest: AppUpdateManifest,
        currentVersion: String,
        currentBuild: Int
    ) -> Bool {
        if let incoming = SemanticVersion(manifest.version),
           let current = SemanticVersion(currentVersion) {
            if incoming != current {
                return incoming > current
            }
        }
        return manifest.build > currentBuild
    }
}

public enum UpdateVerificationError: Error, Equatable, LocalizedError, Sendable {
    case invalidPublicKey
    case invalidSignatureEncoding
    case sha256Mismatch
    case invalidSignature

    public var errorDescription: String? {
        switch self {
        case .invalidPublicKey:
            return "Invalid update signing key."
        case .invalidSignatureEncoding:
            return "Malformed update signature."
        case .sha256Mismatch:
            return "Download checksum did not match."
        case .invalidSignature:
            return "Signature did not match."
        }
    }
}

public enum AppUpdateVerifier {
    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func verify(
        zipData: Data,
        expectedSHA256Hex: String,
        signatureBase64: String,
        publicKeyBase64: String = AppUpdateDefaults.publicKeyBase64
    ) -> Result<Void, UpdateVerificationError> {
        let actualHash = sha256Hex(of: zipData)
        let normalizedExpected = expectedSHA256Hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard actualHash == normalizedExpected else {
            return .failure(.sha256Mismatch)
        }

        guard let pubKeyData = Data(base64Encoded: publicKeyBase64),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyData) else {
            return .failure(.invalidPublicKey)
        }

        guard let sigData = Data(base64Encoded: signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .failure(.invalidSignatureEncoding)
        }

        guard publicKey.isValidSignature(sigData, for: zipData) else {
            return .failure(.invalidSignature)
        }

        return .success(())
    }
}

public enum AppUpdateDecision {
    /// Quiet background install is only allowed when neither a nap nor manual watch is active
    /// and the running `.app` bundle resides in a writable directory.
    public static func shouldAutoInstallNow(shouldShowMonitor: Bool, isBundleWritable: Bool) -> Bool {
        !shouldShowMonitor && isBundleWritable
    }
}
