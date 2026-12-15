import Foundation

/// 访达右键菜单的共享设置与链接格式。
///
/// 逻辑改编自 [nikgrbn/finder-menu](https://github.com/nikgrbn/finder-menu)（MIT）。
/// 设置写在主应用的偏好里。沙盒中的访达扩展只能通过只读例外读取同一套键。
enum FinderMenuStore {
    static let domain = "app.snapflow.mac"
    static let urlScheme = "snapflow-finder"
    static let appexName = "SnapFlowFinderSync.appex"
    static let extensionIdentifier = "app.snapflow.mac.findersync"
    /// 扩展要立刻更新监控的磁盘根目录，不能等到下一次右键。
    static let otherDrivesChanged = Notification.Name("app.snapflow.mac.finderMenu.otherDrivesChanged")

    private enum Key {
        static let templates = "finderMenu.fileTemplates"
        static let terminal = "finderMenu.terminal"
        static let hideOnOtherDrives = "finderMenu.hideOnOtherDrives"
        static let menuIcons = "finderMenu.menuIcons"
        static let residentFileTypes = "finderMenu.residentFileTypes"
        static let customFileTypes = "finderMenu.customFileTypes"
        static func hide(_ id: String) -> String { "finderMenu.hide.\(id)" }
    }

    /// 主应用读自己的标准偏好；扩展用套件名读主应用的偏好。
    static var defaults: UserDefaults {
        if Bundle.main.bundleIdentifier == domain {
            return .standard
        }
        return UserDefaults(suiteName: domain) ?? .standard
    }

    static let items: [FinderMenuItem] = [
        FinderMenuItem(id: "new-file", menuTitleKey: "New File…", symbol: "doc.badge.plus", hiddenByDefault: false),
        FinderMenuItem(id: "terminal", menuTitleKey: "Open Terminal Here", symbol: "terminal", hiddenByDefault: false),
        FinderMenuItem(id: "open-with", menuTitleKey: "Open Folder With", symbol: "arrow.up.forward.app", hiddenByDefault: false),
        FinderMenuItem(id: "copy-path", menuTitleKey: "Copy Path", symbol: "doc.on.doc", hiddenByDefault: false),
        FinderMenuItem(id: "copy-name", menuTitleKey: "Copy Name", symbol: "character.cursor.ibeam", hiddenByDefault: true),
        FinderMenuItem(id: "parent-folder", menuTitleKey: "Go to Parent Folder", symbol: "arrow.turn.left.up", hiddenByDefault: false),
    ]

    static func item(id: String) -> FinderMenuItem? {
        items.first { $0.id == id }
    }

    static func isHidden(_ id: String, defaults: UserDefaults = defaults) -> Bool {
        let fallback = item(id: id)?.hiddenByDefault ?? false
        return defaults.object(forKey: Key.hide(id)) as? Bool ?? fallback
    }

    static func setHidden(_ id: String, _ hidden: Bool, defaults: UserDefaults = defaults) {
        let fallback = item(id: id)?.hiddenByDefault ?? false
        if hidden == fallback {
            defaults.removeObject(forKey: Key.hide(id))
        } else {
            defaults.set(hidden, forKey: Key.hide(id))
        }
    }

    /// `nil` 表示按安装顺序自动选择终端。
    static func chosenTerminal(defaults: UserDefaults = defaults) -> String? {
        defaults.string(forKey: Key.terminal)
    }

    static func setChosenTerminal(_ bundleID: String?, defaults: UserDefaults = defaults) {
        if let bundleID, !bundleID.isEmpty {
            defaults.set(bundleID, forKey: Key.terminal)
        } else {
            defaults.removeObject(forKey: Key.terminal)
        }
    }

    static func showsOnOtherDrives(defaults: UserDefaults = defaults) -> Bool {
        !defaults.bool(forKey: Key.hideOnOtherDrives)
    }

    static func setShowsOnOtherDrives(_ shown: Bool, defaults: UserDefaults = defaults) {
        if shown {
            defaults.removeObject(forKey: Key.hideOnOtherDrives)
        } else {
            defaults.set(true, forKey: Key.hideOnOtherDrives)
        }
        DistributedNotificationCenter.default().postNotificationName(otherDrivesChanged, object: nil)
    }

    static var menuIconsByDefault: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    static func showsMenuIcons(defaults: UserDefaults = defaults) -> Bool {
        defaults.object(forKey: Key.menuIcons) as? Bool ?? menuIconsByDefault
    }

    static func setShowsMenuIcons(_ shown: Bool, defaults: UserDefaults = defaults) {
        if shown == menuIconsByDefault {
            defaults.removeObject(forKey: Key.menuIcons)
        } else {
            defaults.set(shown, forKey: Key.menuIcons)
        }
    }

