import Foundation

public final class FreeOnlineTranslator: @unchecked Sendable {
    private var cache: [String: String] = [:]
    private var googleGTXCooldownUntil: Date = .distantPast
    private var googleClients5CooldownUntil: Date = .distantPast
    private let lock = NSLock()

    public init() {}

    public func translate(_ text: String) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let cached = getCache(trimmed) {
            return cached
        }

        // Provider 1: Google GTX via POST (supports long paragraphs without URL length limits)
        if !isGoogleGTXCoolingDown() {
            if let g = await translateViaGoogleGTXPost(trimmed), isValidTranslation(g) {
                setCache(trimmed, value: g)
                return g
            }
        }

        // Provider 2: Google Chrome-ext endpoint (separate quota bucket, supports POST)
        if !isGoogleClients5CoolingDown() {
            if let c5 = await translateViaGoogleClients5(trimmed), isValidTranslation(c5) {
                setCache(trimmed, value: c5)
                return c5
            }
        }

        // Provider 3: Chunked MyMemory (splits long text into <= 110-char chunks so it never hits 500-byte limit)
        if let mm = await translateViaChunkedMyMemory(trimmed), isValidTranslation(mm) {
            setCache(trimmed, value: mm)
            return mm
        }

        return nil
    }

    private func translateViaGoogleGTXPost(_ text: String) async -> String? {
        guard let url = URL(string: "https://translate.googleapis.com/translate_a/single?client=gtx&sl=zh-CN&tl=en&dt=t") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "q", value: text)]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 429 || http.statusCode == 403 {
                setGoogleGTXCooldown(seconds: 60)
                return nil
            }
            guard (200...299).contains(http.statusCode) else { return nil }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
                  let sentences = root.first as? [Any] else {
                return nil
            }
            var parts: [String] = []
            for item in sentences {
                if let pair = item as? [Any], let translated = pair.first as? String {
                    parts.append(translated)
                }
            }
            let joined = parts.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        } catch {
            return nil
        }
    }

    private func translateViaGoogleClients5(_ text: String) async -> String? {
        guard let url = URL(string: "https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=zh-CN&tl=en") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "q", value: text)]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 429 || http.statusCode == 403 {
                setGoogleClients5Cooldown(seconds: 60)
                return nil
            }
            guard (200...299).contains(http.statusCode) else { return nil }
            let obj = try JSONSerialization.jsonObject(with: data)
            if let arr = obj as? [String], let first = arr.first {
                let cleaned = first.trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? nil : cleaned
            }
            if let nested = obj as? [[String]], let first = nested.first?.first {
                let cleaned = first.trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? nil : cleaned
            }
            return nil
        } catch {
            return nil
        }
    }

    private func translateViaChunkedMyMemory(_ text: String) async -> String? {
        let chunks = Self.splitIntoChunks(text, maxChars: 110)
        var outputs: [String] = []
        for chunk in chunks {
            guard let part = await translateSingleMyMemory(chunk) else { return nil }
            outputs.append(part)
        }
        let joined = outputs.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    private func translateSingleMyMemory(_ text: String) async -> String? {
        var components = URLComponents(string: "https://api.mymemory.translated.net/get")
        components?.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "zh-CN|en")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let responseData = root["responseData"] as? [String: Any],
                  let translated = responseData["translatedText"] as? String else {
                return nil
            }
            let cleaned = translated.trimmingCharacters(in: .whitespacesAndNewlines)
            return isValidTranslation(cleaned) ? cleaned : nil
        } catch {
            return nil
        }
    }

    private func isValidTranslation(_ text: String) -> Bool {
        let upper = text.uppercased()
        if text.isEmpty { return false }
        if upper.contains("QUERY LENGTH LIMIT") || upper.contains("MYMEMORY WARNING") {
            return false
        }
        return true
    }

    public static func splitIntoChunks(_ text: String, maxChars: Int) -> [String] {
        if text.count <= maxChars { return [text] }
        let delimiters: Set<Character> = ["。", "！", "？", "；", "，", ".", "!", "?", ";", ",", "\n"]
        var chunks: [String] = []
        var current = ""

        for ch in text {
            current.append(ch)
            if current.count >= maxChars {
                // Prefer splitting at the latest punctuation inside current buffer
                if let splitIdx = current.lastIndex(where: { delimiters.contains($0) }),
                   current.distance(from: current.startIndex, to: splitIdx) > maxChars / 3 {
                    let nextIdx = current.index(after: splitIdx)
                    chunks.append(String(current[..<nextIdx]).trimmingCharacters(in: .whitespaces))
                    current = String(current[nextIdx...]).trimmingCharacters(in: .whitespaces)
                } else {
                    chunks.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                }
            }
        }
        let rem = current.trimmingCharacters(in: .whitespaces)
        if !rem.isEmpty {
            chunks.append(rem)
        }
        return chunks
    }

    private func getCache(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return cache[key]
    }

    private func setCache(_ key: String, value: String) {
        lock.lock(); defer { lock.unlock() }
        if cache.count > 300 { cache.removeAll(keepingCapacity: true) }
        cache[key] = value
    }

    private func isGoogleGTXCoolingDown() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return Date() < googleGTXCooldownUntil
    }

    private func setGoogleGTXCooldown(seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        googleGTXCooldownUntil = Date().addingTimeInterval(seconds)
    }

    private func isGoogleClients5CoolingDown() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return Date() < googleClients5CooldownUntil
    }

    private func setGoogleClients5Cooldown(seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        googleClients5CooldownUntil = Date().addingTimeInterval(seconds)
    }
}
