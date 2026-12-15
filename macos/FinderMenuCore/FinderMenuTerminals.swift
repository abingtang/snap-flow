import Foundation

/// 「在此处打开终端」认识的终端。没在设置里指定时，用第一款已安装的。
enum FinderMenuTerminals {
    static let all: [FinderMenuTerminal] = [
        FinderMenuTerminal(id: "com.googlecode.iterm2", name: "iTerm2", launch: .openFolder),
        FinderMenuTerminal(id: "com.mitchellh.ghostty", name: "Ghostty", launch: .openFolder),
        FinderMenuTerminal(id: "dev.warp.Warp-Stable", name: "Warp", launch: .link),
        FinderMenuTerminal(id: "com.github.wez.wezterm", name: "WezTerm", launch: .arguments),
        FinderMenuTerminal(id: "net.kovidgoyal.kitty", name: "kitty", launch: .arguments),
        FinderMenuTerminal(id: "org.alacritty", name: "Alacritty", launch: .arguments),
        FinderMenuTerminal(id: "com.apple.Terminal", name: "Terminal", launch: .openFolder),
    ]

    static func terminal(id: String) -> FinderMenuTerminal? {
        all.first { $0.id == id }
    }

    static func launchURL(id: String, directory: String) -> URL? {
        guard id == "dev.warp.Warp-Stable" else { return nil }
        var components = URLComponents(string: "warp://action/new_tab")
        components?.queryItems = [URLQueryItem(name: "path", value: directory)]
        return components?.url
    }

    static func launchArguments(id: String, directory: String) -> [String] {
        switch id {
        case "com.github.wez.wezterm":
            return ["start", "--cwd", directory]
        case "net.kovidgoyal.kitty":
            return ["--directory", directory]
        case "org.alacritty":
            return ["--working-directory", directory]
        default:
            return []
        }
    }
}

enum FinderMenuTerminalLaunch: Sendable {
    /// 把文件夹交给应用，相当于拖到程序坞图标上。
    case openFolder
    /// 终端自己的 URL scheme。
    case link
    /// 新开一个进程，并带上工作目录参数。
    case arguments
}

struct FinderMenuTerminal: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var launch: FinderMenuTerminalLaunch
}
