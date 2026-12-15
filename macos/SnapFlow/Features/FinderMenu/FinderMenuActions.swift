import AppKit
import ApplicationServices
import os
import Security
import UniformTypeIdentifiers

/// 处理访达扩展发来的 `snapflow-finder://` 链接。
///
/// 任何应用都能打开这个链接。打开别人指定的文件夹里的终端，可能跑到那个目录里的脚本，
/// 所以只接受本包内扩展的签名。改编自 nikgrbn/finder-menu（MIT）。
@MainActor
enum FinderMenuActions {
    private static let log = Logger(subsystem: FinderMenuStore.domain, category: "finder-menu")
    private static var activeSavePanel: NSSavePanel?
    private static var activeSaveAccessory: NewFileTemplateAccessory?
    private static var activeOpenPanel: NSOpenPanel?

    static func handle(_ urls: [URL], openSettings: () -> Void) {
        guard sentByOurExtension() else {
            log.notice("Ignored a snapflow-finder link that did not come from the Finder extension")
            return
        }
        for url in urls {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { continue }
            if components.host == "settings" {
                openSettings()
                continue
            }
            guard let path = components.queryItems?.first(where: { $0.name == "path" })?.value,
                  let directory = folder(for: path)
            else { continue }
            switch components.host {
            case "newfile":
                let templateID = components.queryItems?.first(where: { $0.name == "template" })?.value
                let typeID = components.queryItems?.first(where: { $0.name == "type" })?.value
                if let templateID {
                    guard let template = FinderMenuStore.template(id: templateID) else { continue }
                    let name = FinderMenuPaths.unusedFilename(template.filename, in: directory)
                    writeNewFile(
                        at: URL(fileURLWithPath: (directory as NSString).appendingPathComponent(name)),
                        bytes: initialBytes(forFilename: name),
                        overwrite: false,
                        tags: [],
                        saveAsTemplate: false
                    )
                } else if let typeID {
                    guard let choice = FinderMenuStore.creatable(id: typeID) else { continue }
                    let name = FinderMenuPaths.unusedFilename(
                        FinderMenuFileKinds.defaultFilename(ext: choice.ext, language: FinderMenuLanguage.code()),
                        in: directory
                    )
                    writeNewFile(
                        at: URL(fileURLWithPath: (directory as NSString).appendingPathComponent(name)),
                        bytes: bytes(for: choice),
                        overwrite: false,
                        tags: [],
                        saveAsTemplate: false
                    )
                } else {
                    newFileCustom(in: directory)
                }
            case "terminal":
                openTerminal(at: directory)
                return
            case "openwith":
                let appID = components.queryItems?.first(where: { $0.name == "app" })?.value
                guard FinderMenuEditors.allows(appID) else { continue }
                openFolder(directory, appID: appID)
                return
            case "up":
                goUp(from: directory)
            default:
                break
            }
        }
    }

