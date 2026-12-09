import XCTest
@testable import SnapFlow

final class SystemSpeechVoicePickerTests: XCTestCase {
    func testExplicitLanguageSkipsDetection() {
        XCTAssertEqual(
            SystemSpeechVoicePicker.languageCode(selection: "en-GB", text: "你好"),
            "en-GB"
        )
        XCTAssertEqual(
            SystemSpeechVoicePicker.languageCode(selection: "zh-CN", text: "Hello"),
            "zh-Hans"
        )
    }

    func testAutomaticSelectionDetectsChineseText() {
        XCTAssertNil(SystemSpeechVoicePicker.languageCode(selection: "system", text: "   "))
        XCTAssertNil(SystemSpeechVoicePicker.languageCode(selection: "auto", text: ""))
        XCTAssertEqual(
            SystemSpeechVoicePicker.languageCode(
                selection: "system",
                text: "你好世界，今天天气很好"
            ),
            "zh-Hans"
        )
    }

    func testPicksRegionalVoiceAndSkipsNovelty() {
        let voices = [
            candidate("Eddy", "zh-CN", novelty: true),
            candidate("Sinji", "zh-HK"),
            candidate("Tingting", "zh-CN"),
            candidate("Meijia", "zh-TW"),
        ]
        XCTAssertEqual(
            SystemSpeechVoicePicker.pick(languageCode: "zh-Hans", voices: voices)?.name,
            "Tingting"
        )
        XCTAssertEqual(
            SystemSpeechVoicePicker.pick(languageCode: "zh-Hant", voices: voices)?.name,
            "Meijia"
        )
    }

    func testHigherQualityWinsInsideSameRegion() {
        let voices = [
            candidate("Compact", "en-US", quality: 1),
            candidate("Premium", "en-US", quality: 3),
            candidate("Enhanced", "en-GB", quality: 2),
        ]
        XCTAssertEqual(
            SystemSpeechVoicePicker.pick(languageCode: "en", voices: voices)?.name,
            "Premium"
        )
        XCTAssertEqual(
            SystemSpeechVoicePicker.pick(languageCode: "en-GB", voices: voices)?.name,
            "Enhanced"
        )
    }

    func testPersonalAndNoveltyOnlyYieldNoVoice() {
        let voices = [
            candidate("Personal", "ja-JP", quality: 3, personal: true),
            candidate("Eddy", "ja-JP", novelty: true),
        ]
        XCTAssertNil(SystemSpeechVoicePicker.pick(languageCode: "ja", voices: voices))
    }

    func testUnknownLanguageReturnsNil() {
        XCTAssertNil(
            SystemSpeechVoicePicker.pick(
                languageCode: "xx-YY",
                voices: [candidate("Tingting", "zh-CN")]
            )
        )
        XCTAssertNil(SystemSpeechVoicePicker.pick(languageCode: nil, voices: []))
    }

    private func candidate(
        _ name: String,
        _ language: String,
        quality: Int = 1,
        novelty: Bool = false,
        personal: Bool = false
    ) -> SystemSpeechVoiceCandidate {
        SystemSpeechVoiceCandidate(
            identifier: "\(name)-\(language)",
            name: name,
            language: language,
            qualityRank: quality,
            isNovelty: novelty,
            isPersonal: personal
        )
    }
}
