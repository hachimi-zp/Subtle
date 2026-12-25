package com.subtle.app.engine

import com.subtle.app.model.SceneKind
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

data class ContextTurn(val chinese: String, val english: String)

data class LLMConfig(val baseUrl: String, val model: String, val apiKey: String)

class LLMTranslator(promptsJson: String?) {
    private var systemBase: String =
        "You are a native English subtitle localizer for a Chinese speaker passively absorbing authentic, living English while typing. Translate ONLY the latest Chinese user message into ONE single, crisp, genuinely idiomatic English line that a native speaker would actually write in that exact context. Rules: 1) Output ONLY the English line for the latest message—no explanations, no quotes, no alternatives. 2) If prior conversation turns are provided, use them strictly for pronoun, subject, and tone continuity—never re-translate earlier turns. 3) Localize Chinese slang, internet banter, interjections, and livestream phrasing naturally instead of literally. 4) Wrap at most ONE standout idiomatic phrase or word (1-5 words) in double square brackets like [[get back to you]]."

    private val sceneDirectives = HashMap<SceneKind, String>().apply {
        put(SceneKind.CASUAL, "Context: Casual WeChat chat with friends. Use vivid, relaxed spoken everyday English.")
        put(SceneKind.WORK, "Context: Workplace chat or email. Use natural, crisp modern workplace English.")
        put(SceneKind.TECH, "Context: Software engineering or coding. Use authentic developer English.")
        put(SceneKind.GENERAL, "Context: Everyday natural communication. Keep it crisp and idiomatic.")
    }

    private val cache = HashMap<String, String>()

    init {
        if (!promptsJson.isNullOrBlank()) {
            try {
                val root = JSONObject(promptsJson)
                val base = root.optString("systemBase")
                if (base.isNotBlank()) systemBase = base
                val dirs = root.optJSONObject("sceneDirectives")
                if (dirs != null) {
                    val keys = dirs.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        sceneDirectives[SceneKind.parse(k)] = dirs.optString(k)
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun buildEndpointUrl(baseUrl: String): URL {
        var trimmed = baseUrl.trim().trimEnd('/')
        if (!trimmed.endsWith("/chat/completions", ignoreCase = true)) {
            trimmed += "/chat/completions"
        }
        if (!trimmed.startsWith("http://") && !trimmed.startsWith("https://")) {
            throw IllegalArgumentException("接口地址格式不正确")
        }
        return URL(trimmed)
    }

    private fun buildSystemPrompt(scene: SceneKind): String {
        val directive = sceneDirectives[scene] ?: sceneDirectives[SceneKind.GENERAL].orEmpty()
        return "$systemBase\n$directive"
    }

    private fun makeCacheKey(text: String, scene: SceneKind, contextTurns: List<ContextTurn>): String {
        val ctxSig = contextTurns.takeLast(2).joinToString("|") { it.chinese }
        return "${scene.apiKey}::$ctxSig::$text"
    }

    fun streamTranslate(
        text: String,
        scene: SceneKind,
        config: LLMConfig,
        contextTurns: List<ContextTurn> = emptyList()
    ): Flow<String> = flow {
        val cacheKey = makeCacheKey(text, scene, contextTurns)
        val cached = synchronized(cache) { cache[cacheKey] }
        if (!cached.isNullOrEmpty()) {
            emit(cached)
            return@flow
        }

        val url = buildEndpointUrl(config.baseUrl)
        val messagesJson = buildMessagesJson(buildSystemPrompt(scene), text, contextTurns)
        val payload = JSONObject().apply {
            put("model", config.model.trim())
            put("temperature", 0.35)
            put("max_tokens", 220)
            put("stream", true)
            put("messages", messagesJson)
        }
        val bodyBytes = payload.toString().toByteArray(Charsets.UTF_8)

        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            connectTimeout = 10_000
            readTimeout = 18_000
            setRequestProperty("Content-Type", "application/json; charset=UTF-8")
            val key = config.apiKey.trim()
            if (key.isNotEmpty()) {
                setRequestProperty("Authorization", "Bearer $key")
            }
            setFixedLengthStreamingMode(bodyBytes.size)
        }

        try {
            conn.outputStream.use { it.write(bodyBytes) }
            val code = conn.responseCode
            if (code !in 200..299) {
                val errBody = try {
                    conn.errorStream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
                } catch (_: Exception) {
                    ""
                }
                throw IllegalStateException("接口返回错误 ($code)：${errBody.take(180)}")
            }

            val acc = StringBuilder()
            conn.inputStream.bufferedReader(Charsets.UTF_8).use { reader ->
                while (true) {
                    currentCoroutineContext().ensureActive()
                    val rawLine = reader.readLine() ?: break
                    val line = rawLine.trim()
                    if (!line.startsWith("data:")) continue
                    val dataStr = line.substring(5).trim()
                    if (dataStr == "[DONE]") break

                    val piece = try {
                        val obj = JSONObject(dataStr)
                        val choices = obj.optJSONArray("choices")
                        choices?.optJSONObject(0)?.optJSONObject("delta")?.optString("content")
                    } catch (_: Exception) {
                        null
                    }
                    if (!piece.isNullOrEmpty()) {
                        acc.append(piece)
                        val firstLine = acc.toString().lineSequence().firstOrNull()?.trim().orEmpty()
                        if (firstLine.isNotEmpty()) {
                            emit(firstLine)
                        }
                    }
                }
            }

            val finalLine = acc.toString().lineSequence().firstOrNull()?.trim().orEmpty()
            if (finalLine.isNotEmpty()) {
                synchronized(cache) {
                    if (cache.size > 250) cache.clear()
                    cache[cacheKey] = finalLine
                }
            }
        } finally {
            conn.disconnect()
        }
    }.flowOn(Dispatchers.IO)

    suspend fun testConnection(config: LLMConfig): String {
        var latest = ""
        streamTranslate("康神开播了，真的假的？我去，真开播了！", SceneKind.CASUAL, config).collect {
            latest = it
        }
        if (latest.isBlank()) {
            throw IllegalStateException("模型没有返回有效译文")
        }
        return latest
    }

    companion object {
        fun buildMessagesJson(
            systemPrompt: String,
            text: String,
            contextTurns: List<ContextTurn>
        ): JSONArray {
            val arr = JSONArray()
            arr.put(JSONObject().put("role", "system").put("content", systemPrompt))
            for (turn in contextTurns.takeLast(2)) {
                arr.put(JSONObject().put("role", "user").put("content", turn.chinese))
                arr.put(JSONObject().put("role", "assistant").put("content", turn.english))
            }
            arr.put(JSONObject().put("role", "user").put("content", text))
            return arr
        }
    }
}
