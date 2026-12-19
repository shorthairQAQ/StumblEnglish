import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var assistant: VoiceAssistantManager

    var body: some View {
        NavigationStack {
            Form {
                Section("电脑 Wi-Fi 同步") {
                    TextField("http://192.168.x.x:8765", text: $settings.syncServerURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Section {
                    Picker("交互模式", selection: Binding(
                        get: { settings.voiceMode },
                        set: {
                            settings.voiceMode = $0
                            assistant.syncModeWithSettings()
                        }
                    )) {
                        ForEach(VoiceTriggerMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Text(settings.voiceMode.descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if settings.voiceMode == .alwaysOn {
                        Toggle("需要喊 AI 名字唤醒（防路人误触）", isOn: $settings.requireWakeWord)
                            .onChange(of: settings.requireWakeWord) { _, _ in
                                assistant.syncModeWithSettings()
                            }

                        if settings.requireWakeWord {
                            HStack {
                                Text("AI 名字")
                                TextField("例如：小英", text: $settings.wakeWord)
                                    .multilineTextAlignment(.trailing)
                            }
                        }

                        MicThresholdRow(
                            threshold: $settings.micRMSThreshold,
                            meter: assistant.micMeter
                        )
                        .onChange(of: settings.micRMSThreshold) { _, newVal in
                            assistant.updateCachedThreshold(newVal)
                        }
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("语速回溯补偿")
                            Spacer()
                            Text(String(format: "%.1f 秒", settings.lookbackSeconds))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.lookbackSeconds, in: 0.5...5.0, step: 0.5)
                    }
                } header: {
                    Text("通勤 AI 语音助教（FreeBuds Pro 3）")
                }

                Section {
                    HStack {
                        Button("填入 DeepSeek 预设") {
                            settings.llmBaseURL = "https://api.deepseek.com/v1"
                            settings.llmModel = "deepseek-chat"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("填入 Gemini 预设") {
                            settings.llmBaseURL = "https://generativelanguage.googleapis.com/v1beta/openai"
                            settings.llmModel = "gemini-2.5-flash"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    TextField("Base URL", text: $settings.llmBaseURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    TextField("模型名称", text: $settings.llmModel)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    SecureField("API Key", text: $settings.llmAPIKey)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("路上实时问答 AI 接口（OpenAI 兼容）")
                } footer: {
                    Text("国内通勤推荐 DeepSeek（无需代理、响应快）。“上一句 / 读中文 / 加关注”等指令完全离线，不消耗 API。")
                }

                Section("播放偏好") {
                    Toggle("打开新节目自动跳过片头广告", isOn: $settings.autoSkipIntro)
                }
            }
            .navigationTitle("设置")
        }
    }
}

private struct MicThresholdRow: View {
    @Binding var threshold: Double
    @ObservedObject var meter: MicMeterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("防路人音量阈值")
                Spacer()
                Text(String(format: "%.3f", threshold))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: $threshold, in: 0.008...0.10, step: 0.002)
            ProgressView(value: min(Double(meter.level) * 10, 1.0))
                .tint(Double(meter.level) >= threshold ? .green : .gray)
            Text("当前实时音量指示（调高可过滤路人，调低更灵敏）")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