    /// 用发送方的代码目录哈希对照包内扩展。对不上、或者发送方已经退出，就拒绝。
    private static func sentByOurExtension() -> Bool {
        guard let token = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(keySenderAuditTokenAttr))?.data,
            let ext = Bundle.main.builtInPlugInsURL?.appendingPathComponent(FinderMenuStore.appexName)
        else { return false }
        var sender: SecCode?
        var bundled: SecStaticCode?
        var info: CFDictionary?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: token] as CFDictionary, [], &sender) == errSecSuccess,
              let sender,
              SecStaticCodeCreateWithPath(ext as CFURL, [], &bundled) == errSecSuccess,
              let bundled,
              SecCodeCopySigningInformation(bundled, [], &info) == errSecSuccess,
              let cdhash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data,
              SecRequirementCreateWithString(
                "cdhash H\"\(cdhash.map { String(format: "%02x", $0) }.joined())\"" as CFString,
                [],
                &requirement
              ) == errSecSuccess,
              let requirement
        else { return false }
        return SecCodeCheckValidity(sender, [], requirement) == errSecSuccess
    }

    /// 只处理已经存在的绝对路径。文件和 `.app` 这类包解析到它外面的文件夹，不进入包内部。
    static func folder(for path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let path = (path as NSString).standardizingPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        let directory = isDirectory.boolValue && !isPackage(path) ? path : (path as NSString).deletingLastPathComponent
        return isPackage(directory) ? nil : directory
    }

    private static func isPackage(_ path: String) -> Bool {
        NSWorkspace.shared.isFilePackage(atPath: (path as NSString).resolvingSymlinksInPath)
    }

    private static func goUp(from directory: String) {
        let parent = (directory as NSString).deletingLastPathComponent
        if finderMayControl() {
            var error: NSDictionary?
            NSAppleScript(source: goUpScript(directory: directory, parent: parent))?.executeAndReturnError(&error)
            if error == nil { return }
            log.error("Go to parent folder failed: \(String(describing: error), privacy: .public)")
            guard appleEventNotPermitted(error) else { return }
        } else {
            log.error("Go to parent folder is not allowed to control Finder")
        }
        // 自动化被拒绝后系统不再弹窗。辅助功能已开启时，改按访达自己的「上层文件夹」快捷键。
        if goUpWithEnclosingFolderShortcut(from: directory) { return }
        explainFinderAutomation()
    }

    private static func goUpScript(directory: String, parent: String) -> String {
        """
        tell application "Finder"
            set dest to (POSIX file \(FinderMenuPaths.appleScriptString(parent)) as alias)
            repeat with w in Finder windows
                try
                    considering case
                        if POSIX path of (target of w as alias) is \(FinderMenuPaths.appleScriptString(directory + "/")) then
                            set target of w to dest
                            return
                        end if
                    end considering
                end try
            end repeat
            if (count of Finder windows) > 0 then set target of front Finder window to dest
        end tell
        """
    }

    /// 菜单栏应用直接跑脚本时，授权框可能出不来，并被记成拒绝。先查询；只有尚未决定时才提问。
    private static func finderMayControl() -> Bool {
        let current = finderAutomationStatus(ask: false)
        if current == noErr { return true }
        guard current == errAEEventWouldRequireUserConsent else { return false }
        let previous = NSApp.activationPolicy()
        if previous != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        defer {
            if previous != .regular {
                NSApp.setActivationPolicy(previous)
            }
        }
        let box = AutomationStatus()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            box.value = finderAutomationStatus(ask: true)
            semaphore.signal()
        }
        while semaphore.wait(timeout: .now()) == .timedOut {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return box.value == noErr
    }

    private nonisolated static func finderAutomationStatus(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        guard let descriptor = target.aeDesc else { return OSStatus(errAEEventNotPermitted) }
        return AEDeterminePermissionToAutomateTarget(
            descriptor,
            AEEventClass(typeWildCard),
            AEEventID(typeWildCard),
            ask
        )
    }

    private static func appleEventNotPermitted(_ error: NSDictionary?) -> Bool {
        guard let error else { return false }
        let number = error[NSAppleScript.errorNumber]
        if let number = number as? Int { return number == errAEEventNotPermitted }
        if let number = number as? String, let value = Int(number) { return value == errAEEventNotPermitted }
        return false
    }

    /// 访达菜单「前往 → 上层文件夹」是 ⌘↑。只在辅助功能已授权、并且访达到了前台时发送。
    private static func goUpWithEnclosingFolderShortcut(from directory: String) -> Bool {
        guard AXIsProcessTrusted(),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        else { return false }
        if let window = finderWindow(pid: finder.processIdentifier, showing: directory) {
            AXUIElementPerformAction(window, "AXRaise" as CFString)
        }
        finder.activate(options: [])
        let deadline = Date().addingTimeInterval(0.8)
        while !finder.isActive, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        guard finder.isActive else { return false }
        let source = CGEventSource(stateID: .combinedSessionState)
        let upArrow: CGKeyCode = 0x7E
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: upArrow, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: upArrow, keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private static func finderWindow(pid: pid_t, showing directory: String) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &value) == .success,
              let windows = value as? [AXUIElement]
        else { return nil }
        let wanted = URL(fileURLWithPath: directory).resolvingSymlinksInPath().standardizedFileURL.path
        for window in windows {
            var document: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, "AXDocument" as CFString, &document) == .success,
                  let text = document as? String,
                  folderPath(from: text) == wanted
            else { continue }
            return window
        }
        return nil
    }

    private static func folderPath(from document: String) -> String? {
        let url = document.hasPrefix("/") ? URL(fileURLWithPath: document) : URL(string: document)
        guard let url, url.isFileURL else { return nil }
        return url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func explainFinderAutomation() {
        let alert = NSAlert()
        alert.messageText = L10n.string("无法前往上层文件夹")
        alert.informativeText = L10n.string("请在系统设置的「隐私与安全性 → 自动化」中允许 SnapFlow 控制「访达」。")
        alert.addButton(withTitle: L10n.string("打开系统设置"))
        alert.addButton(withTitle: L10n.string("取消"))
        RunLoop.main.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated { NSApp.activate() }
        }
        guard alert.runModal() == .alertFirstButtonReturn,
              let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation")
        else { return }
        NSWorkspace.shared.open(url)
    }

    private final class AutomationStatus: @unchecked Sendable {
        var value: OSStatus = OSStatus(errAEEventNotPermitted)
    }

    private static func openTerminal(at directory: String) {
        let workspace = NSWorkspace.shared
        let preferred = [FinderMenuStore.chosenTerminal()].compactMap { $0 } + FinderMenuTerminals.all.map(\.id)
        for id in preferred {
            guard let app = workspace.urlForApplication(withBundleIdentifier: id) else { continue }
            switch FinderMenuTerminals.terminal(id: id)?.launch ?? .openFolder {
            case .openFolder:
                open(directory, withAppAt: app)
            case .link:
                guard let url = FinderMenuTerminals.launchURL(id: id, directory: directory) else { return }
                workspace.open(url)
            case .arguments:
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.arguments = FinderMenuTerminals.launchArguments(id: id, directory: directory)
                configuration.createsNewApplicationInstance = true
                workspace.openApplication(at: app, configuration: configuration)
            }
            return
        }
    }

    private static func openFolder(_ directory: String, appID: String?) {
        if let appID {
            open(directory, withAppAt: NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID))
            return
        }
        if let existing = activeOpenPanel {
            activeOpenPanel = nil
            existing.cancel(nil)
        }
        let panel = NSOpenPanel()
        panel.message = String(
            format: L10n.string("用以下应用打开「%@」："),
            (directory as NSString).lastPathComponent
        )
        panel.prompt = L10n.string("打开")
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        activeOpenPanel = panel
        panel.begin { response in
            if activeOpenPanel === panel {
                activeOpenPanel = nil
            }
            let app = response == .OK ? panel.url : nil
            open(directory, withAppAt: app)
        }
        AppActivation.bringToFront(panel)
    }

    private static func open(_ directory: String, withAppAt app: URL?) {
        guard let app else { return }
        NSWorkspace.shared.open(
            [URL(fileURLWithPath: directory, isDirectory: true)],
            withApplicationAt: app,
            configuration: NSWorkspace.OpenConfiguration()
        )
    }

    /// 自定义创建：非模态系统存储面板，由用户在文件名输入框自由指定后缀，仅保留「存为模板」。
    /// 使用 `begin` 而非 `runModal`，避免锁住应用模态事件循环导致期间无法正常调用截图。
    private static func newFileCustom(in directory: String) {
        if let existing = activeSavePanel {
            activeSavePanel = nil
            activeSaveAccessory = nil
            existing.cancel(nil)
        }

        let panel = NSSavePanel()
        panel.title = L10n.string("新建文件")
        panel.prompt = L10n.string("保存")
        panel.directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        panel.nameFieldStringValue = FinderMenuFileKinds.defaultFilename(ext: "txt", language: FinderMenuLanguage.code())
        panel.canCreateDirectories = true
        panel.showsTagField = true
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = true
        panel.allowedContentTypes = []

        let accessory = NewFileTemplateAccessory()
        panel.accessoryView = accessory.view
        // 存储面板会把附件控件改成大号，放进面板后再收回常规尺寸。
        accessory.useRegularControls()

        activeSavePanel = panel
        activeSaveAccessory = accessory

        panel.begin { response in
            let saveAsTemplate = accessory.saveAsTemplate
            if activeSavePanel === panel {
                activeSavePanel = nil
                activeSaveAccessory = nil
            }
            guard response == .OK, let url = panel.url else { return }
            writeNewFile(
                at: url,
                bytes: initialBytes(forFilename: url.lastPathComponent),
                overwrite: true,
                tags: panel.tagNames ?? [],
                saveAsTemplate: saveAsTemplate
            )
        }

        AppActivation.bringToFront(panel)
        DispatchQueue.main.async {
            guard activeSavePanel === panel else { return }
            accessory.useRegularControls()
        }
    }

    /// 按用户输入的文件名后缀匹配内置文档初始内容（如 Office/WPS/RTF/XML），其余创建空文件。
    static func initialBytes(forFilename filename: String) -> Data {
        let ext = (filename as NSString).pathExtension.lowercased()
        guard !ext.isEmpty,
              let kind = FinderMenuFileKinds.all.first(where: { $0.ext == ext })
        else {
            return Data()
        }
        return FinderMenuFileContent.bytes(for: kind)
    }

    private static func writeNewFile(
        at url: URL,
        bytes: Data,
        overwrite: Bool,
        tags: [String],
        saveAsTemplate: Bool
    ) {
        let name = url.lastPathComponent
        guard FinderMenuPaths.isValidFilename(name) else {
            showNewFileError(L10n.string("这不是有效的文件名。"))
            return
        }
        let directory = url.deletingLastPathComponent().path
        guard let folder = folder(for: directory),
              (folder as NSString).standardizingPath == (directory as NSString).standardizingPath
        else { return }
        do {
            try bytes.write(to: url, options: overwrite ? .atomic : .withoutOverwriting)
            if !tags.isEmpty {
                try? (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
            }
            if saveAsTemplate {
                FinderMenuStore.saveTemplate(filename: name)
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            showNewFileError(String(format: L10n.string("「%@」已存在。"), name))
        } catch {
            showNewFileError(L10n.string("无法在此处创建文件，可能没有权限。"))
        }
    }

    private static func bytes(for choice: FinderMenuCreatable) -> Data {
        switch choice {
        case .builtin(let kind):
            FinderMenuFileContent.bytes(for: kind)
        case .custom:
            Data()
        }
    }

    private static func showNewFileError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L10n.string("新建文件")
        alert.informativeText = message
        RunLoop.main.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated { NSApp.activate() }
        }
        alert.runModal()
    }
}

