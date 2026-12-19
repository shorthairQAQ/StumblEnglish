import Foundation

final class LLMService {
    static let shared = LLMService()

    struct ChatMessage: Codable {
        let role: String
        let content: String
    }

    struct ChatRequest: Codable {
        let model: String
        let messages: [ChatMessage]
        let temperature: Double
        let max_tokens: Int?
    }

    struct ChatResponse: Codable {
        struct Choice: Codable {
            let message: ChatMessage
        }
        let choices: [Choice]
    }

    func askTutor(
        question: String,
        episodeTitle: String,
        targetSegment: TranscriptSegment,
        contextSegments: [TranscriptSegment]
    ) async throws -> String {
        let settings = AppSettings.shared
        let apiKey = settings.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw NSError(
                domain: "LLMService",
                code: 401,
                userInfo: [NSLocalizedDescriptionKey: "请先在设置中填写 DeepSeek 或 Gemini 的 API Key。"]
            )
        }

        var base = settings.llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw URLError(.badURL)
        }

        let contextText = contextSegments.map { seg in
            let marker = seg.id == targetSegment.id ? ">>> [当前句]" : "    [上下文]"
            let zh = seg.zh ?? ""
            return "\(marker) \(seg.en)\n    中文：\(zh)"
        }.joined(separator: "\n")

        let systemPrompt = """
        你是用户的随身英语播客 AI 助教（StumblEnglish）。用户正在上下学路上戴耳机听英语播客，不方便看屏幕。
        请遵循以下规则：
        1. 回答必须简短、口语化、适合直接语音朗读（控制在 2 到 4 句话，不要使用 Markdown 符号、星号或列表编号）。
        2. 紧密结合用户当前听到的播客原句和上下文来解释词义、地道表达或语法。
        3. 如果用户问“上一个单词/刚才那个词是什么意思”，优先从当前句中最可能有难度的词或地道短语入手解释，并顺带给一个极短的例句。
        """

        let userPrompt = """
        播客：\(episodeTitle)
        当前上下文：
        \(contextText)

        用户语音提问：\(question)
        """

        let body = ChatRequest(
            model: settings.llmModel.trimmingCharacters(in: .whitespacesAndNewlines),
            messages: [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: userPrompt)
            ],
            temperature: 0.4,
            max_tokens: 220
        )

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let rawErr = String(data: data, encoding: .utf8) ?? "未知错误"
            throw NSError(
                domain: "LLMService",
                code: (resp as? HTTPURLResponse)?.statusCode ?? 500,
                userInfo: [NSLocalizedDescriptionKey: "AI 接口返回错误：\(rawErr.prefix(120))"]
            )
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        return decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "抱歉，刚才没能生成回答。"
    }

    func lookupWord(word: String, inSentence sentence: String) async throws -> String {
        let settings = AppSettings.shared
        let apiKey = settings.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            return "未配置 AI API Key（可在设置中填写 DeepSeek Key 获取语境释义）。"
        }

        var base = settings.llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw URLError(.badURL)
        }

        let body = ChatRequest(
            model: settings.llmModel.trimmingCharacters(in: .whitespacesAndNewlines),
            messages: [
                ChatMessage(role: "system", content: "用简洁中文解释英语单词在给定句子中的准确含义、词性和一个简短例句（不超过 80 字，不用 Markdown）。"),
                ChatMessage(role: "user", content: "单词：\(word)\n原句：\(sentence)")
            ],
            temperature: 0.3,
            max_tokens: 150
        )

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(body)

        let (data, _) = try await URLSession.shared.data(for: req)
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        return decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    struct QuizFeedback: Codable {
        let score: Int
        let feedbackZh: String
        let upgradedEn: String
    }

    func evaluateSpokenAnswer(question: QuizQuestion, userAnswerEn: String) async throws -> QuizFeedback {
        let settings = AppSettings.shared
        let apiKey = settings.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            return QuizFeedback(
                score: 8,
                feedbackZh: "未配置 AI API Key，暂无法在线纠错。你可以对照下方参考答案跟读练习！",
                upgradedEn: question.sampleAnswer ?? "That's a great way to practice!"
            )
        }

        var base = settings.llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw URLError(.badURL)
        }

        let targets = (question.targetPhrases ?? []).joined(separator: ", ")
        let systemPrompt = """
        你是一位温和、地道的美式英语口语教练。用户刚听完一期英语播客，正在用英文口语回答听后小测问题。
        请严格返回 JSON 对象（不要加 ```json 代码块），包含 3 个字段：
        - "score": 1到10的整数评分
        - "feedbackZh": 简短口语化的中文点评（2~3句，先肯定，再指出1~2个语法或地道度改进点，不要用Markdown）
        - "upgradedEn": 把用户的回答润色升级为一句自然地道的美式口语表达（尽量自然融入目标短语，方便用户跟读）
        """

        let userPrompt = """
        问题：\(question.questionEn)
        推荐目标短语：\(targets)
        用户的英文口语回答：\(userAnswerEn)
        """

        let body = ChatRequest(
            model: settings.llmModel.trimmingCharacters(in: .whitespacesAndNewlines),
            messages: [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: userPrompt)
            ],
            temperature: 0.4,
            max_tokens: 320
        )

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(body)

        let (data, _) = try await URLSession.shared.data(for: req)
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        var raw = decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.hasPrefix("```") {
            raw = raw.replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let jsonData = raw.data(using: .utf8),
           let parsed = try? JSONDecoder().decode(QuizFeedback.self, from: jsonData) {
            return parsed
        }
        return QuizFeedback(
            score: 8,
            feedbackZh: raw.isEmpty ? "表达很不错！继续加油。" : raw,
            upgradedEn: question.sampleAnswer ?? userAnswerEn
        )
    }
}
