import CoreGraphics
import Foundation

enum ScreenRecordingState: Equatable, Sendable {
    case idle
    case recording
    case paused
    case stopping
}

enum ScreenRecordingFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case mp4
    case gif

    var id: String { rawValue }

    var fileExtension: String { rawValue }

    var displayName: String {
        switch self {
        case .mp4: "MP4"
        case .gif: "GIF"
        }
    }
}

/// MP4 保存帧率；默认 30，与历史产品契约一致。
enum RecordingMP4FrameRate: Int, CaseIterable, Identifiable, Codable, Sendable {
    case fps15 = 15
    case fps24 = 24
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }

    var displayName: String { "\(rawValue) FPS" }

    static let `default`: RecordingMP4FrameRate = .fps30
}

/// MP4 最大分辨率档位。
/// - 分档（720p / 1080p / 2K / 4K）：整屏参考画布 = 档位（且不超过显示器原生像素）；
///   实际输出 = 画布 × 选区占屏比例。
/// - 无损：直接按选区像素（points × scale）输出。
/// - 无法获取屏幕比例时：分档回退为按最大 1080p 等比例换算；无损仍按选区像素。
/// 默认 1080p。
enum RecordingMP4MaxResolution: String, CaseIterable, Identifiable, Codable, Sendable {
    case p720
    case p1080
    case p1440
    case p2160
    case lossless

    var id: String { rawValue }

    /// 分档的整屏参考宽；无损为 `nil`。
    var maxPixelWidth: Int? {
        switch self {
        case .p720: 1_280
        case .p1080: 1_920
        case .p1440: 2_560
        case .p2160: 3_840
        case .lossless: nil
        }
    }

    /// 分档的整屏参考高；无损为 `nil`。
    var maxPixelHeight: Int? {
        switch self {
        case .p720: 720
        case .p1080: 1_080
        case .p1440: 1_440
        case .p2160: 2_160
        case .lossless: nil
        }
    }

    var isLossless: Bool { self == .lossless }

    var displayName: String {
        switch self {
        case .p720: "720p (1280×720)"
        case .p1080: "1080p (1920×1080)"
        case .p1440: "2K (2560×1440)"
        case .p2160: "4K (3840×2160)"
        case .lossless: L10n.string("无损（按选区像素）")
        }
    }

    static let `default`: RecordingMP4MaxResolution = .p1080
}

/// MP4 画质档位，主要调节目标码率；编码仍使用 H.264 High。默认「高」对齐原固定规格。
enum RecordingMP4Quality: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard
    case high
    case higher

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: L10n.string("标准")
        case .high: L10n.string("高")
        case .higher: L10n.string("更高")
        }
    }

    /// 相对原固定码率公式的倍率。
    var bitrateMultiplier: Double {
        switch self {
        case .standard: 0.70
        case .high: 1.0
        case .higher: 1.35
        }
    }

    static let `default`: RecordingMP4Quality = .high
}

/// 停止后的保存策略：每次询问 / 总是 MP4 / 总是 GIF。
enum RecordingSavePreference: String, CaseIterable, Identifiable, Sendable {
    case ask
    case alwaysMP4
    case alwaysGIF

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ask: L10n.string("每次询问")
        case .alwaysMP4: L10n.string("总是 MP4")
        case .alwaysGIF: L10n.string("总是 GIF")
        }
    }

    /// `nil` 表示需要弹窗询问。
    var fixedFormat: ScreenRecordingFormat? {
        switch self {
        case .ask: nil
        case .alwaysMP4: .mp4
        case .alwaysGIF: .gif
        }
    }
}

enum ScreenRecordingError: LocalizedError, Equatable {
    case invalidRegion
    case noDisplay
    case captureFailed
    case writerSetupFailed
    case noFrames
    case notRecording
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidRegion:
            return L10n.string("录制区域无效")
        case .noDisplay:
            return L10n.string("未找到录制目标显示器")
        case .captureFailed:
            return L10n.string("屏幕录制采集失败，请检查屏幕录制权限")
        case .writerSetupFailed:
            return L10n.string("无法准备录制文件")
        case .noFrames:
            return L10n.string("没有采集到有效视频帧")
        case .notRecording:
            return L10n.string("当前没有正在进行的录制")
        case .cancelled:
            return L10n.string("录制已取消")
        }
    }
}

struct ScreenRecordingConfiguration: Equatable, Sendable {
    /// 未传入设置时的默认帧率（与 `RecordingMP4FrameRate.default` 一致）。
    static let defaultFrameRate = RecordingMP4FrameRate.default.rawValue

    var frameRate: Int
    var maxResolution: RecordingMP4MaxResolution
    var videoQuality: RecordingMP4Quality
    var showsCursor: Bool
    var systemAudioEnabled: Bool
    var microphoneEnabled: Bool
    /// `nil` 表示系统默认输入设备。
    var microphoneDeviceUID: String?

    init(
        frameRate: Int = RecordingMP4FrameRate.default.rawValue,
        maxResolution: RecordingMP4MaxResolution = .default,
        videoQuality: RecordingMP4Quality = .default,
        showsCursor: Bool = true,
        systemAudioEnabled: Bool = false,
        microphoneEnabled: Bool = false,
        microphoneDeviceUID: String? = nil
    ) {
        self.frameRate = max(1, frameRate)
        self.maxResolution = maxResolution
        self.videoQuality = videoQuality
        self.showsCursor = showsCursor
        self.systemAudioEnabled = systemAudioEnabled
        self.microphoneEnabled = microphoneEnabled
        self.microphoneDeviceUID = microphoneDeviceUID
    }
}