    static func templates(defaults: UserDefaults = defaults) -> [FinderMenuTemplate] {
        (defaults.array(forKey: Key.templates) ?? []).compactMap { entry in
            guard let dict = entry as? [String: Any],
                  let id = dict["id"] as? String,
                  let filename = dict["filename"] as? String,
                  FinderMenuPaths.isValidFilename(filename)
            else { return nil }
            return FinderMenuTemplate(id: id, filename: filename)
        }
    }

    static func setTemplates(_ templates: [FinderMenuTemplate], defaults: UserDefaults = defaults) {
        defaults.set(templates.map { ["id": $0.id, "filename": $0.filename] }, forKey: Key.templates)
    }

    static func template(id: String, defaults: UserDefaults = defaults) -> FinderMenuTemplate? {
        templates(defaults: defaults).first { $0.id == id }
    }

    /// 同名模板已存在时保留原来的，不追加第二条。
    static func saveTemplate(filename: String, defaults: UserDefaults = defaults) {
        guard FinderMenuPaths.isValidFilename(filename) else { return }
        var current = templates(defaults: defaults)
        guard !current.contains(where: { $0.filename == filename }) else { return }
        current.append(FinderMenuTemplate(id: UUID().uuidString, filename: filename))
        setTemplates(current, defaults: defaults)
    }

    static func removeTemplate(id: String, defaults: UserDefaults = defaults) {
        setTemplates(templates(defaults: defaults).filter { $0.id != id }, defaults: defaults)
    }

    static func removeAllTemplates(defaults: UserDefaults = defaults) {
        defaults.removeObject(forKey: Key.templates)
    }

    /// 没写过偏好时，用内置类型的 `quick`。写过之后以保存的 id 为准，并按内置目录排序。
    static func isResidentBuiltin(_ id: String, defaults: UserDefaults = defaults) -> Bool {
        residentBuiltinIDs(defaults: defaults).contains(id)
    }

    static func setResidentBuiltin(_ id: String, _ shown: Bool, defaults: UserDefaults = defaults) {
        guard FinderMenuFileKinds.kind(id: id) != nil else { return }
        var ids = Set(residentBuiltinIDs(defaults: defaults))
        if shown {
            ids.insert(id)
        } else {
            ids.remove(id)
        }
        let ordered = FinderMenuFileKinds.all.map(\.id).filter { ids.contains($0) }
        let fallback = FinderMenuFileKinds.all.filter(\.quick).map(\.id)
        if ordered == fallback {
            defaults.removeObject(forKey: Key.residentFileTypes)
        } else {
            defaults.set(ordered, forKey: Key.residentFileTypes)
        }
    }

    /// 常驻菜单：勾选的内置类型，再加上勾选的自定义类型。
    static func residentTypes(defaults: UserDefaults = defaults) -> [FinderMenuCreatable] {
        residentBuiltinIDs(defaults: defaults).compactMap { id in
            FinderMenuFileKinds.kind(id: id).map { .builtin($0) }
        } + customFileTypes(defaults: defaults).filter(\.resident).map { .custom($0) }
    }

    /// 存储面板的格式列表：全部内置类型，再加上自定义类型。
    static func formatTypes(defaults: UserDefaults = defaults) -> [FinderMenuCreatable] {
        FinderMenuFileKinds.all.map { .builtin($0) } + customFileTypes(defaults: defaults).map { .custom($0) }
    }

    /// 只接受内置 id，或偏好里保存过的自定义 id。扩展名不从链接里取。
    static func creatable(id: String, defaults: UserDefaults = defaults) -> FinderMenuCreatable? {
        if let kind = FinderMenuFileKinds.kind(id: id) {
            return .builtin(kind)
        }
        guard let custom = customFileTypes(defaults: defaults).first(where: { $0.id == id }) else { return nil }
        return .custom(custom)
    }

    static func customFileTypes(defaults: UserDefaults = defaults) -> [FinderMenuCustomFileType] {
        let builtinIDs = Set(FinderMenuFileKinds.all.map(\.id))
        let builtinExts = Set(FinderMenuFileKinds.all.map(\.ext))
        var seenIDs = Set<String>()
        var seenExts = Set<String>()
        return (defaults.array(forKey: Key.customFileTypes) ?? []).compactMap { entry in
            guard let dict = entry as? [String: Any],
                  let id = dict["id"] as? String,
                  let ext = dict["ext"] as? String,
                  normalizedFileExtension(ext) == ext,
                  !builtinIDs.contains(id),
                  !builtinExts.contains(ext),
                  seenIDs.insert(id).inserted,
                  seenExts.insert(ext).inserted
            else { return nil }
            return FinderMenuCustomFileType(id: id, ext: ext, resident: dict["resident"] as? Bool ?? true)
        }
    }

