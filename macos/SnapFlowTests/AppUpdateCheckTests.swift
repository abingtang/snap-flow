import XCTest
@testable import SnapFlow

final class AppUpdateCheckTests: XCTestCase {
    func testSemanticVersionParsesPrefixAndPrerelease() {
        XCTAssertEqual(AppSemanticVersion(string: "v0.0.4"), AppSemanticVersion(string: "0.0.4"))
        XCTAssertEqual(AppSemanticVersion(string: "1.2")?.description, "1.2.0")
        XCTAssertEqual(AppSemanticVersion(string: "1.2.3-beta")?.description, "1.2.3")
        XCTAssertNil(AppSemanticVersion(string: ""))
        XCTAssertNil(AppSemanticVersion(string: "latest"))
    }

    func testSemanticVersionComparesNumerically() {
        XCTAssertTrue(AppSemanticVersion(string: "0.0.3")! < AppSemanticVersion(string: "0.0.4")!)
        XCTAssertTrue(AppSemanticVersion(string: "9.0.0")! < AppSemanticVersion(string: "10.0.0")!)
        XCTAssertFalse(AppSemanticVersion(string: "0.0.4")! < AppSemanticVersion(string: "0.0.4")!)
        XCTAssertTrue(AppSemanticVersion(string: "0.0.5")! > AppSemanticVersion(string: "0.0.4")!)
    }

    func testEvaluateReportsAvailableAndUpToDate() throws {
        let manifest = try AppUpdateManifestParser.parse(
            data: Self.validJSON(version: "0.0.5"),
            contentType: "application/json"
        )

        let available = try AppUpdateEvaluator.evaluate(currentVersion: "0.0.4", manifest: manifest)
        XCTAssertEqual(available, .available(manifest))

        let current = try AppUpdateEvaluator.evaluate(currentVersion: "0.0.5", manifest: manifest)
        XCTAssertEqual(current, .upToDate(latest: "0.0.5"))

        let newerLocal = try AppUpdateEvaluator.evaluate(currentVersion: "0.0.6", manifest: manifest)
        XCTAssertEqual(newerLocal, .upToDate(latest: "0.0.5"))
    }

    func testParseRejectsHTMLAndInsecureDownloadURL() {
        XCTAssertThrowsError(
            try AppUpdateManifestParser.parse(
                data: Data("<!DOCTYPE html><html></html>".utf8),
                contentType: "text/html; charset=utf-8"
            )
        ) { error in
            XCTAssertEqual(error as? AppUpdateCheckError, .invalidResponse)
        }

        XCTAssertThrowsError(
            try AppUpdateManifestParser.parse(
                data: Self.validJSON(version: "0.0.5", downloadURL: "http://zeycode.cn/snapflow/a.dmg"),
                contentType: "application/json"
            )
        ) { error in
            XCTAssertEqual(error as? AppUpdateCheckError, .invalidManifest)
        }
    }

    func testSuggestedInstallerNameUsesVersionAndExtension() {
        XCTAssertEqual(
            AppUpdateInstaller.suggestedFileName(
                version: "0.0.5",
                downloadURL: URL(string: "https://zeycode.cn/snapflow/downloads/latest/SnapFlow-arm64.dmg")!
            ),
            "SnapFlow-0.0.5-arm64.dmg"
        )
        XCTAssertEqual(
            AppUpdateInstaller.suggestedFileName(
                version: "0.0.5",
                downloadURL: URL(string: "https://zeycode.cn/snapflow/downloads/latest/SnapFlow-arm64.zip")!
            ),
            "SnapFlow-0.0.5-arm64.zip"
        )
    }

