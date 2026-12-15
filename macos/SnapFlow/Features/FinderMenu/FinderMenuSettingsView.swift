import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class FinderMenuSettingsModel {
    private(set) var revision = 0

    func touch() {
        revision += 1
    }
}

/// 访达右键菜单的设置。菜单本身由扩展在下次右键时读取这些偏好。
struct FinderMenuSettingsView: View {
    @State private var model = FinderMenuSettingsModel()
    @State private var customExtension = ""
    @State private var customTypeError: String?
    @State private var extensionStatus: FinderMenuExtensionElection?
    @State private var extensionStatusReady = false

    var body: some View {
        let _ = model.revision
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(
                title: L10n.string("菜单项"),
                tip: L10n.string("iCloud 云盘、Dropbox、OneDrive 和 Google Drive 里不会出现这个菜单。更改在下次右键时生效。")
            ) {
                ForEach(FinderMenuStore.items) { item in
                    Toggle(title(for: item), isOn: hiddenBinding(item))
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 6)
                }
                HStack(spacing: 8) {
                    Text(L10n.string("访达扩展"))
                    if extensionStatusReady {
                        let on = extensionStatus == .enabled
                        let unknown = extensionStatus == nil
                        Text(extensionStatusTitle(extensionStatus))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(unknown ? AppTheme.textSecondary : (on ? AppTheme.success : AppTheme.warning))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill((unknown ? AppTheme.textSecondary : (on ? AppTheme.success : AppTheme.warning)).opacity(0.16))
                            )
                    }
                    Spacer(minLength: 8)
                    Button(L10n.string("打开系统设置")) {
                        openFinderExtensionSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 8)
            }
            .onAppear(perform: refreshExtensionStatus)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshExtensionStatus()
            }

            settingsCard(title: L10n.string("显示范围")) {
                Toggle(L10n.string("也在外置磁盘和网络驱动器上显示"), isOn: otherDrivesBinding)
                    .toggleStyle(.checkbox)
                    .padding(.vertical, 6)
                Text(L10n.string("打开后，这些磁盘的访达侧边栏会显示 SnapFlow 图标。"))
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.bottom, 8)
                Toggle(L10n.string("显示图标"), isOn: iconsBinding)
                    .toggleStyle(.checkbox)
                    .padding(.vertical, 6)
                Text(L10n.string("macOS 26 及以上默认显示，更早的系统默认不显示。"))
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.bottom, 8)
            }

            settingsCard(title: L10n.string("终端")) {
                Picker(L10n.string("在此处打开终端使用"), selection: terminalBinding) {
                    Text(String(format: L10n.string("自动（%@）"), automaticTerminalName)).tag("")
                    ForEach(installedTerminals) { terminal in
                        Text(terminal.name).tag(terminal.id)
                    }
                    if let custom = customTerminal {
                        Text(custom.name).tag(custom.id)
                    }
                    Text(L10n.string("其他应用…")).tag(Self.otherTerminalTag)
                }
                .pickerStyle(.menu)
                .padding(.vertical, 8)
            }

            settingsCard(
                title: L10n.string("常驻显示"),
                tip: L10n.string("勾选后出现在访达的「新建文件」菜单里。自定义创建时可直接输入文件扩展名。")
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(residentRows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 8) {
                            ForEach(row) { cell in
                                residentCell(cell)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(0..<(3 - row.count), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    TextField(L10n.string("扩展名，如 json"), text: $customExtension)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addCustomType)
                    Button(L10n.string("添加"), action: addCustomType)
                        .buttonStyle(.bordered)
                }
                .padding(.top, 8)
                .padding(.bottom, 8)
                .onChange(of: customExtension) { _, _ in
                    customTypeError = nil
                }
                if let customTypeError {
                    Text(customTypeError)
                        .font(.caption)
                        .foregroundStyle(AppTheme.danger)
                        .padding(.bottom, 8)
                }
            }

            settingsCard(title: L10n.string("新建文件模板")) {
                let templates = FinderMenuStore.templates()
                if templates.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.badge.plus")
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 20)
                        Text(L10n.string("暂无模板。在新建文件时勾选「存为模板」。"))
                            .settingsBodyText()
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .padding(.vertical, 12)
                } else {
                    ForEach(Array(templates.enumerated()), id: \.element.id) { index, template in
                        FinderTemplateRow(
                            filename: template.filename,
                            showDivider: index < templates.count - 1
                        ) {
                            FinderMenuStore.removeTemplate(id: template.id)
                            model.touch()
                        }
                    }
                    Divider()
                        .opacity(0.35)
                    HStack {
                        destructiveHistoryButton(L10n.string("全部移除"), controlSize: .small) {
                            FinderMenuStore.removeAllTemplates()
                            model.touch()
                        }
                        .pointingHandOnHover()
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private static let otherTerminalTag = "\u{0}other-app"

    private enum ResidentCell: Identifiable {
        case builtin(FinderMenuFileKind)
        case custom(FinderMenuCustomFileType)

        var id: String {
            switch self {
            case .builtin(let kind): "builtin-\(kind.id)"
            case .custom(let type): "custom-\(type.id)"
            }
        }
    }

    /// 固定三列。`LazyVGrid` 会少报最后一行的高度，输入框盖住这一行后复选框点不动。
    private var residentRows: [[ResidentCell]] {
        let cells = FinderMenuFileKinds.all.map { ResidentCell.builtin($0) }
            + FinderMenuStore.customFileTypes().map { ResidentCell.custom($0) }
        return stride(from: 0, to: cells.count, by: 3).map { start in
            Array(cells[start..<min(start + 3, cells.count)])
        }
    }

    @ViewBuilder
    private func residentCell(_ cell: ResidentCell) -> some View {
        switch cell {
        case .builtin(let kind):
            let shown = FinderMenuStore.isResidentBuiltin(kind.id)
            Toggle(typeTitle(kind), isOn: residentBinding(kind))
                .toggleStyle(.checkbox)
                .padding(.vertical, 4)
                .id("\(kind.id)-\(shown)")
        case .custom(let type):
            let shown = FinderMenuStore.customFileTypes().first { $0.id == type.id }?.resident ?? false
            HStack(spacing: 4) {
                Toggle(type.ext.uppercased(), isOn: customResidentBinding(type))
                    .toggleStyle(.checkbox)
                Spacer(minLength: 4)
                Button(L10n.string("移除")) {
                    FinderMenuStore.removeCustomFileType(id: type.id)
                    model.touch()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
            .padding(.vertical, 4)
            .id("\(type.id)-\(shown)")
        }
    }

    private func typeTitle(_ kind: FinderMenuFileKind) -> String {
        switch kind.id {
        case "wps": L10n.string("WPS 文字")
        case "et": L10n.string("WPS 表格")
        case "dps": L10n.string("WPS 演示")
        case "key": "Keynote"
        case "md": "Markdown"
        default: kind.menuTitleKey
        }
    }

    private func residentBinding(_ kind: FinderMenuFileKind) -> Binding<Bool> {
        Binding(
            get: { FinderMenuStore.isResidentBuiltin(kind.id) },
            set: { shown in
                FinderMenuStore.setResidentBuiltin(kind.id, shown)
                model.touch()
            }
        )
    }

    private func customResidentBinding(_ type: FinderMenuCustomFileType) -> Binding<Bool> {
        Binding(
            get: {
                FinderMenuStore.customFileTypes().first { $0.id == type.id }?.resident ?? false
            },
            set: { shown in
                FinderMenuStore.setCustomResident(type.id, shown)
                model.touch()
            }
        )
    }

    private func addCustomType() {
        let trimmed = customExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch FinderMenuStore.addCustomFileType(trimmed) {
        case .added:
            customExtension = ""
            customTypeError = nil
            model.touch()
        case .invalid:
            customTypeError = L10n.string("扩展名只能是字母和数字。")
        case .alreadyListed:
            customTypeError = L10n.string("这种类型已经在列表里。")
        }
    }

    private func title(for item: FinderMenuItem) -> String {
        switch item.id {
        case "new-file": L10n.string("新建文件")
        case "terminal": L10n.string("在此处打开终端")
        case "open-with": L10n.string("用以下应用打开")
        case "copy-path": L10n.string("拷贝路径")
        case "copy-name": L10n.string("拷贝名称")
        case "parent-folder": L10n.string("前往上层文件夹")
        default: item.menuTitleKey
        }
    }

    private func hiddenBinding(_ item: FinderMenuItem) -> Binding<Bool> {
        Binding(
            get: { !FinderMenuStore.isHidden(item.id) },
            set: { shown in
                FinderMenuStore.setHidden(item.id, !shown)
                model.touch()
            }
        )
    }

    private var otherDrivesBinding: Binding<Bool> {
        Binding(
            get: { FinderMenuStore.showsOnOtherDrives() },
            set: { shown in
                FinderMenuStore.setShowsOnOtherDrives(shown)
                model.touch()
            }
        )
    }

    private var iconsBinding: Binding<Bool> {
        Binding(
            get: { FinderMenuStore.showsMenuIcons() },
            set: { shown in
                FinderMenuStore.setShowsMenuIcons(shown)
                model.touch()
            }
        )
    }

    private var terminalBinding: Binding<String> {
        Binding(
            get: { FinderMenuStore.chosenTerminal() ?? "" },
            set: { newValue in
                if newValue == Self.otherTerminalTag {
                    chooseOtherTerminal()
                } else {
                    FinderMenuStore.setChosenTerminal(newValue.isEmpty ? nil : newValue)
                }
                model.touch()
            }
        )
    }

    private var installedTerminals: [FinderMenuTerminal] {
        FinderMenuTerminals.all.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil
        }
    }

    private var automaticTerminalName: String {
        installedTerminals.first?.name ?? "Terminal"
    }

    private var customTerminal: FinderMenuEditor? {
        guard let id = FinderMenuStore.chosenTerminal(),
              FinderMenuTerminals.terminal(id: id) == nil
        else { return nil }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name = url.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleName") as? String } ?? id
        return FinderMenuEditor(id: id, name: name)
    }

    private func chooseOtherTerminal() {
        let panel = NSOpenPanel()
        panel.prompt = L10n.string("选择")
        panel.message = L10n.string("选择「在此处打开终端」使用的应用")
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundleID = Bundle(url: url)?.bundleIdentifier, !bundleID.isEmpty else { return }
        FinderMenuStore.setChosenTerminal(bundleID)
    }

    private func extensionStatusTitle(_ status: FinderMenuExtensionElection?) -> String {
        switch status {
        case .enabled: L10n.string("已打开")
        case .disabled, .notElected: L10n.string("未打开")
        case nil: L10n.string("未能确认")
        }
    }

    private func refreshExtensionStatus() {
        Task {
            let status = await Task.detached(priority: .utility) {
                FinderMenuExtensionProbe.current()
            }.value
            extensionStatus = status
            extensionStatusReady = true
        }
    }

    private func openFinderExtensionSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }

    private func settingsCard(
        title: String,
        tip: String? = nil,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .padding(.bottom, 8)
            if let tip {
                Text(tip)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
            }
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(AppTheme.border.opacity(0.35), lineWidth: 1)
                )
        }
    }
}