    static func addCustomFileType(_ raw: String, defaults: UserDefaults = defaults) -> FinderMenuCustomFileTypeAdd {
        guard let ext = normalizedFileExtension(raw) else { return .invalid }
        if FinderMenuFileKinds.all.contains(where: { $0.ext == ext }) { return .alreadyListed }
        var current = customFileTypes(defaults: defaults)
        if current.contains(where: { $0.ext == ext }) { return .alreadyListed }
        current.append(FinderMenuCustomFileType(id: UUID().uuidString, ext: ext))
        setCustomFileTypes(current, defaults: defaults)
        return .added
    }

    static func removeCustomFileType(id: String, defaults: UserDefaults = defaults) {
        setCustomFileTypes(customFileTypes(defaults: defaults).filter { $0.id != id }, defaults: defaults)
    }

    static func setCustomResident(_ id: String, _ shown: Bool, defaults: UserDefaults = defaults) {
        var current = customFileTypes(defaults: defaults)
        guard let index = current.firstIndex(where: { $0.id == id }) else { return }
        current[index].resident = shown
        setCustomFileTypes(current, defaults: defaults)
    }

    private static func residentBuiltinIDs(defaults: UserDefaults) -> [String] {
        let known = FinderMenuFileKinds.all.map(\.id)
        guard let stored = defaults.array(forKey: Key.residentFileTypes) as? [String] else {
            return FinderMenuFileKinds.all.filter(\.quick).map(\.id)
        }
        let picked = Set(stored)
        return known.filter { picked.contains($0) }
    }

    private static func setCustomFileTypes(_ types: [FinderMenuCustomFileType], defaults: UserDefaults) {
        if types.isEmpty {
            defaults.removeObject(forKey: Key.customFileTypes)
        } else {
            defaults.set(
                types.map { ["id": $0.id, "ext": $0.ext, "resident": $0.resident] },
                forKey: Key.customFileTypes
            )
        }
    }

    /// 自定义类型只收一段扩展名，不收路径。
    private static func normalizedFileExtension(_ raw: String) -> String? {
        var ext = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while ext.hasPrefix(".") { ext.removeFirst() }
        guard !ext.isEmpty, ext.count <= 16 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        guard ext.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return ext
    }

    /// 扩展发给主应用的链接。文件名不放进 URL。模板和内置类型都只带 id。
    static func actionURL(
        action: String,
        path: String? = nil,
        app: String? = nil,
        template: String? = nil,
        type: String? = nil
    ) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = action
        let items = [("path", path), ("app", app), ("template", template), ("type", type)].compactMap { name, value in
            value.map { URLQueryItem(name: name, value: $0) }
        }
        if !items.isEmpty {
            components.queryItems = items
        }
        return components.url
    }
}

/// `pluginkit -m` 第一列：`+` 已启用，`-` 已停用，其他表示还没有选择。
enum FinderMenuExtensionElection: Equatable, Sendable {
    case enabled
    case disabled
    case notElected

    static func parse(
        pluginkitOutput: String,
        identifier: String = FinderMenuStore.extensionIdentifier
    ) -> FinderMenuExtensionElection? {
        for line in pluginkitOutput.split(whereSeparator: \.isNewline) {
            guard line.contains(identifier) else { continue }
            switch line.first {
            case "+": return .enabled
            case "-": return .disabled
            default: return .notElected
            }
        }
        return nil
    }
}

struct FinderMenuItem: Equatable, Sendable, Identifiable {
    var id: String
    /// 扩展包里的英文字符串键。主应用设置页另走 `L10n`。
    var menuTitleKey: String
    var symbol: String
    var hiddenByDefault: Bool
}

struct FinderMenuTemplate: Equatable, Sendable, Identifiable {
    var id: String
    var filename: String
}

enum FinderMenuCustomFileTypeAdd: Equatable, Sendable {
    case added
    case invalid
    case alreadyListed
}

/// 与 `AppLanguagePreference` 的两种界面语言对齐。扩展进程读不到应用内的 `L10n`。
enum FinderMenuLanguage {
    static func code(defaults: UserDefaults = FinderMenuStore.defaults) -> String {
        switch defaults.string(forKey: "app.languagePreference") {
        case "en":
            return "en"
        case "zh-Hans":
            return "zh-Hans"
        default:
            return systemCode
        }
    }

    private static var systemCode: String {
        for tag in Locale.preferredLanguages {
            let lower = tag.lowercased()
            if lower == "en" || lower.hasPrefix("en-") { return "en" }
            if lower.hasPrefix("zh") { return "zh-Hans" }
        }
        return "zh-Hans"
    }
}
