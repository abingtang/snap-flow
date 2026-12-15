import Darwin
import Foundation

enum FinderMenuPaths {
    /// 新建文件名：不能为空，也不能带路径分隔符。
    static func isValidFilename(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    /// 和访达一样的重名：`notes.md` → `notes 2.md`。断掉的符号链接也占着这个名字。
    static func unusedFilename(_ filename: String, in directory: String) -> String {
        let ns = filename as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        func taken(_ name: String) -> Bool {
            var info = Darwin.stat()
            let path = (directory as NSString).appendingPathComponent(name)
            return lstat(path, &info) == 0
        }
        var candidate = filename
        var number = 2
        while taken(candidate) {
            candidate = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            number += 1
        }
        return candidate
    }

    /// AppleScript 字符串字面量。文件夹名里的引号和反斜杠必须转义，否则会变成脚本。
    static func appleScriptString(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
