import CryptoKit
import Foundation
import XCTest
@testable import NanitMacCore

final class AppUpdateTests: XCTestCase {
    func testSemanticVersionParsingAndComparison() {
        XCTAssertEqual(SemanticVersion("1.0.3"), SemanticVersion(major: 1, minor: 0, patch: 3))
        XCTAssertEqual(SemanticVersion("v1.2.0"), SemanticVersion(major: 1, minor: 2, patch: 0))
        XCTAssertEqual(SemanticVersion("2.1"), SemanticVersion(major: 2, minor: 1, patch: 0))
        XCTAssertNil(SemanticVersion("not-a-version"))

        XCTAssertTrue(SemanticVersion("1.0.4")! > SemanticVersion("1.0.3")!)
        XCTAssertTrue(SemanticVersion("1.1.0")! > SemanticVersion("1.0.9")!)
        XCTAssertTrue(SemanticVersion("2.0.0")! > SemanticVersion("1.9.9")!)
        XCTAssertFalse(SemanticVersion("1.0.3")! > SemanticVersion("1.0.3")!)
    }

    func testUpdateComparatorChecksSemverThenBuildNumber() {
        let m1 = AppUpdateManifest(version: "1.0.4", build: 4, downloadURL: "https://example.com/a.zip", sha256: "abc", signature: "sig")
        XCTAssertTrue(AppUpdateComparator.isNewer(manifest: m1, currentVersion: "1.0.3", currentBuild: 4))
        XCTAssertFalse(AppUpdateComparator.isNewer(manifest: m1, currentVersion: "1.0.4", currentBuild: 4))
        XCTAssertTrue(AppUpdateComparator.isNewer(manifest: m1, currentVersion: "1.0.4", currentBuild: 3))
        XCTAssertFalse(AppUpdateComparator.isNewer(manifest: m1, currentVersion: "1.0.5", currentBuild: 1))
    }

    func testManifestDecoding() throws {
        let json = """
        {
          "version": "1.0.4",
          "build": 5,
          "download_url": "https://github.com/noahpresler/NanitMac/releases/download/v1.0.4/NanitMac-1.0.4.zip",
          "sha256": "deadbeef",
          "signature": "AAAA",
          "notes": "Auto-updates",
          "min_macos": "14.0",
          "published_at": "2026-12-27T04:15:00Z"
        }
        """.data(using: .utf8)!

        let manifest = try AppUpdateManifest.decode(from: json)
        XCTAssertEqual(manifest.version, "1.0.4")
        XCTAssertEqual(manifest.build, 5)
        XCTAssertEqual(manifest.minMacOS, "14.0")
        XCTAssertNotNil(manifest.publishedAt)
    }

    func testCryptoKitEd25519VerificationPassesAndRejectsTampering() throws {
        let privKey = Curve25519.Signing.PrivateKey()
        let pubB64 = privKey.publicKey.rawRepresentation.base64EncodedString()
        let payload = Data("fake-zip-archive-bytes".utf8)
        let hash = AppUpdateVerifier.sha256Hex(of: payload)
        let sig = try privKey.signature(for: payload).base64EncodedString()

        // Valid payload + hash + signature passes
        let ok = AppUpdateVerifier.verify(
            zipData: payload,
            expectedSHA256Hex: hash,
            signatureBase64: sig,
            publicKeyBase64: pubB64
        )
        if case .failure(let err) = ok {
            XCTFail("Expected verification success, got \(err)")
        }

        // Tampered bytes fail SHA-256
        let tampered = Data("tampered-zip-archive-bytes".utf8)
        let badHash = AppUpdateVerifier.verify(
            zipData: tampered,
            expectedSHA256Hex: hash,
            signatureBase64: sig,
            publicKeyBase64: pubB64
        )
        if case .failure(let err) = badHash {
            XCTAssertEqual(err, .sha256Mismatch)
        } else {
            XCTFail("Expected sha256Mismatch")
        }

        // Matching hash on tampered bytes but original signature fails Ed25519
        let tamperedHash = AppUpdateVerifier.sha256Hex(of: tampered)
        let badSig = AppUpdateVerifier.verify(
            zipData: tampered,
            expectedSHA256Hex: tamperedHash,
            signatureBase64: sig,
            publicKeyBase64: pubB64
        )
        if case .failure(let err) = badSig {
            XCTAssertEqual(err, .invalidSignature)
        } else {
            XCTFail("Expected invalidSignature")
        }
    }

    func testAutoInstallGuardedByMonitorVisibilityAndWritability() {
        XCTAssertTrue(AppUpdateDecision.shouldAutoInstallNow(shouldShowMonitor: false, isBundleWritable: true))
        XCTAssertFalse(AppUpdateDecision.shouldAutoInstallNow(shouldShowMonitor: true, isBundleWritable: true))
        XCTAssertFalse(AppUpdateDecision.shouldAutoInstallNow(shouldShowMonitor: false, isBundleWritable: false))
        XCTAssertFalse(AppUpdateDecision.shouldAutoInstallNow(shouldShowMonitor: true, isBundleWritable: false))
    }
}
