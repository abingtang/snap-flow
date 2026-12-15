import AppKit
import XCTest
@testable import SnapFlow

@MainActor
final class FinderMenuTests: XCTestCase {
    func testValidFilenames() {
        for name in ["notes.md", ".env", "Makefile", "a b.txt", "...", "  padded.txt  ", "colon:name"] {
            XCTAssertTrue(FinderMenuPaths.isValidFilename(name), name)
        }
        for name in ["", "   ", "\n", ".", "..", " .. ", "/", "a/b", "../x", "/etc/hosts"] {
            XCTAssertFalse(FinderMenuPaths.isValidFilename(name), name)
        }
    }

    func testUnusedFilename() throws {
        let directory = try makeTempFolder()
        func touch(_ name: String) {
            FileManager.default.createFile(
                atPath: (directory as NSString).appendingPathComponent(name),
                contents: nil
            )
        }
        XCTAssertEqual(FinderMenuPaths.unusedFilename("notes.md", in: directory), "notes.md")
        touch("notes.md")
        XCTAssertEqual(FinderMenuPaths.unusedFilename("notes.md", in: directory), "notes 2.md")
        touch("notes 2.md")
        XCTAssertEqual(FinderMenuPaths.unusedFilename("notes.md", in: directory), "notes 3.md")
        touch("Makefile")
        XCTAssertEqual(FinderMenuPaths.unusedFilename("Makefile", in: directory), "Makefile 2")
        touch(".env")
        XCTAssertEqual(FinderMenuPaths.unusedFilename(".env", in: directory), ".env 2")
        try FileManager.default.createSymbolicLink(
            atPath: directory + "/link.txt",
            withDestinationPath: directory + "/missing"
        )
        XCTAssertEqual(FinderMenuPaths.unusedFilename("link.txt", in: directory), "link 2.txt")
    }

    func testAppleScriptStringRoundTrip() {
        let names = ["/plain", #"/say "hi""#, #"/back\slash"#, #"/\""#, #"/x" & "y"#, #"/\" & "y"#, "/tab\there", "/ü 😀"]
        for name in names {
            var error: NSDictionary?
            let result = NSAppleScript(source: "return " + FinderMenuPaths.appleScriptString(name))?
                .executeAndReturnError(&error)
            XCTAssertEqual(result?.stringValue, name, "\(name) error: \(String(describing: error))")
        }
    }

    func testTerminalLaunchKeepsTheDirectoryIntact() {
        let directory = #"/Users/me/"odd" folder & co #1+2=3%"#
        for terminal in FinderMenuTerminals.all {
            switch terminal.launch {
            case .openFolder:
                break
            case .arguments:
                XCTAssertTrue(
                    FinderMenuTerminals.launchArguments(id: terminal.id, directory: directory).contains(directory),
                    terminal.name
                )
            case .link:
                let url = FinderMenuTerminals.launchURL(id: terminal.id, directory: directory)
                let path = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                    .queryItems?.first { $0.name == "path" }?.value
                XCTAssertEqual(path, directory, terminal.name)
            }
        }
        XCTAssertEqual(FinderMenuTerminals.all.last?.id, "com.apple.Terminal")
    }

    func testFolderForLink() throws {
        let root = try makeTempFolder()
        let sub = root + "/sub folder"
        let app = root + "/Some.app"
        try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: sub + "/file.txt", contents: nil)
        try FileManager.default.createDirectory(atPath: app + "/Contents", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: app + "/Info.plist", contents: nil)
        try FileManager.default.createSymbolicLink(atPath: root + "/Alias.app", withDestinationPath: app)

        XCTAssertEqual(FinderMenuActions.folder(for: sub), sub)
        XCTAssertEqual(FinderMenuActions.folder(for: sub + "/"), sub)
        XCTAssertEqual(FinderMenuActions.folder(for: root + "/sub folder/../sub folder"), sub)
        XCTAssertEqual(FinderMenuActions.folder(for: sub + "/file.txt"), sub)
        XCTAssertEqual(FinderMenuActions.folder(for: app), root)
        XCTAssertEqual(FinderMenuActions.folder(for: root + "/Alias.app"), root)
        XCTAssertEqual(FinderMenuActions.folder(for: app + "/Info.plist"), nil)
        XCTAssertNil(FinderMenuActions.folder(for: root + "/missing"))
        XCTAssertNil(FinderMenuActions.folder(for: ""))
        let previous = FileManager.default.currentDirectoryPath
        FileManager.default.changeCurrentDirectoryPath(root)
        defer { FileManager.default.changeCurrentDirectoryPath(previous) }
        XCTAssertNil(FinderMenuActions.folder(for: "sub folder"))
    }

