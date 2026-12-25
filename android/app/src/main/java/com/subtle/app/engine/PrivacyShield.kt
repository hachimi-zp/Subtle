package com.subtle.app.engine

object PrivacyShield {
    private val secretPatterns = listOf(
        Regex("(?i)(sk-[a-z0-9_-]{12,}|ghp_[a-z0-9]{16,}|AIza[0-9A-Za-z_-]{20,}|AKIA[0-9A-Z]{16}|Bearer\\s+[A-Za-z0-9._-]{16,})"),
        Regex("(?<!\\d)1[3-9]\\d{9}(?!\\d)"),
        Regex("(?<!\\d)\\d{15,19}[0-9Xx]?(?!\\d)"),
        Regex("(?i)(验证码|动态码|密码|口令|pin|otp|password|passwd|secret|token)\\s*[:：=]?\\s*[A-Za-z0-9!@#$%^&*_-]{4,}")
    )

    fun containsChinese(text: String?): Boolean {
        if (text.isNullOrEmpty()) return false
        for (ch in text) {
            if (ch in '\u4E00'..'\u9FFF') return true
        }
        return false
    }

    fun chineseCharacterCount(text: String?): Int {
        if (text.isNullOrEmpty()) return 0
        var count = 0
        for (ch in text) {
            if (ch in '\u4E00'..'\u9FFF') count++
        }
        return count
    }

    fun isSensitiveText(text: String?): Boolean {
        if (text.isNullOrBlank()) return false
        return secretPatterns.any { it.containsMatchIn(text) }
    }
}
