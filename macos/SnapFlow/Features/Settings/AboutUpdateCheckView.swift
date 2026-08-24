import AppKit
import SwiftUI

/// 设置 → 关于：手动检查 `latest.json`，有新版本则应用内下载安装包。
struct AboutUpdateCheckView: View {
    let currentVersion: String
    var checker: AppUpdateChecker = AppUpdateChecker()

    @State private var isChecking = false
    @State private var evaluation: AppUpdateEvaluation?
    @State private var didFail = false
    @State private var isDownloading = false
    @State private var isInstalling = false
    @State private var downloadFraction: Double = 0
    @State private var downloadedURL: URL?
    @State private var downloadFailed = false
    @State private var installError: AppUpdateCheckError?
    @State private var downloadTask: Task<Void, Never>?

    private var downloadPercent: Int {
        min(100, max(0, Int((downloadFraction * 100).rounded(.down))))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(L10n.string("检查更新")) {
                    Task { await checkNow() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isChecking || isDownloading || isInstalling)
                .pointingHandOnHover(enabled: !isChecking && !isDownloading && !isInstalling)

                if isChecking {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.string("正在检查更新…"))
                        .settingsBodyText()
                        .foregroundStyle(AppTheme.textSecondary)
                } else if didFail {
                    Text(L10n.string("无法检查更新"))
                        .settingsBodyText()
                        .foregroundStyle(AppTheme.textSecondary)
                } else if let evaluation {
                    statusText(for: evaluation)
                }
            }

            if case .available(let manifest) = evaluation {
                if let notes = manifest.notes {
                    Text(notes)
                        .settingsBodyText()
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    if isDownloading {
                        Button(L10n.string("取消")) {
                            cancelDownload()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .pointingHandOnHover()

                        ProgressView(value: downloadFraction, total: 1)
                            .progressViewStyle(.linear)
                            .frame(width: 88)
                        Text(String(format: L10n.string("正在下载更新… %lld%%"), downloadPercent))
                            .settingsBodyText()
                            .foregroundStyle(AppTheme.textSecondary)
                            .monospacedDigit()
                    } else if isInstalling {
                        ProgressView()
                            .controlSize(.small)
                        Text(L10n.string("正在安装更新…"))
                            .settingsBodyText()
                            .foregroundStyle(AppTheme.textSecondary)
                    } else if downloadedURL != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Button(L10n.string("马上安装")) {
                                    installNow()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .pointingHandOnHover()

                                Text(L10n.string("已下载，可以安装。"))
                                    .settingsBodyText()
                                    .foregroundStyle(AppTheme.textSecondary)
                            }

                            if let installError {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(installErrorText(installError))
                                        .settingsBodyText()
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Button(L10n.string("打开安装包")) {
                                        openDownloadedInstaller()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .pointingHandOnHover()
                                }
                            }
                        }
                    } else {
                        Button(L10n.string("下载更新")) {
                            startDownload(manifest)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .pointingHandOnHover()

                        if downloadFailed {
                            Text(L10n.string("下载失败，请稍后重试。"))
                                .settingsBodyText()
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func statusText(for evaluation: AppUpdateEvaluation) -> some View {
        switch evaluation {
        case .upToDate:
            Text(L10n.string("已是最新版本"))
                .settingsBodyText()
                .foregroundStyle(AppTheme.textSecondary)
        case .available(let manifest):
            Text(String(format: L10n.string("发现新版本 %@"), manifest.version))
                .settingsBodyText()
                .foregroundStyle(AppTheme.textPrimary)
        }
    }

    @MainActor
    private func checkNow() async {
        downloadTask?.cancel()
        downloadTask = nil
        isChecking = true
        didFail = false
        evaluation = nil
        downloadedURL = nil
        downloadFailed = false
        installError = nil
        downloadFraction = 0
        defer { isChecking = false }

        do {
            evaluation = try await checker.check(currentVersion: currentVersion)
        } catch {
            didFail = true
        }
    }

    private func startDownload(_ manifest: AppUpdateManifest) {
        downloadTask?.cancel()
        downloadTask = Task { await download(manifest) }
    }

    private func cancelDownload() {
        downloadTask?.cancel()
    }

    @MainActor
    private func download(_ manifest: AppUpdateManifest) async {
        isDownloading = true
        downloadFailed = false
        installError = nil
        downloadFraction = 0
        defer {
            isDownloading = false
            downloadTask = nil
        }

        do {
            let fileURL = try await checker.downloadInstaller(from: manifest) { fraction in
                Task { @MainActor in
                    downloadFraction = fraction
                }
            }
            guard !Task.isCancelled else { return }
            downloadFraction = 1
            downloadedURL = fileURL
        } catch is CancellationError {
            downloadedURL = nil
            downloadFailed = false
        } catch let error as AppUpdateCheckError where error == .cancelled {
            downloadedURL = nil
            downloadFailed = false
        } catch {
            downloadedURL = nil
            downloadFailed = true
        }
    }

    private func installNow() {
        guard let downloadedURL else { return }
        isInstalling = true
        installError = nil
        do {
            try AppUpdateInstaller.beginReplaceAndRelaunch(packageURL: downloadedURL)
            NSApplication.shared.terminate(nil)
        } catch let error as AppUpdateCheckError {
            installError = error
            isInstalling = false
        } catch {
            installError = .installFailed
            isInstalling = false
        }
    }

    private func installErrorText(_ error: AppUpdateCheckError) -> String {
        switch error {
        case .installNotWritable:
            return L10n.string("没有权限安装到「应用程序」。请打开安装包，把 SnapFlow 拖进「应用程序」文件夹。")
        case .installPackageUnreadable:
            return L10n.string("无法读取安装包。请打开安装包手动安装，或重新下载。")
        case .installHelperFailed:
            return L10n.string("无法开始自动安装。请打开安装包，把 SnapFlow 拖进「应用程序」文件夹。")
        default:
            return L10n.string("无法自动安装。请打开安装包，把 SnapFlow 拖进「应用程序」文件夹。")
        }
    }

    private func openDownloadedInstaller() {
        guard let downloadedURL else { return }
        NSWorkspace.shared.open(downloadedURL)
    }
}