    func testFileKindsAndOfficePackages() throws {
        XCTAssertEqual(
            FinderMenuFileKinds.quick.map(\.id),
            ["txt", "rtf", "xml", "docx", "xlsx", "pptx", "wps", "et", "dps"]
        )
        XCTAssertEqual(
            FinderMenuFileKinds.all.map(\.ext),
            ["txt", "rtf", "xml", "docx", "xlsx", "pptx", "wps", "et", "dps", "pages", "numbers", "key", "ai", "psd", "md"]
        )
        XCTAssertNil(FinderMenuFileKinds.kind(id: "sh"))
        XCTAssertNil(FinderMenuFileKinds.kind(id: "../docx"))
        XCTAssertEqual(FinderMenuFileKinds.defaultFilename(ext: "txt", language: "zh-Hans"), "未命名.txt")
        XCTAssertEqual(FinderMenuFileKinds.defaultFilename(ext: "docx", language: "en"), "Untitled.docx")

        let rtf = FinderMenuFileContent.bytes(for: try XCTUnwrap(FinderMenuFileKinds.kind(id: "rtf")))
        XCTAssertTrue(String(data: rtf, encoding: .utf8)?.contains("rtf1") == true)
        for id in ["docx", "xlsx", "pptx"] {
            let kind = try XCTUnwrap(FinderMenuFileKinds.kind(id: id))
            let data = FinderMenuFileContent.bytes(for: kind)
            XCTAssertEqual([UInt8](data.prefix(2)), [0x50, 0x4B], id)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("snapflow-\(id)-\(UUID().uuidString).\(kind.ext)")
            try data.write(to: url)
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            task.arguments = ["-t", url.path]
            try task.run()
            task.waitUntilExit()
            XCTAssertEqual(task.terminationStatus, 0, id)
        }
    }

    func testFinderExtensionElectionParse() {
        let id = "app.snapflow.mac.findersync"
        XCTAssertEqual(
            FinderMenuExtensionElection.parse(pluginkitOutput: "+    \(id)(0.0.8)\n"),
            .enabled
        )
        XCTAssertEqual(
            FinderMenuExtensionElection.parse(pluginkitOutput: "-    \(id)(0.0.8)\n"),
            .disabled
        )
        XCTAssertEqual(
            FinderMenuExtensionElection.parse(pluginkitOutput: "     \(id)(0.0.8)\n"),
            .notElected
        )
        XCTAssertNil(FinderMenuExtensionElection.parse(pluginkitOutput: ""))
        XCTAssertNil(FinderMenuExtensionElection.parse(pluginkitOutput: "+    other.bundle(1)\n"))
    }

    func testResidentTypesFollowSettingsAndCustomExtensions() {
        let suiteName = "SnapFlow.FinderMenuTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(
            FinderMenuStore.residentTypes(defaults: defaults).map(\.ext),
            ["txt", "rtf", "xml", "docx", "xlsx", "pptx", "wps", "et", "dps"]
        )
        XCTAssertNil(defaults.object(forKey: "finderMenu.residentFileTypes"))

