import Foundation

private struct PromptsFile: Decodable {
    let systemBase: String
    let sceneDirectives: [String: String]
}

public struct ContextTurn: Equatable, Sendable {
    public let chinese: String
    public let english: String

    public init(chinese: String, english: String) {
        self.chinese = chinese
        self.english = english
    }
}

public struct LLMConfig: Sendable {
    public let baseURL: String
    public let model: String
    public let apiKey: String

    public init(baseURL: String, model: String, apiKey: String) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
    }
}

public enum LLMTranslatorError: LocalizedError {
    case invalidEndpoint
    case httpError(Int, String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "接口地址格式不正确"
        case .httpError(let code, let detail):
            return "接口返回错误 (\(code))：\(detail)"
        case .emptyResponse:
            return "模型没有返回有效译文"
        }
    }
}

public final class LLMTranslator: @unchecked Sendable {
    private let systemBase: String
    private let sceneDirectives: [SceneKind: String]
    private var cache: [String: String] = [:]
    private let cacheLock = NSLock()

    public init(promptsURL: URL?) {
        var base = """
        You are a native English subtitle localizer for a Chinese speaker passively absorbing authentic, living English while typing. Translate ONLY the latest Chinese user message into ONE single, crisp, genuinely idiomatic English line that a native speaker would actually write in that exact context. Rules: 1) Output ONLY the English line for the latest message—no explanations, no quotes, no alternatives. 2) If prior conversation turns are provided, use them strictly for pronoun/subject/tone continuity—never re-translate earlier turns. 3) Localize Chinese slang, interjections, and banter naturally instead of literally. 4) Wrap at most ONE standout idiomatic phrase (1-5 words) in double square brackets like [[get back to you]].
        """
        var directives: [SceneKind: String] = [
            .casual: "Context: Casual chat with a friend. Use relaxed, spoken, short everyday English.",
            .work: "Context: Workplace chat or email. Use natural, crisp modern workplace English.",
            .tech: "Context: Software engineering / coding / GitHub. Use authentic developer English.",
            .general: "Context: Everyday natural communication. Keep it crisp and idiomatic."
        ]

        if let url = promptsURL,
           let data = try? Data(contentsOf: url),
           let parsed = try? JSONDecoder().decode(PromptsFile.self, from: data) {
            base = parsed.systemBase
            for (k, v) in parsed.sceneDirectives {
                if let kind = SceneKind(rawValue: k) {
                    directives[kind] = v
                }
            }
        }

        self.systemBase = base
        self.sceneDirectives = directives
    }

    public static func buildMessages(
        systemPrompt: String,
        text: String,
        contextTurns: [ContextTurn]
    ) -> [[String: String]] {
        var messages: [[String: String]] = [
            ["role": "system", "content": systemPrompt]
        ]
        for turn in contextTurns.suffix(2) {
            messages.append(["role": "user", "content": turn.chinese])
            messages.append(["role": "assistant", "content": turn.english])
        }
        messages.append(["role": "user", "content": text])
        return messages
    }

    private func makeCacheKey(text: String, scene: SceneKind, contextTurns: [ContextTurn]) -> String {
        let ctxSig = contextTurns.suffix(2).map(\.chinese).joined(separator: "|")
        return "\(scene.rawValue)::\(ctxSig)::\(text)"
    }

    public func cachedTranslation(for text: String, scene: SceneKind, contextTurns: [ContextTurn] = []) -> String? {
        let key = makeCacheKey(text: text, scene: scene, contextTurns: contextTurns)
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cache[key]
    }

    private func saveCache(text: String, scene: SceneKind, contextTurns: [ContextTurn], result: String) {
        let key = makeCacheKey(text: text, scene: scene, contextTurns: contextTurns)
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if cache.count > 250 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = result
    }

    private func endpointURL(from baseURL: String) throws -> URL {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if !trimmed.hasSuffix("/chat/completions") {
            trimmed += "/chat/completions"
        }
        guard let url = URL(string: trimmed), url.scheme == "http" || url.scheme == "https" else {
            throw LLMTranslatorError.invalidEndpoint
        }
        return url
    }

    private func buildSystemPrompt(scene: SceneKind) -> String {
        let directive = sceneDirectives[scene] ?? sceneDirectives[.general] ?? ""
        return "\(systemBase)\n\(directive)"
    }

    public func streamTranslate(
        text: String,
        scene: SceneKind,
        config: LLMConfig,
        contextTurns: [ContextTurn] = []
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let cached = self.cachedTranslation(for: text, scene: scene, contextTurns: contextTurns) {
                        continuation.yield(cached)
                        continuation.finish()
                        return
                    }

                    let url = try self.endpointURL(from: config.baseURL)
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 18
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !key.isEmpty {
                        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                    }

                    let messages = Self.buildMessages(
                        systemPrompt: self.buildSystemPrompt(scene: scene),
                        text: text,
                        contextTurns: contextTurns
                    )

                    let payload: [String: Any] = [
                        "model": config.model.trimmingCharacters(in: .whitespacesAndNewlines),
                        "temperature": 0.35,
                        "max_tokens": 220,
                        "stream": true,
                        "messages": messages
                    ]
                    request.httpBody = try JSONSerialization.data(withJSONObject: payload)

                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw LLMTranslatorError.emptyResponse
                    }
                    guard (200...299).contains(http.statusCode) else {
                        var errBody = ""
                        for try await line in bytes.lines {
                            errBody += line
                            if errBody.count > 200 { break }
                        }
                        throw LLMTranslatorError.httpError(http.statusCode, errBody)
                    }

                    var accumulated = ""
                    for try await rawLine in bytes.lines {
                        if Task.isCancelled { break }
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard line.hasPrefix("data:") else { continue }
                        let dataStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if dataStr == "[DONE]" { break }
                        guard let jsonData = dataStr.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                              let choices = obj["choices"] as? [[String: Any]],
                              let delta = choices.first?["delta"] as? [String: Any],
                              let piece = delta["content"] as? String else {
                            continue
                        }
                        if !piece.isEmpty {
                            accumulated += piece
                            let singleLine = accumulated
                                .components(separatedBy: .newlines)
                                .first?
                                .trimmingCharacters(in: .whitespacesAndNewlines) ?? accumulated
                            continuation.yield(singleLine)
                        }
                    }

                    let finalText = accumulated
                        .components(separatedBy: .newlines)
                        .first?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !finalText.isEmpty {
                        self.saveCache(text: text, scene: scene, contextTurns: contextTurns, result: finalText)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func testConnection(config: LLMConfig) async throws -> String {
        var latest = ""
        for try await chunk in streamTranslate(
            text: "康神开播了，真的假的？我去，真开播了！",
            scene: .casual,
            config: config,
            contextTurns: []
        ) {
            latest = chunk
        }
        guard !latest.isEmpty else {
            throw LLMTranslatorError.emptyResponse
        }
        return latest
    }
}
