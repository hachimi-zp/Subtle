import Foundation

public enum PrivacyShield {
    private static let secretPatterns: [NSRegularExpression] = {
        let raw = [
            // API keys & tokens
            #"(?i)(sk-[a-z0-9_-]{12,}|ghp_[a-z0-9]{16,}|AIza[0-9A-Za-z_-]{20,}|AKIA[0-9A-Z]{16}|Bearer\s+[A-Za-z0-9._-]{16,})"#,
            // Chinese mobile number (11 digits starting with 13-19)
            #"(?<!\d)1[3-9]\d{9}(?!\d)"#,
            // Chinese 18-digit ID card or 16-19 digit bank card
            #"(?<!\d)\d{15,19}[0-9Xx]?(?!\d)"#,
            // Verification codes paired with keywords
            #"(验证码|动态码|密码|口令|pin|otp|password|passwd|secret|token)\s*[:：=]?\s*[A-Za-z0-9!@#$%^&*_-]{4,}"#
        ]
        return raw.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    public static func containsChinese(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value) {
                return true
            }
        }
        return false
    }

    public static func chineseCharacterCount(_ text: String) -> Int {
        var count = 0
        for scalar in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value) {
                count += 1
            }
        }
        return count
    }

    public static func isSensitiveText(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for regex in secretPatterns {
            if regex.firstMatch(in: text, options: [], range: range) != nil {
                return true
            }
        }
        return false
    }
}
