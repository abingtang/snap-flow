import AppKit
import FinderSync
import UniformTypeIdentifiers

/// 访达右键菜单。只画菜单、复制路径；建文件、开终端和移动窗口交给主应用。
/// 改编自 nikgrbn/finder-menu（MIT）。
@objc(SnapFlowFinderSync)
final class SnapFlowFinderSync: FIFinderSync, @unchecked Sendable {
    private var shouldDrawIcons = false
    // 仅缓存白名单内已安装的应用和 16pt 位图，短时复用，避免每次右键都查询和解码。
    @MainActor private var editors: [(index: Int, url: URL, icon: NSImage?)] = []
    @MainActor private var refreshEditorsAfter: TimeInterval = 0

    override init() {
        super.init()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(watchDrives(_:)), name: NSWorkspace.didMountNotification, object: nil)
        workspace.addObserver(self, selector: #selector(watchDrives(_:)), name: NSWorkspace.didUnmountNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(watchDrives(_:)),
            name: FinderMenuStore.otherDrivesChanged,
            object: nil
        )
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            performOnMain { self.updateRoots() }
        }
    }

    /// 访达只在这些根目录里询问菜单。除了启动磁盘，外置盘、磁盘映像和网络卷都要单独列出来。
    /// 列进去之后，启动盘以外的卷会在边栏显示本应用图标。这是系统行为。
    @objc private func watchDrives(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            performOnMain { self.updateRoots() }
        }
    }

    @MainActor
    private func updateRoots() {
        var roots = [URL(fileURLWithPath: "/")]
        if FinderMenuStore.showsOnOtherDrives() {
            let volumes = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: nil,
                options: .skipHiddenVolumes
            ) ?? []
            roots.append(contentsOf: volumes)
        }
        FIFinderSyncController.default().directoryURLs = Set(roots)
    }

    @MainActor
    private func isDriveRoot(_ url: URL) -> Bool {
        (FIFinderSyncController.default().directoryURLs ?? []).contains { $0.path == url.path }
    }

    nonisolated override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForContainer || menuKind == .contextualMenuForItems else { return nil }
        // macOS 27 在 XPC 队列上要菜单，不在主线程。assumeIsolated 会直接 SIGTRAP，菜单就消失。
        // NSMenu 不能穿过 assumeIsolated 的 Sendable 返回值。
        nonisolated(unsafe) var built: NSMenu?
        performOnMain { built = self.buildMenu() }
        return built
    }

    /// 访达的菜单回调和点击回调都走 XPC 队列。界面必须在主线程做，而且菜单要同步返回。
    private func performOnMain(_ body: @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated(body)
            }
        }
    }

    @MainActor
    private func buildMenu() -> NSMenu? {
        shouldDrawIcons = FinderMenuStore.showsMenuIcons() && !Self.isOpenOrSaveDialog()
        let menu = NSMenu(title: "")
        for item in FinderMenuStore.items where !FinderMenuStore.isHidden(item.id) {
            let entry = NSMenuItem(title: text(item.menuTitleKey), action: nil, keyEquivalent: "")
            switch item.id {
            case "new-file":
                entry.title = text("New File")
                entry.submenu = newFileMenu(FinderMenuStore.templates())
            case "terminal":
                entry.action = #selector(openTerminal(_:))
                entry.target = self
            case "open-with":
                entry.submenu = openWithMenu()
            case "copy-path":
                entry.action = #selector(copyPath(_:))
                entry.target = self
            case "copy-name":
                entry.action = #selector(copyName(_:))
                entry.target = self
            case "parent-folder":
                guard let directory = currentFolder, !isDriveRoot(directory) else { continue }
                entry.action = #selector(goUp(_:))
                entry.target = self
            default:
                continue
            }
            entry.image = symbol(item.symbol)
            menu.addItem(entry)
        }
        return menu.items.isEmpty ? nil : menu
    }

    /// 打开/存储对话框里，系统自己的菜单项没有图标。这里也不画，避免黑图标贴在深色菜单上。
    @MainActor
    private static func isOpenOrSaveDialog() -> Bool {
        guard let pointer = CGEvent(source: nil)?.location,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let clicked = windows.first { window in
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  layer <= NSWindow.Level.modalPanel.rawValue,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return false }
            return rect.contains(pointer)
        }
        guard let pid = clicked?[kCGWindowOwnerPID as String] as? pid_t else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier != "com.apple.finder"
    }

    /// 访达会拷走整份菜单。SF Symbol 模板在拷贝后会变成黑色，所以这里画成当前文字颜色的位图。
    @MainActor
    private func symbol(_ name: String) -> NSImage? {
        guard shouldDrawIcons else { return nil }
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        var color = NSColor.black
        NSApplication.shared.effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor.labelColor.usingColorSpace(.sRGB) ?? .black
        }
        return flatten(base, size: base.size, tint: color)
    }

    /// 应用图标如果原样放进菜单，一次右键会拷走几百 MB。压成 16pt 位图。
    @MainActor
    private func flatten(_ image: NSImage, size: NSSize, tint: NSColor? = nil) -> NSImage? {
        let scale = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let rect = NSRect(origin: .zero, size: size)
        image.draw(in: rect)
        if let tint {
            tint.set()
            rect.fill(using: .sourceAtop)
        }
        NSGraphicsContext.restoreGraphicsState()
        let flat = NSImage(size: size)
        flat.addRepresentation(rep)
        return flat
    }

    @MainActor
    private func openWithMenu() -> NSMenu {
        let menu = NSMenu(title: "")
        let now = ProcessInfo.processInfo.systemUptime
        if now >= refreshEditorsAfter {
            editors = FinderMenuEditors.all.enumerated().compactMap { index, editor in
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: editor.id) else { return nil }
                return (index, url, nil)
            }
            refreshEditorsAfter = now + 15
        }
        for i in editors.indices {
            let (index, url, icon) = editors[i]
            let editor = FinderMenuEditors.all[index]
            let item = menu.addItem(withTitle: editor.name, action: #selector(openWith(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            if shouldDrawIcons {
                if icon == nil {
                    editors[i].icon = autoreleasepool {
                        flatten(NSWorkspace.shared.icon(forFile: url.path), size: NSSize(width: 16, height: 16))
                    }
                }
                item.image = editors[i].icon
            } else {
                editors[i].icon = nil
            }
        }
        if !menu.items.isEmpty {
            menu.addItem(.separator())
        }
        let other = menu.addItem(withTitle: text("Other App…"), action: #selector(openWithOther(_:)), keyEquivalent: "")
        other.target = self
        other.image = symbol("ellipsis.circle")
        return menu
    }

    @MainActor
    private func newFileMenu(_ templates: [FinderMenuTemplate]) -> NSMenu {
        let menu = NSMenu(title: "")
        let custom = menu.addItem(withTitle: text("Custom New File"), action: #selector(newFile(_:)), keyEquivalent: "")
        custom.target = self
        custom.image = symbol("doc.badge.plus")
        for (index, choice) in FinderMenuStore.residentTypes().enumerated() {
            let title: String
            switch choice {
            case .builtin(let kind):
                title = text(kind.menuTitleKey)
            case .custom(let type):
                title = type.ext.uppercased()
            }
            let item = menu.addItem(
                withTitle: title,
                action: #selector(newFileOfKind(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            item.image = fileIcon(choice.ext)
        }
        guard !templates.isEmpty else { return menu }
        menu.addItem(.separator())
        let icon = symbol("doc")
        for template in templates {
            let item = menu.addItem(
                withTitle: template.filename,
                action: #selector(newFileFromTemplate(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.image = icon
        }
        menu.addItem(.separator())
        let manage = menu.addItem(withTitle: text("Manage Templates…"), action: #selector(manageTemplates(_:)), keyEquivalent: "")
        manage.target = self
        manage.image = symbol("gearshape")
        return menu
    }

    /// 用系统的文件类型图标。SF Symbol 的模板图会在访达拷贝菜单后变黑，所以压成位图。
    @MainActor
    private func fileIcon(_ ext: String) -> NSImage? {
        guard shouldDrawIcons else { return nil }
        return autoreleasepool {
            let type = UTType(filenameExtension: ext) ?? .data
            return flatten(NSWorkspace.shared.icon(for: type), size: NSSize(width: 16, height: 16))
        }
    }

    @MainActor
    private func text(_ key: String) -> String {
        let code = FinderMenuLanguage.code()
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: "Localizable")
        }
        return Bundle.main.localizedString(forKey: key, value: key, table: "Localizable")
    }

    private var currentFolder: URL? { FIFinderSyncController.default().targetedURL() }
    private var selection: [URL] { FIFinderSyncController.default().selectedItemURLs() ?? [] }
    /// 只选中一个项目时用它（主应用再解析成所在文件夹）；否则用当前文件夹。
    private var clickedTarget: URL? {
        let urls = selection
        return urls.count == 1 ? urls[0] : currentFolder
    }

    @objc private func goUp(_ sender: Any?) {
        performOnMain {
            guard let directory = self.currentFolder else { return }
            self.callHelper("up", directory.path)
        }
    }

    @objc private func openWith(_ sender: Any?) {
        let tag = (sender as? NSMenuItem)?.tag
        performOnMain {
            guard let tag,
                  FinderMenuEditors.all.indices.contains(tag),
                  let target = self.clickedTarget
            else { return }
            self.callHelper("openwith", target.path, app: FinderMenuEditors.all[tag].id)
        }
    }

    @objc private func openWithOther(_ sender: Any?) {
        performOnMain {
            guard let target = self.clickedTarget else { return }
            self.callHelper("openwith", target.path)
        }
    }

    @objc private func newFile(_ sender: Any?) {
        performOnMain {
            guard let directory = self.currentFolder else { return }
            self.callHelper("newfile", directory.path)
        }
    }

    @objc private func newFileOfKind(_ sender: Any?) {
        let tag = (sender as? NSMenuItem)?.tag
        performOnMain {
            let types = FinderMenuStore.residentTypes()
            guard let tag,
                  types.indices.contains(tag),
                  let directory = self.currentFolder
            else { return }
            self.callHelper("newfile", directory.path, type: types[tag].id)
        }
    }

    /// 访达会拷贝菜单，所以用标题找回模板。文件名在模板列表里是唯一的。
    @objc private func newFileFromTemplate(_ sender: Any?) {
        let title = (sender as? NSMenuItem)?.title
        performOnMain {
            guard let directory = self.currentFolder,
                  let title,
                  let template = FinderMenuStore.templates().first(where: { $0.filename == title })
            else { return }
            self.callHelper("newfile", directory.path, template: template.id)
        }
    }

    @objc private func manageTemplates(_ sender: Any?) {
        performOnMain {
            self.callHelper("settings")
        }
    }

    @objc private func openTerminal(_ sender: Any?) {
        performOnMain {
            guard let target = self.clickedTarget else { return }
            self.callHelper("terminal", target.path)
        }
    }

    @objc private func copyPath(_ sender: Any?) {
        performOnMain { self.copyToPasteboard(\.path) }
    }

    /// 用磁盘上的名字，包含扩展名。`/` 没有自己的名字，改用启动磁盘的卷名。
    @objc private func copyName(_ sender: Any?) {
        performOnMain {
            self.copyToPasteboard { url in
                if url.path == "/" {
                    return (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "/"
                }
                return url.lastPathComponent
            }
        }
    }

    @MainActor
    private func copyToPasteboard(_ text: (URL) -> String) {
        let selected = selection
        let urls = selected.isEmpty ? [currentFolder].compactMap { $0 } : selected
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(text).joined(separator: "\n"), forType: .string)
    }

    @MainActor
    private func callHelper(
        _ action: String,
        _ path: String? = nil,
        app: String? = nil,
        template: String? = nil,
        type: String? = nil
    ) {
        guard let url = FinderMenuStore.actionURL(action: action, path: path, app: app, template: template, type: type) else { return }
        NSWorkspace.shared.open(url)
    }
}