        FinderMenuStore.setResidentBuiltin("txt", false, defaults: defaults)
        XCTAssertFalse(FinderMenuStore.isResidentBuiltin("txt", defaults: defaults))
        FinderMenuStore.setResidentBuiltin("pages", true, defaults: defaults)
        XCTAssertEqual(
            FinderMenuStore.residentTypes(defaults: defaults).map(\.ext),
            ["rtf", "xml", "docx", "xlsx", "pptx", "wps", "et", "dps", "pages"]
        )

        defaults.set(["nope", "md", "md"], forKey: "finderMenu.residentFileTypes")
        XCTAssertEqual(FinderMenuStore.residentTypes(defaults: defaults).map(\.ext), ["md"])

        for kind in FinderMenuFileKinds.all {
            FinderMenuStore.setResidentBuiltin(kind.id, kind.quick, defaults: defaults)
        }
        XCTAssertNil(defaults.object(forKey: "finderMenu.residentFileTypes"))

        XCTAssertEqual(FinderMenuStore.addCustomFileType(" JSON ", defaults: defaults), .added)
        XCTAssertEqual(FinderMenuStore.addCustomFileType(".json", defaults: defaults), .alreadyListed)
        XCTAssertEqual(FinderMenuStore.addCustomFileType("txt", defaults: defaults), .alreadyListed)
        XCTAssertEqual(FinderMenuStore.addCustomFileType("../json", defaults: defaults), .invalid)
        XCTAssertEqual(FinderMenuStore.addCustomFileType("a b", defaults: defaults), .invalid)
        XCTAssertEqual(FinderMenuStore.addCustomFileType("", defaults: defaults), .invalid)

        let custom = FinderMenuStore.customFileTypes(defaults: defaults)
        XCTAssertEqual(custom.map(\.ext), ["json"])
        XCTAssertEqual(custom.map(\.resident), [true])
        let resident = FinderMenuStore.residentTypes(defaults: defaults)
        XCTAssertEqual(resident.last?.ext, "json")
        XCTAssertEqual(resident.last?.id, custom[0].id)
        XCTAssertEqual(Array(FinderMenuStore.formatTypes(defaults: defaults).map(\.ext).suffix(1)), ["json"])
        FinderMenuStore.setCustomResident(custom[0].id, false, defaults: defaults)
        XCTAssertFalse(FinderMenuStore.residentTypes(defaults: defaults).contains { $0.ext == "json" })
        XCTAssertTrue(FinderMenuStore.formatTypes(defaults: defaults).contains { $0.ext == "json" })
        FinderMenuStore.setCustomResident(custom[0].id, true, defaults: defaults)
        XCTAssertEqual(FinderMenuStore.residentTypes(defaults: defaults).last?.ext, "json")
        XCTAssertEqual(FinderMenuStore.creatable(id: custom[0].id, defaults: defaults)?.ext, "json")
        XCTAssertEqual(FinderMenuStore.creatable(id: "docx", defaults: defaults)?.ext, "docx")
        XCTAssertNil(FinderMenuStore.creatable(id: "json", defaults: defaults))
        XCTAssertNil(FinderMenuStore.creatable(id: "../json", defaults: defaults))

        FinderMenuStore.removeCustomFileType(id: custom[0].id, defaults: defaults)
        XCTAssertTrue(FinderMenuStore.customFileTypes(defaults: defaults).isEmpty)
        XCTAssertNil(defaults.object(forKey: "finderMenu.customFileTypes"))

        defaults.set([["id": "legacy", "ext": "csv"]], forKey: "finderMenu.customFileTypes")
        XCTAssertEqual(FinderMenuStore.customFileTypes(defaults: defaults).map(\.resident), [true])
        XCTAssertEqual(FinderMenuStore.residentTypes(defaults: defaults).last?.ext, "csv")

