import Foundation
import SwiftUI

enum VoiceTriggerMode: String, CaseIterable, Identifiable {
    case alwaysOn = "always_on"
    case earbudPinch = "earbud_pinch"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .alwaysOn: return "随口打断（一直开麦）"
        case .earbudPinch: return "高清捏耳机（省电高清）"
        }
    }

    var shortLabel: String {
        switch self {
        case .alwaysOn: return "随口打断"
        case .earbudPinch: return "捏耳机"
        }
    }

    var descriptionText: String {
        switch self {
        case .alwaysOn:
            return "上下学路上一直接收麦克风，听不懂直接开口说即可暂停并回答。蓝牙耳机将工作在宽带通话模式。"
        case .earbudPinch:
            return "保持蓝牙高清音质。FreeBuds Pro 3 捏 2 下（下一曲）唤醒 AI 提问，捏 3 下（上一曲）直接回退上一句。"
        }
    }
}

enum SubtitleDisplayMode: String, CaseIterable, Identifiable {
    case bilingual = "bilingual"
    case englishOnly = "english_only"
    case blind = "blind"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bilingual: return "双语"
        case .englishOnly: return "仅英"
        case .blind: return "盲听"
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @AppStorage("syncServerURL") var syncServerURL: String = "http://10.40.140.113:8765"
    @AppStorage("llmBaseURL") var llmBaseURL: String = "https://api.deepseek.com/v1"
    @AppStorage("llmAPIKey") var llmAPIKey: String = ""
    @AppStorage("llmModel") var llmModel: String = "deepseek-chat"

    @AppStorage("voiceTriggerMode") var voiceModeRaw: String = VoiceTriggerMode.alwaysOn.rawValue
    @AppStorage("requireWakeWord") var requireWakeWord: Bool = false
    @AppStorage("wakeWord") var wakeWord: String = "小英"
    @AppStorage("micRMSThreshold") var micRMSThreshold: Double = 0.025
    @AppStorage("lookbackSeconds") var lookbackSeconds: Double = 2.5

    @AppStorage("autoSkipIntro") var autoSkipIntro: Bool = true
    @AppStorage("subtitleMode") var subtitleModeRaw: String = SubtitleDisplayMode.bilingual.rawValue

    var voiceMode: VoiceTriggerMode {
        get { VoiceTriggerMode(rawValue: voiceModeRaw) ?? .alwaysOn }
        set {
            objectWillChange.send()
            voiceModeRaw = newValue.rawValue
        }
    }

    var subtitleMode: SubtitleDisplayMode {
        get { SubtitleDisplayMode(rawValue: subtitleModeRaw) ?? .bilingual }
        set {
            objectWillChange.send()
            subtitleModeRaw = newValue.rawValue
        }
    }
}
