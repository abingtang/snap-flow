import Foundation

/// 剪切板列表用的相对时间：高频场景下比完整「年月日时分」更轻。
enum ClipboardListDateFormat {
    /// 短文案：刚刚 / N 分钟前 / 13:53 / 昨天 21:14 / 8月21日 / 2025年8月21日
    static func short(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let interval = now.timeIntervalSince(date)
        if interval < 45 {
            return L10n.string("刚刚")
        }
        if interval < 3600 {
            let minutes = max(1, Int(interval / 60))
            return String(format: L10n.string("%lld 分钟前"), minutes)
        }
        if calendar.isDate(date, inSameDayAs: now) {
            return timeOfDay(date)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday)
        {
            return String(format: L10n.string("昨天 %@"), timeOfDay(date))
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.month().day())
        }
        return date.formatted(.dateTime.year().month().day())
    }

    /// 悬停完整时间。
    static func full(_ date: Date) -> String {
        date.formatted(date: .long, time: .shortened)
    }

    private static func timeOfDay(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle()
                .hour(.twoDigits(amPM: .omitted))
                .minute(.twoDigits)
        )
    }
}

/// 剪切板内容类型快速筛选（比纯时间筛选更贴近「找刚才那张图 / 那个链接」）。
enum ClipboardContentFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case text
    case image
    case link
    case file
    case code

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: L10n.string("全部类型")
        case .text: L10n.string("文本")
        case .image: L10n.string("图片")
        case .link: L10n.string("链接")
        case .file: L10n.string("文件")
        case .code: L10n.string("代码")
        }
    }

    var systemImage: String {
        switch self {
        case .all: "line.3.horizontal.decrease.circle"
        case .text: "doc.plaintext"
        case .image: "photo"
        case .link: "link"
        case .file: "doc"
        case .code: "chevron.left.forwardslash.chevron.right"
        }
    }

    var isFiltering: Bool { self != .all }
}

extension HistoryItem {
    func matches(contentFilter: ClipboardContentFilter) -> Bool {
        switch contentFilter {
        case .all:
            true
        case .image:
            kind == .image
        case .file:
            kind == .file
        case .link:
            isLinkContent
        case .code:
            isCodeContent
        case .text:
            kind == .text && !isLinkContent && !isCodeContent
        }
    }

    /// 纯 URL / 以 http(s) 为主的文本，或文件 URL 指向网络地址。
    var isLinkContent: Bool {
        if kind == .file {
            return fileURLs.contains {
                let scheme = $0.scheme?.lowercased()
                return scheme == "http" || scheme == "https"
            }
        }
        guard kind == .text,
              let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else { return false }

        let firstLine = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? raw
        let candidate = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: candidate),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           url.host != nil
        {
            return true
        }
        let lower = candidate.lowercased()
        return lower.hasPrefix("www.") && candidate.contains(".")
    }

    /// 启发式：多行缩进或常见代码关键字 / 符号。
    var isCodeContent: Bool {
        guard kind == .text,
              let raw = string,
              raw.count >= 12,
              !isLinkContent
        else { return false }

        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count >= 3 {
            let indented = lines.filter { $0.hasPrefix("    ") || $0.hasPrefix("\t") || $0.hasPrefix("  ") }.count
            if indented >= 2 { return true }
        }

        let hints = [
            "func ", "import ", "package ", "class ", "struct ", "enum ",
            "def ", "async ", "await ", "console.", "#!/", "=>",
            "public ", "private ", "fn ", "let mut ", "</", "<?php",
            "SELECT ", "FROM ", "#!/usr", "{", "}",
        ]
        return hints.contains { raw.contains($0) }
    }
}
