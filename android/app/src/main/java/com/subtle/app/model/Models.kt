package com.subtle.app.model

import org.json.JSONObject
import java.net.URI

enum class SceneKind(val apiKey: String, val chineseLabel: String) {
    CASUAL("casual", "口语"),
    WORK("work", "职场"),
    TECH("tech", "技术"),
    GENERAL("general", "日常");

    companion object {
        fun parse(raw: String?): SceneKind = when (raw?.trim()?.lowercase()) {
            "casual" -> CASUAL
            "work" -> WORK
            "tech" -> TECH
            else -> GENERAL
        }
    }
}

class AppSceneDetector(jsonText: String?) {
    private val packageToScene = HashMap<String, SceneKind>()
    private val keywordRules = ArrayList<Pair<String, SceneKind>>()
    private val ignoredPackages = HashSet<String>().apply {
        add("com.agilebits.onepassword")
        add("com.x8bit.bitwarden")
        add("keepass2android.keepass2android")
        add("com.eg.android.AlipayGphone".lowercase())
        add("com.unionpay")
        add("com.android.settings")
    }
    private val launcherPackages = HashSet<String>().apply {
        add("com.miui.home")
        add("com.huawei.android.launcher")
        add("com.hihonor.android.launcher")
        add("com.oppo.launcher")
        add("com.android.launcher")
        add("com.android.launcher3")
        add("com.bbk.launcher2")
        add("com.sec.android.app.launcher")
        add("com.google.android.apps.nexuslauncher")
        add("com.microsoft.launcher")
    }