struct ScreenRecordingOutput: Equatable, Sendable {
    let url: URL
    let pixelWidth: Int
    let pixelHeight: Int
    let containsSystemAudio: Bool
    /// 仅当实际写入过麦克风采样时为 true；预挂空轨不算有效麦克风音轨。
    let containsMicrophone: Bool
}

struct RecordingSystemAudioCaptureState: Sendable {
    private(set) var desiredEnabled = false
    private(set) var appliedEnabled = false
    private(set) var updateInFlight = false

    var mayWriteAudio: Bool {
        desiredEnabled && appliedEnabled && !updateInFlight
    }

    mutating func reset(desiredEnabled: Bool) {
        self.desiredEnabled = desiredEnabled
        appliedEnabled = false
        updateInFlight = false
    }

    mutating func install(appliedEnabled: Bool) {
        self.appliedEnabled = appliedEnabled
        updateInFlight = false
    }

    mutating func request(_ enabled: Bool) {
        desiredEnabled = enabled
    }

    mutating func beginNextUpdate() -> Bool? {
        guard !updateInFlight, desiredEnabled != appliedEnabled else { return nil }
        updateInFlight = true
        return desiredEnabled
    }

    mutating func completeUpdate(appliedEnabled: Bool) {
        self.appliedEnabled = appliedEnabled
        updateInFlight = false
    }

    @discardableResult
    mutating func failUpdate() -> Bool {
        desiredEnabled = appliedEnabled
        updateInFlight = false
        return appliedEnabled
    }
}

enum ScreenRecordingRegionGeometry {
    /// 选区原生像素（points × scale，偶数对齐）。
    static func nativePixelDimensions(for region: CaptureRegion) -> (width: Int, height: Int) {
        let scale = max(region.scaleFactor, 1)
        return ScreenRecordingVideoEncoding.evenDimensions(
            width: region.rectInScreenPoints.width * scale,
            height: region.rectInScreenPoints.height * scale
        )
    }

    /// 按档位换算输出像素。
    /// - 无损：直接选区像素
    /// - 分档 + 有效屏幕 bounds：画布 × 占屏比例（画布不超过显示器原生像素）
    /// - 分档 + 无法获取屏幕比例：按最大 1080p 对选区原生像素等比例换算
    static func pixelDimensions(
        for region: CaptureRegion,
        displayBounds: CGRect?,
        maxResolution: RecordingMP4MaxResolution = .default
    ) -> (width: Int, height: Int) {
        let native = nativePixelDimensions(for: region)
        if maxResolution.isLossless {
            return native
        }

        guard let displayBounds,
              displayBounds.width.isFinite,
              displayBounds.height.isFinite,
              displayBounds.width > 1,
              displayBounds.height > 1,
              let tierWidth = maxResolution.maxPixelWidth,
              let tierHeight = maxResolution.maxPixelHeight
        else {
            return ScreenRecordingVideoEncoding.cappedEvenDimensions(
                width: CGFloat(native.width),
                height: CGFloat(native.height),
                maxWidth: RecordingMP4MaxResolution.p1080.maxPixelWidth ?? 1_920,
                maxHeight: RecordingMP4MaxResolution.p1080.maxPixelHeight ?? 1_080
            )
        }

        let displayWidth = displayBounds.width
        let displayHeight = displayBounds.height
        let ratioWidth = min(max(region.rectInScreenPoints.width / displayWidth, 0), 1)
        let ratioHeight = min(max(region.rectInScreenPoints.height / displayHeight, 0), 1)

        let scale = max(region.scaleFactor, 1)
        let nativeDisplayWidth = displayWidth * scale
        let nativeDisplayHeight = displayHeight * scale
        let canvasWidth = min(CGFloat(tierWidth), nativeDisplayWidth)
        let canvasHeight = min(CGFloat(tierHeight), nativeDisplayHeight)

        return ScreenRecordingVideoEncoding.evenDimensions(
            width: canvasWidth * ratioWidth,
            height: canvasHeight * ratioHeight
        )
    }

    static func displayLocalRect(for region: CaptureRegion, displayBounds: CGRect) -> CGRect {
        ScreenGeometry.appKitGlobalRectToDisplayLocal(
            region.rectInScreenPoints,
            displayBounds: displayBounds
        )
    }
}

struct ScreenRecordingStateMachine: Sendable {
    private(set) var state: ScreenRecordingState = .idle

    @discardableResult
    mutating func start() -> Bool {
        guard state == .idle else { return false }
        state = .recording
        return true
    }

    @discardableResult
    mutating func pause() -> Bool {
        guard state == .recording else { return false }
        state = .paused
        return true
    }

    @discardableResult
    mutating func resume() -> Bool {
        guard state == .paused else { return false }
        state = .recording
        return true
    }

    @discardableResult
    mutating func beginStopping() -> Bool {
        guard state == .recording || state == .paused else { return false }
        state = .stopping
        return true
    }

    mutating func reset() {
        state = .idle
    }
}