    func testMountPointReadsHdiutilPlist() throws {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>system-entities</key>
            <array>
                <dict>
                    <key>dev-entry</key>
                    <string>/dev/disk4</string>
                </dict>
                <dict>
                    <key>dev-entry</key>
                    <string>/dev/disk4s2</string>
                    <key>mount-point</key>
                    <string>/Volumes/SnapFlow 0.0.6</string>
                </dict>
            </array>
        </dict>
        </plist>
        """
        let point = try AppUpdateInstaller.mountPoint(fromAttachPlist: Data(plist.utf8))
        XCTAssertEqual(point, "/Volumes/SnapFlow 0.0.6")
    }

    func testFindSnapFlowAppAcceptsMatchingBundleID() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapFlow-find-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("SnapFlow.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let plistData = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "app.snapflow.mac"],
            format: .xml,
            options: 0
        )
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        XCTAssertEqual(
            AppUpdateInstaller.findSnapFlowApp(in: root)?.path,
            app.path
        )
        XCTAssertTrue(AppUpdateInstaller.isSnapFlowApp(at: app))
    }

    func testCancelledIsDistinctFromDownloadAndInstallFailure() {
        XCTAssertNotEqual(AppUpdateCheckError.cancelled, .downloadFailed)
        XCTAssertNotEqual(AppUpdateCheckError.cancelled, .checksumMismatch)
        XCTAssertNotEqual(AppUpdateCheckError.cancelled, .installFailed)
        XCTAssertNotEqual(AppUpdateCheckError.installNotWritable, .installPackageUnreadable)
        XCTAssertNotEqual(AppUpdateCheckError.installHelperFailed, .installFailed)
    }

    func testCanReplaceAppRequiresWritableDestinationOrParent() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapFlow-writable-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }

        let dest = root.appendingPathComponent("SnapFlow.app")
        XCTAssertTrue(AppUpdateInstaller.canReplaceApp(at: dest))

        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        XCTAssertTrue(AppUpdateInstaller.canReplaceApp(at: dest))

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dest.path)
        XCTAssertFalse(AppUpdateInstaller.canReplaceApp(at: dest))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        try FileManager.default.removeItem(at: dest)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        XCTAssertFalse(AppUpdateInstaller.canReplaceApp(at: dest))
    }

    func testStagedAppRejectsUnsupportedPackage() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SnapFlow-not-an-installer.txt")
        XCTAssertThrowsError(try AppUpdateInstaller.stagedApp(fromPackage: url)) { error in
            XCTAssertEqual(error as? AppUpdateCheckError, .installPackageUnreadable)
        }
    }

    func testMountPointRejectsPlistWithoutMount() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>system-entities</key>
            <array>
                <dict>
                    <key>dev-entry</key>
                    <string>/dev/disk4</string>
                </dict>
            </array>
        </dict>
        </plist>
        """
        XCTAssertThrowsError(
            try AppUpdateInstaller.mountPoint(fromAttachPlist: Data(plist.utf8))
        ) { error in
            XCTAssertEqual(error as? AppUpdateCheckError, .installPackageUnreadable)
        }
    }

    func testVerifySHA256AcceptsMatchingHashAndRejectsMismatch() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapFlow-update-hash-\(UUID().uuidString).dmg")
        let payload = Data("snapflow-update".utf8)
        try payload.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        try AppUpdateInstaller.verifySHA256(
            fileURL: fileURL,
            expected: "A3C677B004897B89DA3B504068446C3114F3FBEC2F840641121FA05A9FC9F384"
        )
        XCTAssertThrowsError(
            try AppUpdateInstaller.verifySHA256(fileURL: fileURL, expected: "00")
        ) { error in
            XCTAssertEqual(error as? AppUpdateCheckError, .checksumMismatch)
        }
    }

    func testParseAcceptsOptionalFieldsAndHTTPSDownload() throws {
        let manifest = try AppUpdateManifestParser.parse(
            data: Self.validJSON(version: "0.0.4", includeOptionals: true),
            contentType: "application/json; charset=utf-8"
        )
        XCTAssertEqual(manifest.version, "0.0.4")
        XCTAssertEqual(manifest.build, "4")
        XCTAssertEqual(manifest.minOS, "15.0")
        XCTAssertEqual(manifest.notes, "修复若干问题")
        XCTAssertEqual(manifest.notesURL?.absoluteString, "https://zeycode.cn/snapflow/changelog.html")
        XCTAssertEqual(
            manifest.downloadURL.absoluteString,
            "https://zeycode.cn/snapflow/downloads/latest/SnapFlow-arm64.dmg"
        )
        XCTAssertFalse(manifest.mandatory)
    }

    private static func validJSON(
        version: String,
        downloadURL: String = "https://zeycode.cn/snapflow/downloads/latest/SnapFlow-arm64.dmg",
        includeOptionals: Bool = false
    ) -> Data {
        if includeOptionals {
            return Data(
                """
                {
                  "version": "\(version)",
                  "build": "4",
                  "minOS": "15.0",
                  "publishedAt": "2026-08-18T06:00:00Z",
                  "notes": "修复若干问题",
                  "notesURL": "https://zeycode.cn/snapflow/changelog.html",
                  "downloadURL": "\(downloadURL)",
                  "mandatory": false
                }
                """.utf8
            )
        }
        return Data(
            """
            {"version":"\(version)","downloadURL":"\(downloadURL)"}
            """.utf8
        )
    }
}
