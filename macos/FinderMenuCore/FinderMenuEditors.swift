import Foundation

/// 「用以下应用打开」列出的编辑器。链接里的应用 id 必须在这张表上，否则主应用拒绝打开。
enum FinderMenuEditors {
    static let all: [FinderMenuEditor] = [
        FinderMenuEditor(id: "com.microsoft.VSCode", name: "Visual Studio Code"),
        FinderMenuEditor(id: "com.microsoft.VSCodeInsiders", name: "VS Code Insiders"),
        FinderMenuEditor(id: "com.vscodium", name: "VSCodium"),
        FinderMenuEditor(id: "com.vscodium.VSCodiumInsiders", name: "VSCodium Insiders"),
        FinderMenuEditor(id: "com.todesktop.230313mzl4w4u92", name: "Cursor"),
        FinderMenuEditor(id: "com.exafunction.windsurf", name: "Windsurf"),
        FinderMenuEditor(id: "com.google.antigravity", name: "Antigravity"),
        FinderMenuEditor(id: "dev.zed.Zed", name: "Zed"),
        FinderMenuEditor(id: "com.sublimetext.4", name: "Sublime Text"),
        FinderMenuEditor(id: "com.sublimetext.3", name: "Sublime Text 3"),
        FinderMenuEditor(id: "com.jetbrains.intellij", name: "IntelliJ IDEA"),
        FinderMenuEditor(id: "com.jetbrains.intellij.ce", name: "IntelliJ IDEA CE"),
        FinderMenuEditor(id: "com.jetbrains.pycharm", name: "PyCharm"),
        FinderMenuEditor(id: "com.jetbrains.pycharm.ce", name: "PyCharm CE"),
        FinderMenuEditor(id: "com.jetbrains.WebStorm", name: "WebStorm"),
        FinderMenuEditor(id: "com.jetbrains.goland", name: "GoLand"),
        FinderMenuEditor(id: "com.jetbrains.rider", name: "Rider"),
        FinderMenuEditor(id: "com.jetbrains.CLion", name: "CLion"),
        FinderMenuEditor(id: "com.jetbrains.rustrover", name: "RustRover"),
        FinderMenuEditor(id: "com.jetbrains.PhpStorm", name: "PhpStorm"),
        FinderMenuEditor(id: "com.jetbrains.rubymine", name: "RubyMine"),
        FinderMenuEditor(id: "com.jetbrains.datagrip", name: "DataGrip"),
        FinderMenuEditor(id: "com.jetbrains.fleet", name: "Fleet"),
        FinderMenuEditor(id: "com.google.android.studio", name: "Android Studio"),
        FinderMenuEditor(id: "com.apple.dt.Xcode", name: "Xcode"),
        FinderMenuEditor(id: "com.panic.Nova", name: "Nova"),
        FinderMenuEditor(id: "com.barebones.bbedit", name: "BBEdit"),
    ]

    /// `nil` 表示用户自己选应用。「其他应用…」不带 id。
    static func allows(_ id: String?) -> Bool {
        guard let id else { return true }
        return all.contains { $0.id == id }
    }
}

struct FinderMenuEditor: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
}
