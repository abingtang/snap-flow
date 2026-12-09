import AVFAudio
import Foundation
import Observation

// MARK: - Voice choice

/// 系统语音候选。测试注入这份数据，不直接依赖本机已安装语音。
struct SystemSpeechVoiceCandidate: Equatable, Sendable {
    var identifier: String
    var name: String
    var language: String
    var qualityRank: Int
    var isNovelty: Bool
    var isPersonal: Bool
}

/// 把翻译语言码对应到系统语音。趣味语音和个人语音不参与选择。
enum SystemSpeechVoicePicker {
    /// `system` / `auto` / 空：从即将朗读的文本检测；具体语言码原样归一。
    static func languageCode(selection: String?, text: String) -> String? {
        let raw = selection?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty
            || raw == TranslationLanguage.systemTargetToken
            || raw == TranslationLanguage.autoSourceToken
        {
            return TranslationLanguage.detectLanguageCode(in: text)
                ?? TranslationLanguage.inferLikelySourceCode(from: text)
        }
        let resolved = TranslationLanguage.normalizePreservingRegion(raw)
        return resolved.isEmpty ? nil : resolved
    }

    /// 优先区域标签，其次同语种。越靠前越优先。
    static func preferredLanguageTags(for code: String) -> [String] {
        let key = TranslationLanguage.identityKey(code)
        let preserved = TranslationLanguage.normalizePreservingRegion(code)
        switch key {
        case "zh-hans":
            return ["zh-CN", "zh-Hans"]
        case "zh-hant":
            // 产品里的繁体不区分粤语；台湾普通话优先于香港粤语。
            return ["zh-TW", "zh-HK", "zh-Hant"]
        case "en":
            if preserved.caseInsensitiveCompare("en") != .orderedSame {
                return [preserved, "en-US", "en-GB", "en"]
            }
            return ["en-US", "en-GB", "en"]
        case "ja":
            return ["ja-JP", "ja"]
        case "ko":
            return ["ko-KR", "ko"]
        case "fr":
            if preserved.caseInsensitiveCompare("fr-CA") == .orderedSame {
                return ["fr-CA", "fr-FR", "fr"]
            }
            return ["fr-FR", "fr-CA", "fr"]
        case "de":
            return ["de-DE", "de"]
        case "es":
            if preserved.caseInsensitiveCompare("es-MX") == .orderedSame {
                return ["es-MX", "es-ES", "es"]
            }
            return ["es-ES", "es-MX", "es"]
        case "pt":
            if preserved.caseInsensitiveCompare("pt-PT") == .orderedSame {
                return ["pt-PT", "pt-BR", "pt"]
            }
            return ["pt-BR", "pt-PT", "pt"]
        default:
            var tags: [String] = []
            func append(_ tag: String) {
                let value = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { return }
                guard !tags.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) else { return }
                tags.append(value)
            }
            append(preserved)
            append(TranslationLanguage.normalize(code))
            return tags
        }
    }

    /// 同语种里跳过趣味语音和个人语音，区域更近、音质更高者优先。
    static func pick(
        languageCode: String?,
        voices: [SystemSpeechVoiceCandidate]
    ) -> SystemSpeechVoiceCandidate? {
        guard let languageCode, !languageCode.isEmpty else { return nil }
        let tags = preferredLanguageTags(for: languageCode)
        guard !tags.isEmpty else { return nil }
        let identity = TranslationLanguage.identityKey(languageCode)

        let ranked = voices.compactMap { voice -> RankedVoice? in
            guard !voice.isNovelty, !voice.isPersonal, !voice.identifier.isEmpty else { return nil }
            guard let tagIndex = tagIndex(of: voice.language, tags: tags, identity: identity) else { return nil }
            return RankedVoice(voice: voice, tagIndex: tagIndex)
        }
        return ranked.min { lhs, rhs in
            if lhs.tagIndex != rhs.tagIndex { return lhs.tagIndex < rhs.tagIndex }
            if lhs.voice.qualityRank != rhs.voice.qualityRank {
                return lhs.voice.qualityRank > rhs.voice.qualityRank
            }
            return lhs.voice.name.localizedStandardCompare(rhs.voice.name) == .orderedAscending
        }?.voice
    }

    private struct RankedVoice {
        var voice: SystemSpeechVoiceCandidate
        var tagIndex: Int
    }

    private static func tagIndex(of language: String, tags: [String], identity: String) -> Int? {
        let normalized = language.replacingOccurrences(of: "_", with: "-")
        if let index = tags.firstIndex(where: { $0.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return index
        }
        if TranslationLanguage.identityKey(normalized) == identity {
            return tags.count
        }
        return nil
    }
}

// MARK: - Playback

enum SystemSpeechToggleResult: Equatable {
    /// `usedFallbackVoice`：知道目标语言，但没有可用的系统语音，已改用系统默认语音。
    case started(usedFallbackVoice: Bool)
    case stopped
    case ignoredEmpty
}

/// 全局只有一路系统朗读。后一次会停掉前一次。
@MainActor
@Observable
final class SystemSpeechController {
    static let shared = SystemSpeechController()