/// 存储面板底部的「存为模板」复选框（后缀由用户在上方文件名输入框自由输入）。
@MainActor
private final class NewFileTemplateAccessory: NSObject {
    private let saveBox = NSButton(checkboxWithTitle: L10n.string("存为模板"), target: nil, action: nil)
    let view = NSView()

    var saveAsTemplate: Bool { saveBox.state == .on }

    override init() {
        super.init()
        saveBox.translatesAutoresizingMaskIntoConstraints = false
        saveBox.setContentHuggingPriority(.required, for: .horizontal)
        saveBox.setContentCompressionResistancePriority(.required, for: .horizontal)
        // 根视图继续用 frame。关掉 translatesAutoresizingMaskIntoConstraints 后，存储面板会裁切这行。
        view.frame = NSRect(x: 0, y: 0, width: 320, height: 34)
        view.autoresizingMask = [.width]
        view.addSubview(saveBox)
        NSLayoutConstraint.activate([
            saveBox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            saveBox.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            saveBox.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
        ])
        useRegularControls()
    }

    /// 存储面板放入附件时会把控件改成大号，复选框会被撑高。
    func useRegularControls() {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .regular))
        saveBox.controlSize = .regular
        saveBox.font = font
        saveBox.cell?.controlSize = .regular
    }
}