private struct FinderTemplateRow: View {
    let filename: String
    let showDivider: Bool
    let onRemove: () -> Void
    @State private var isRemoveHovered = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "doc")
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 20)
                    .accessibilityHidden(true)

                Text(filename)
                    .settingsRowTitleText()
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onRemove) {
                    Label(L10n.string("移除"), systemImage: "trash")
                        .settingsCompactText(weight: .medium)
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(TemplateRemoveButtonStyle(isHovered: isRemoveHovered))
                .onHover { hovering in
                    isRemoveHovered = hovering
                    updateHandCursor(hovering)
                }
            }
            .padding(.vertical, 10)

            if showDivider {
                Divider()
                    .opacity(0.28)
            }
        }
    }
}

private struct TemplateRemoveButtonStyle: ButtonStyle {
    let isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovered || configuration.isPressed ? AppTheme.danger : AppTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? AppTheme.danger.opacity(0.18)
                            : (isHovered ? AppTheme.danger.opacity(0.11) : AppTheme.surfaceMuted.opacity(0.7))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isHovered || configuration.isPressed
                            ? AppTheme.danger.opacity(0.35)
                            : AppTheme.border.opacity(0.45),
                        lineWidth: 0.75
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 读 `pluginkit` 的启用标记。命令失败返回 `nil`；没有这条扩展则视为未打开。
private enum FinderMenuExtensionProbe {
    static func current() -> FinderMenuExtensionElection? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = ["-m", "-i", FinderMenuStore.extensionIdentifier]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        return FinderMenuExtensionElection.parse(pluginkitOutput: text) ?? .notElected
    }
}
