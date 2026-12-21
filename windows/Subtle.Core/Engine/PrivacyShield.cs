using System.Text.RegularExpressions;

namespace Subtle.Core.Engine;

public static partial class PrivacyShield
{
    private static readonly Regex[] SecretPatterns =
    [
        new(@"(sk-[a-z0-9_-]{12,}|ghp_[a-z0-9]{16,}|AIza[0-9A-Za-z_-]{20,}|AKIA[0-9A-Z]{16}|Bearer\s+[A-Za-z0-9._-]{16,})", RegexOptions.IgnoreCase | RegexOptions.Compiled),
        new(@"(?<!\d)1[3-9]\d{9}(?!\d)", RegexOptions.Compiled),
        new(@"(?<!\d)\d{15,19}[0-9Xx]?(?!\d)", RegexOptions.Compiled),
        new(@"(验证码|动态码|密码|口令|pin|otp|password|passwd|secret|token)\s*[:：=]?\s*[A-Za-z0-9!@#$%^&*_-]{4,}", RegexOptions.IgnoreCase | RegexOptions.Compiled)
    ];

    public static bool ContainsChinese(string? text)
    {
        if (string.IsNullOrEmpty(text)) return false;
        foreach (var ch in text)
        {
            if (ch >= '\u4E00' && ch <= '\u9FFF') return true;
        }
        return false;
    }

    public static int ChineseCharacterCount(string? text)
    {
        if (string.IsNullOrEmpty(text)) return 0;
        var count = 0;
        foreach (var ch in text)
        {
            if (ch >= '\u4E00' && ch <= '\u9FFF') count++;
        }
        return count;
    }

    public static bool IsSensitiveText(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return false;
        foreach (var regex in SecretPatterns)
        {
            if (regex.IsMatch(text)) return true;
        }
        return false;
    }
}