    init {
        if (!jsonText.isNullOrBlank()) {
            try {
                val root = JSONObject(jsonText)
                val scenes = root.optJSONObject("scenes")
                if (scenes != null) {
                    val keys = scenes.keys()
                    while (keys.hasNext()) {
                        val key = keys.next()
                        val kind = SceneKind.parse(key)
                        val entry = scenes.optJSONObject(key) ?: continue
                        val bids = entry.optJSONArray("bundleIds")
                        if (bids != null) {
                            for (i in 0 until bids.length()) {
                                val bid = bids.optString(i).trim().lowercase()
                                if (bid.isNotEmpty()) packageToScene[bid] = kind
                            }
                        }
                        val kws = entry.optJSONArray("appNameKeywords")
                        if (kws != null) {
                            for (i in 0 until kws.length()) {
                                val kw = kws.optString(i).trim().lowercase()
                                if (kw.isNotEmpty()) keywordRules.add(kw to kind)
                            }
                        }
                    }
                }
                val ignored = root.optJSONArray("ignoredBundleIds")
                if (ignored != null) {
                    for (i in 0 until ignored.length()) {
                        val bid = ignored.optString(i).trim().lowercase()
                        if (bid.isNotEmpty()) ignoredPackages.add(bid)
                    }
                }
                val launchers = root.optJSONArray("androidLauncherPackages")
                if (launchers != null) {
                    for (i in 0 until launchers.length()) {
                        val pkg = launchers.optString(i).trim().lowercase()
                        if (pkg.isNotEmpty()) launcherPackages.add(pkg)
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    fun isIgnored(packageName: String?): Boolean {
        val clean = packageName?.trim()?.lowercase() ?: return false
        return clean.isNotEmpty() && ignoredPackages.contains(clean)
    }

    fun isAllowed(packageName: String?, useWhitelist: Boolean, whitelistEntries: List<String>): Boolean {
        if (isIgnored(packageName)) return false
        if (!useWhitelist) return true
        val clean = packageName?.trim()?.lowercase().orEmpty()
        if (clean.isEmpty()) return false
        for (raw in whitelistEntries) {
            val entry = raw.trim().lowercase()
            if (entry.isEmpty()) continue
            if (clean == entry || clean.contains(entry)) return true
        }
        return false
    }

    fun isLauncher(packageName: String?): Boolean {
        val clean = packageName?.trim()?.lowercase() ?: return false
        if (clean.isEmpty()) return false
        return launcherPackages.contains(clean) || clean.endsWith(".launcher") || clean.contains(".home")
    }

    fun detect(packageName: String?, appLabel: String? = null): SceneKind {
        val pkg = packageName?.trim()?.lowercase().orEmpty()
        if (pkg.isNotEmpty()) {
            packageToScene[pkg]?.let { return it }
        }
        val haystack = "$pkg ${appLabel.orEmpty().lowercase()}"
        for ((kw, kind) in keywordRules) {
            if (haystack.contains(kw)) return kind
        }
        return SceneKind.GENERAL
    }
}

enum class DisplayStyle(val chineseTitle: String) {
    MOVIE_BAR("电影字幕横条（推荐）"),
    COMPACT_PILL("轻量小胶囊")
}

enum class SubtitleFontStyle(val chineseTitle: String) {
    SANS_DEFAULT("系统清晰黑体（默认）"),
    SERIF_MOVIE("电影衬线体（Serif）"),
    MONO_TECH("等宽极客体（Monospace）"),
    SANS_LIGHT("轻盈现代体（Sans Light）"),
    SERIF_CLASSIC("经典美剧体（Classic）")
}

enum class LLMPreset(
    val displayName: String,
    val defaultBaseUrl: String,
    val defaultModel: String,
    val apiKeyPortalUrl: String?,
    val shortGuideHint: String
) {
    DEEPSEEK(
        "DeepSeek（精翻推荐 · 极低成本）",
        "https://api.deepseek.com/v1",
        "deepseek-chat",
        "https://platform.deepseek.com/api_keys",
        "推荐首选：点右侧去官网创建 API Key 复制，粘贴到下方点测试即可（日常聊微信每月仅几毛钱）。"
    ),
    ZHIPU(
        "智谱 GLM-4-Flash（官方免费可用）",
        "https://open.bigmodel.cn/api/paas/v4",
        "glm-4-flash",
        "https://open.bigmodel.cn/usercenter/apikeys",
        "零成本精翻：注册智谱开放平台，glm-4-flash 官方免费可用，复制 API Key 粘贴到下方即可。"
    ),
    SILICONFLOW(
        "硅基流动 SiliconFlow（有免费额度）",
        "https://api.siliconflow.cn/v1",
        "Qwen/Qwen2.5-7B-Instruct",
        "https://cloud.siliconflow.cn/account/ak",
        "注册送免费额度：打开硅基流动控制台创建密钥，复制粘贴到下方点测试。"
    ),
    QWEN(
        "通义千问 Qwen",
        "https://dashscope.aliyuncs.com/compatible-mode/v1",
        "qwen-turbo",
        "https://bailian.console.aliyun.com/?apiKey=1",
        "打开阿里云百炼创建 API Key，复制到下方点「测试连接并启用」。"
    ),
    KIMI(
        "月之暗面 Kimi",
        "https://api.moonshot.cn/v1",
        "moonshot-v1-8k",
        "https://platform.moonshot.cn/console/api-keys",
        "打开 Kimi 开放平台创建 API Key，复制到下方点「测试连接并启用」。"
    ),
    DOUBAO(
        "字节豆包 Doubao",
        "https://ark.cn-beijing.volces.com/api/v3",
        "doubao-1-5-lite-32k-250115",
        "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey",
        "打开火山方舟创建 API Key，复制到下方点「测试连接并启用」。"
    ),
    OPENAI(
        "OpenAI",
        "https://api.openai.com/v1",
        "gpt-4o-mini",
        "https://platform.openai.com/api-keys",
        "填入 OpenAI API Key 后点「测试连接并启用」。"
    ),
    GEMINI(
        "Google Gemini",
        "https://generativelanguage.googleapis.com/v1beta/openai",
        "gemini-2.5-flash",
        "https://aistudio.google.com/apikey",
        "填入 Google AI Studio API Key 后点「测试连接并启用」。"
    ),
    CUSTOM(
        "自定义 OpenAI 兼容接口",
        "",
        "",
        null,
        "填写任意兼容 OpenAI Chat Completions 协议的接口地址、模型名和密钥。"
    )
}

enum class DisplayTier(val badgeText: String) {
    SAVED("★ 复现"),
    WORD("词"),
    PHRASE("地道"),
    ONLINE_SENTENCE("整句"),
    IDIOMATIC_SENTENCE("AI")
}

data class TextSegment(val text: String, val isHighlighted: Boolean)

data class SubtitlePayload(
    val sourceChinese: String,
    val englishRaw: String,
    val segments: List<TextSegment>,
    val tier: DisplayTier,
    val scene: SceneKind,
    val isAfterglow: Boolean = false,
    val isStreaming: Boolean = false
) {
    companion object {
        fun create(
            sourceChinese: String,
            englishRaw: String,
            tier: DisplayTier,
            scene: SceneKind,
            isAfterglow: Boolean = false,
            isStreaming: Boolean = false
        ): SubtitlePayload = SubtitlePayload(
            sourceChinese = sourceChinese,
            englishRaw = englishRaw,
            segments = parseHighlightedText(englishRaw),
            tier = tier,
            scene = scene,
            isAfterglow = isAfterglow,
            isStreaming = isStreaming
        )

        fun parseHighlightedText(raw: String): List<TextSegment> {
            var cleaned = raw.trim()
            if (cleaned.length >= 2 &&
                ((cleaned.startsWith("\"") && cleaned.endsWith("\"")) ||
                    (cleaned.startsWith("“") && cleaned.endsWith("”")))
            ) {
                cleaned = cleaned.substring(1, cleaned.length - 1).trim()
            }

            if (!cleaned.contains("[[") && cleaned.contains("**")) {
                val sb = StringBuilder(cleaned.length)
                var inside = false
                var i = 0
                while (i < cleaned.length) {
                    if (i + 1 < cleaned.length && cleaned[i] == '*' && cleaned[i + 1] == '*') {
                        sb.append(if (inside) "]]" else "[[")
                        inside = !inside
                        i += 2
                    } else {
                        sb.append(cleaned[i])
                        i++
                    }
                }
                cleaned = sb.toString()
            }

            val segments = ArrayList<TextSegment>()
            var cursor = 0
            while (cursor < cleaned.length) {
                val openIdx = cleaned.indexOf("[[", cursor)
                if (openIdx >= 0) {
                    if (openIdx > cursor) {
                        segments.add(TextSegment(cleaned.substring(cursor, openIdx), false))
                    }
                    val contentStart = openIdx + 2
                    val closeIdx = cleaned.indexOf("]]", contentStart)
                    if (closeIdx >= 0) {
                        val inner = cleaned.substring(contentStart, closeIdx)
                        if (inner.isNotEmpty()) {
                            segments.add(TextSegment(inner, true))
                        }
                        cursor = closeIdx + 2
                    } else {
                        val partial = cleaned.substring(contentStart).replace("]", "")
                        if (partial.isNotEmpty()) {
                            segments.add(TextSegment(partial, true))
                        }
                        break
                    }
                } else {
                    val tail = cleaned.substring(cursor).replace("]]", "")
                    if (tail.isNotEmpty()) {
                        segments.add(TextSegment(tail, false))
                    }
                    break
                }
            }
            return segments
        }
    }
}

class AppSettings {
    var isEnabled: Boolean = true
    var hasCompletedOnboarding: Boolean = false
    var displayStyle: DisplayStyle = DisplayStyle.MOVIE_BAR
    var fontStyle: SubtitleFontStyle = SubtitleFontStyle.SANS_DEFAULT
    var topOffsetDp: Int = 58
    var fontSizeSp: Float = 16f
    var boxOpacity: Float = 0.86f
    var opacity: Float = 0.96f
    var displayDurationSeconds: Float = 6.0f
    var keepSubtitlePinned: Boolean = true
    var pauseTriggerMs: Long = 750L
    var touchToCopyEnabled: Boolean = false
    var enableStopwordFilter: Boolean = true
    var enableSceneAdaptation: Boolean = true
    var enableContextMemory: Boolean = true
    var showChineseSource: Boolean = true
    var localOnlyMode: Boolean = true
    var useAppWhitelist: Boolean = false
    var appWhitelistText: String = DEFAULT_ANDROID_WHITELIST
    var enableWeeklyReviewReminder: Boolean = false
    var lastWeeklyReviewMs: Long = 0L
    var enableFreeOnlineFallback: Boolean = true
    var enableLlmL3: Boolean = false
    var llmPreset: LLMPreset = LLMPreset.DEEPSEEK
    var llmBaseUrl: String = LLMPreset.DEEPSEEK.defaultBaseUrl
    var llmModel: String = LLMPreset.DEEPSEEK.defaultModel
    var llmApiKey: String = ""

    private val listeners = ArrayList<() -> Unit>()

    val parsedWhitelistEntries: List<String>
        get() = appWhitelistText
            .split(',', '，', ';', '\n', '\r')
            .map { it.trim() }
            .filter { it.isNotEmpty() }

    val isLocalLoopbackLlm: Boolean
        get() {
            val raw = llmBaseUrl.trim()
            if (raw.isEmpty()) return false
            val host = try {
                URI(raw).host?.lowercase()?.trim('[', ']')
            } catch (_: Exception) {
                null
            }
            return host == "localhost" || host == "127.0.0.1" || host == "::1"
        }

    val isWeeklyReviewDue: Boolean
        get() {
            if (!enableWeeklyReviewReminder) return false
            return (System.currentTimeMillis() - lastWeeklyReviewMs) >= (7L * 24 * 3600 * 1000)
        }

    val isLlmConfigured: Boolean
        get() = enableLlmL3 &&
            (!localOnlyMode || isLocalLoopbackLlm) &&
            llmBaseUrl.isNotBlank() &&
            llmModel.isNotBlank() &&
            llmApiKey.isNotBlank()

    companion object {
        const val DEFAULT_ANDROID_WHITELIST =
            "com.tencent.mm, com.ss.android.lark, com.alibaba.android.rimet, com.tencent.mobileqq, com.xingin.xhs"
    }

    fun applyPreset(preset: LLMPreset) {
        llmPreset = preset
        if (preset != LLMPreset.CUSTOM) {
            llmBaseUrl = preset.defaultBaseUrl
            llmModel = preset.defaultModel
        }
        notifyChanged()
    }

    fun addListener(listener: () -> Unit) {
        listeners.add(listener)
    }

    fun removeListener(listener: () -> Unit) {
        listeners.remove(listener)
    }

    fun notifyChanged() {
        for (l in listeners.toList()) {
            l.invoke()
        }
    }
}
