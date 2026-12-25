package com.subtle.app.engine

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

class FreeOnlineTranslator {
    private val cache = HashMap<String, String>()
    private var googleGtxCooldownUntilMs: Long = 0L
    private var googleClients5CooldownUntilMs: Long = 0L

    suspend fun translate(text: String): String? = withContext(Dispatchers.IO) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return@withContext null

        synchronized(cache) {
            cache[trimmed]?.let { return@withContext it }
        }

        val now = System.currentTimeMillis()
        if (now >= googleGtxCooldownUntilMs) {
            val g = translateViaGoogleGtxPost(trimmed)
            if (isValidTranslation(g)) {
                saveCache(trimmed, g!!)
                return@withContext g
            }
        }

        if (System.currentTimeMillis() >= googleClients5CooldownUntilMs) {
            val c5 = translateViaGoogleClients5(trimmed)
            if (isValidTranslation(c5)) {
                saveCache(trimmed, c5!!)
                return@withContext c5
            }
        }

        val mm = translateViaChunkedMyMemory(trimmed)
        if (isValidTranslation(mm)) {
            saveCache(trimmed, mm!!)
            return@withContext mm
        }

        null
    }

    private fun translateViaGoogleGtxPost(text: String): String? {
        return try {
            val url = URL("https://translate.googleapis.com/translate_a/single?client=gtx&sl=zh-CN&tl=en&dt=t")
            val body = "q=" + URLEncoder.encode(text, "UTF-8")
            val (code, raw) = httpPostForm(url, body)
            if (code == 429 || code == 403) {
                googleGtxCooldownUntilMs = System.currentTimeMillis() + 60_000L
                return null
            }
            if (code !in 200..299 || raw.isBlank()) return null

            val root = JSONArray(raw)
            val sentences = root.optJSONArray(0) ?: return null
            val sb = StringBuilder()
            for (i in 0 until sentences.length()) {
                val pair = sentences.optJSONArray(i) ?: continue
                val piece = pair.optString(0)
                if (piece.isNotEmpty()) sb.append(piece)
            }
            sb.toString().trim().ifEmpty { null }
        } catch (_: Exception) {
            null
        }
    }

    private fun translateViaGoogleClients5(text: String): String? {
        return try {
            val url = URL("https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=zh-CN&tl=en")
            val body = "q=" + URLEncoder.encode(text, "UTF-8")
            val (code, raw) = httpPostForm(url, body)
            if (code == 429 || code == 403) {
                googleClients5CooldownUntilMs = System.currentTimeMillis() + 60_000L
                return null
            }
            if (code !in 200..299 || raw.isBlank()) return null

            val arr = JSONArray(raw)
            if (arr.length() == 0) return null
            val firstNested = arr.optJSONArray(0)
            val out = if (firstNested != null) firstNested.optString(0) else arr.optString(0)
            out.trim().ifEmpty { null }
        } catch (_: Exception) {
            null
        }
    }

    private fun translateViaChunkedMyMemory(text: String): String? {
        val chunks = splitIntoChunks(text, 110)
        val outputs = ArrayList<String>(chunks.size)
        for (chunk in chunks) {
            val part = translateSingleMyMemory(chunk) ?: return null
            outputs.add(part)
        }
        return outputs.joinToString(" ").trim().ifEmpty { null }
    }

    private fun translateSingleMyMemory(text: String): String? {
        return try {
            val q = URLEncoder.encode(text, "UTF-8")
            val conn = (URL("https://api.mymemory.translated.net/get?q=$q&langpair=zh-CN%7Cen")
                .openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 7000
                readTimeout = 7000
                setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14)")
            }
            try {
                if (conn.responseCode !in 200..299) return null
                val raw = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                val rd = JSONObject(raw).optJSONObject("responseData") ?: return null
                val tt = rd.optString("translatedText").trim()
                if (isValidTranslation(tt)) tt else null
            } finally {
                conn.disconnect()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun httpPostForm(url: URL, formBody: String): Pair<Int, String> {
        val bytes = formBody.toByteArray(Charsets.UTF_8)
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            connectTimeout = 7000
            readTimeout = 7000
            setRequestProperty("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
            setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14)")
            setFixedLengthStreamingMode(bytes.size)
        }
        return try {
            conn.outputStream.use { it.write(bytes) }
            val code = conn.responseCode
            val text = if (code in 200..299) {
                conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            } else {
                ""
            }
            code to text
        } finally {
            conn.disconnect()
        }
    }

    private fun isValidTranslation(text: String?): Boolean {
        if (text.isNullOrBlank()) return false
        val upper = text.uppercase()
        return !upper.contains("QUERY LENGTH LIMIT") && !upper.contains("MYMEMORY WARNING")
    }

    private fun saveCache(key: String, value: String) {
        synchronized(cache) {
            if (cache.size > 300) cache.clear()
            cache[key] = value
        }
    }

    companion object {
        fun splitIntoChunks(text: String, maxChars: Int): List<String> {
            if (text.length <= maxChars) return listOf(text)
            val delimiters = "。！？；，.!?;\n,"
            val chunks = ArrayList<String>()
            val current = StringBuilder()

            for (ch in text) {
                current.append(ch)
                if (current.length >= maxChars) {
                    val str = current.toString()
                    var splitIdx = -1
                    for (i in str.length - 1 downTo (maxChars / 3 + 1)) {
                        if (delimiters.contains(str[i])) {
                            splitIdx = i
                            break
                        }
                    }
                    if (splitIdx >= 0) {
                        chunks.add(str.substring(0, splitIdx + 1).trim())
                        current.setLength(0)
                        current.append(str.substring(splitIdx + 1).trimStart())
                    } else {
                        chunks.add(str.trim())
                        current.setLength(0)
                    }
                }
            }
            val rem = current.toString().trim()
            if (rem.isNotEmpty()) chunks.add(rem)
            return chunks
        }
    }
}