        defaults.set([["id": "custom", "ext": "../x"]], forKey: "finderMenu.customFileTypes")
        XCTAssertTrue(FinderMenuStore.customFileTypes(defaults: defaults).isEmpty)
        defaults.set([["id": "txt", "ext": "json"]], forKey: "finderMenu.customFileTypes")
        XCTAssertTrue(FinderMenuStore.customFileTypes(defaults: defaults).isEmpty)
    }

    func testTypeLinkCarriesKindID() {
        let url = FinderMenuStore.actionURL(action: "newfile", path: "/tmp/folder", type: "docx")
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
        XCTAssertEqual(items?.first { $0.name == "type" }?.value, "docx")
        XCTAssertNil(items?.first { $0.name == "template" })
        XCTAssertFalse(url?.absoluteString.contains("未命名") ?? true)
    }

    func testTemplateLinkCarriesIDNotFilename() {
        let url = FinderMenuStore.actionURL(action: "newfile", path: "/tmp/notes", template: "abc")
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
        XCTAssertEqual(items?.first { $0.name == "template" }?.value, "abc")
        XCTAssertFalse(url?.absoluteString.contains("notes.md") ?? true)
        XCTAssertEqual(url?.scheme, FinderMenuStore.urlScheme)
        XCTAssertEqual(url?.host, "newfile")
    }

    func testEditorAllowList() {
        XCTAssertTrue(FinderMenuEditors.allows(nil))
        XCTAssertTrue(FinderMenuEditors.allows("com.apple.dt.Xcode"))
        XCTAssertFalse(FinderMenuEditors.allows("com.apple.Terminal"))
        XCTAssertFalse(FinderMenuEditors.allows("com.example.not-an-editor"))
    }

    func testTemplateRoundTripAndHiddenDefaults() {
        let suiteName = "SnapFlow.FinderMenuTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(FinderMenuStore.isHidden("copy-name", defaults: defaults))
        XCTAssertFalse(FinderMenuStore.isHidden("copy-path", defaults: defaults))
        FinderMenuStore.setHidden("copy-name", false, defaults: defaults)
        XCTAssertFalse(FinderMenuStore.isHidden("copy-name", defaults: defaults))
        FinderMenuStore.setHidden("copy-name", true, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: "finderMenu.hide.copy-name"))

        FinderMenuStore.saveTemplate(filename: "notes.md", defaults: defaults)
        FinderMenuStore.saveTemplate(filename: "notes.md", defaults: defaults)
        FinderMenuStore.saveTemplate(filename: "../x", defaults: defaults)
        let saved = FinderMenuStore.templates(defaults: defaults)
        XCTAssertEqual(saved.map(\.filename), ["notes.md"])
        XCTAssertEqual(FinderMenuStore.template(id: saved[0].id, defaults: defaults)?.filename, "notes.md")
        FinderMenuStore.removeTemplate(id: saved[0].id, defaults: defaults)
        XCTAssertTrue(FinderMenuStore.templates(defaults: defaults).isEmpty)
    }

    func testInitialBytesMatchTypedFilenameExtension() {
        let docx = FinderMenuActions.initialBytes(forFilename: "Report.DOCX")
        XCTAssertEqual([UInt8](docx.prefix(2)), [0x50, 0x4B])

        let xlsx = FinderMenuActions.initialBytes(forFilename: "sheet.xlsx")
        XCTAssertEqual([UInt8](xlsx.prefix(2)), [0x50, 0x4B])

        let rtf = FinderMenuActions.initialBytes(forFilename: "note.rtf")
        XCTAssertTrue(String(data: rtf, encoding: .utf8)?.contains("rtf1") == true)

        let xml = FinderMenuActions.initialBytes(forFilename: "config.xml")
        XCTAssertTrue(String(data: xml, encoding: .utf8)?.hasPrefix("<?xml") == true)

        for plain in ["notes.txt", "README.md", "data.json", "Makefile", ".env"] {
            XCTAssertTrue(FinderMenuActions.initialBytes(forFilename: plain).isEmpty, plain)
        }
    }

    private func makeTempFolder() throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapflow-finder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url.path
    }
}