    static let popupKeyPrefix = "popup:"
    static let popupSourceKey = "popup:source"
    static let overlayKey = "overlay"

    static func popupCardKey(_ id: String) -> String {
        "popup:\(id)"
    }

    static func screenKeyPrefix(_ session: AnyObject) -> String {
        "screen:\(UInt(bitPattern: ObjectIdentifier(session)))"
    }

    static func screenOCRKey(_ session: AnyObject) -> String {
        cardKey(prefix: screenKeyPrefix(session), id: "ocr")
    }

    static func ocrResultKey(_ session: AnyObject) -> String {
        "ocr:\(UInt(bitPattern: ObjectIdentifier(session)))"
    }

    static func cardKey(prefix: String, id: String) -> String {
        "\(prefix):\(id)"
    }

    static func historyKey(_ id: UUID) -> String {
        "history:\(id.uuidString)"
    }

    @ObservationIgnored private let synthesizer: AVSpeechSynthesizer
    @ObservationIgnored private let proxy: SpeechDelegateProxy
    @ObservationIgnored private var currentUtteranceID: ObjectIdentifier?
    private(set) var speakingKey: String?

    private init() {
        let synthesizer = AVSpeechSynthesizer()
        let proxy = SpeechDelegateProxy { id in
            Task { @MainActor in
                SystemSpeechController.shared.finishIfCurrent(id)
            }
        }
        self.synthesizer = synthesizer
        self.proxy = proxy
        synthesizer.delegate = proxy
    }

    func isSpeaking(_ key: String) -> Bool {
        speakingKey == key
    }

    func symbol(for key: String) -> String {
        isSpeaking(key) ? "stop.fill" : "speaker.wave.2"
    }

    func help(for key: String, idle: String) -> String {
        isSpeaking(key) ? L10n.string("停止朗读") : idle
    }

    @discardableResult
    func toggle(key: String, text: String, languageSelection: String?) -> SystemSpeechToggleResult {
        if speakingKey == key {
            stop()
            return .stopped
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .ignoredEmpty }

        stop()
        let utterance = AVSpeechUtterance(string: trimmed)
        let languageCode = SystemSpeechVoicePicker.languageCode(selection: languageSelection, text: trimmed)
        var usedFallback = false
        if let languageCode {
            if let voice = voice(for: languageCode) {
                utterance.voice = voice
            } else {
                usedFallback = true
            }
        }
        currentUtteranceID = ObjectIdentifier(utterance)
        speakingKey = key
        synthesizer.speak(utterance)
        return .started(usedFallbackVoice: usedFallback)
    }

    func stopIfSpeaking(_ key: String) {
        guard speakingKey == key else { return }
        stop()
    }

    func stop(whereKeyHasPrefix prefix: String) {
        guard let speakingKey, speakingKey.hasPrefix(prefix) else { return }
        stop()
    }

    func stop() {
        currentUtteranceID = nil
        speakingKey = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    fileprivate func finishIfCurrent(_ id: ObjectIdentifier) {
        guard currentUtteranceID == id else { return }
        currentUtteranceID = nil
        speakingKey = nil
    }

    private func voice(for languageCode: String) -> AVSpeechSynthesisVoice? {
        let candidates = AVSpeechSynthesisVoice.speechVoices().map(Self.candidate(from:))
        if let picked = SystemSpeechVoicePicker.pick(languageCode: languageCode, voices: candidates),
           let voice = AVSpeechSynthesisVoice(identifier: picked.identifier),
           !voice.voiceTraits.contains(.isNoveltyVoice),
           !voice.voiceTraits.contains(.isPersonalVoice)
        {
            return voice
        }
        for tag in SystemSpeechVoicePicker.preferredLanguageTags(for: languageCode) {
            guard let voice = AVSpeechSynthesisVoice(language: tag),
                  !voice.voiceTraits.contains(.isNoveltyVoice),
                  !voice.voiceTraits.contains(.isPersonalVoice)
            else { continue }
            return voice
        }
        return nil
    }

    private static func candidate(from voice: AVSpeechSynthesisVoice) -> SystemSpeechVoiceCandidate {
        SystemSpeechVoiceCandidate(
            identifier: voice.identifier,
            name: voice.name,
            language: voice.language,
            qualityRank: qualityRank(voice.quality),
            isNovelty: voice.voiceTraits.contains(.isNoveltyVoice),
            isPersonal: voice.voiceTraits.contains(.isPersonalVoice)
        )
    }

    private static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium:
            return 3
        case .enhanced:
            return 2
        case .default:
            return 1
        default:
            return 0
        }
    }
}

private final class SpeechDelegateProxy: NSObject, AVSpeechSynthesizerDelegate {
    let onEnd: @Sendable (ObjectIdentifier) -> Void

    init(onEnd: @escaping @Sendable (ObjectIdentifier) -> Void) {
        self.onEnd = onEnd
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        onEnd(ObjectIdentifier(utterance))
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        onEnd(ObjectIdentifier(utterance))
    }
}
