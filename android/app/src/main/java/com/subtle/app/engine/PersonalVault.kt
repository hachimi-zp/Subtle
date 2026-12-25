package com.subtle.app.engine

import com.subtle.app.model.SceneKind
import com.subtle.app.model.SubtitlePayload
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class SavedExpression(
    val id: String = UUID.randomUUID().toString(),
    val chinese: String,
    val english: String,
    val scene: SceneKind,
    val savedAtMs: Long = System.currentTimeMillis(),
    var seenCount: Int = 0,
    var lastSeenAtMs: Long = 0L
) {
    val plainEnglish: String
        get() = SubtitlePayload.parseHighlightedText(english).joinToString("") { it.text }
}

data class VaultMatch(val expression: SavedExpression, val isFuzzySimilar: Boolean)

class PersonalVault(private val storageFile: File? = null) {
    private val itemsList = ArrayList<SavedExpression>()
    private val listeners = ArrayList<() -> Unit>()
    private var activeMatchClause: String = ""
    private var activeMatchId: String? = null

    init {
        load()
    }

    @Synchronized
    fun items(): List<SavedExpression> = itemsList.toList()

    fun addListener(listener: () -> Unit) {
        listeners.add(listener)
    }

    fun removeListener(listener: () -> Unit) {
        listeners.remove(listener)
    }

    @Synchronized
    fun load() {
        val file = storageFile ?: return
        if (!file.exists()) return
        try {
            val arr = JSONArray(file.readText(Charsets.UTF_8))
            itemsList.clear()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val zh = obj.optString("chinese").trim()
                val en = obj.optString("english").trim()
                if (zh.isEmpty() || en.isEmpty()) continue
                itemsList.add(
                    SavedExpression(
                        id = obj.optString("id").ifBlank { UUID.randomUUID().toString() },
                        chinese = zh,
                        english = en,
                        scene = SceneKind.parse(obj.optString("scene")),
                        savedAtMs = obj.optLong("savedAtMs", System.currentTimeMillis()),
                        seenCount = obj.optInt("seenCount", 0),
                        lastSeenAtMs = obj.optLong("lastSeenAtMs", 0L)
                    )
                )
            }
        } catch (_: Exception) {
        }
    }

    private fun saveLocked() {
        val file = storageFile ?: return
        try {
            file.parentFile?.mkdirs()
            val arr = JSONArray()
            for (item in itemsList) {
                arr.put(
                    JSONObject()
                        .put("id", item.id)
                        .put("chinese", item.chinese)
                        .put("english", item.english)
                        .put("scene", item.scene.apiKey)
                        .put("savedAtMs", item.savedAtMs)
                        .put("seenCount", item.seenCount)
                        .put("lastSeenAtMs", item.lastSeenAtMs)
                )
            }
            file.writeText(arr.toString(2), Charsets.UTF_8)
        } catch (_: Exception) {
        }
    }

    fun saveExpression(chinese: String, englishRaw: String, scene: SceneKind): Boolean {
        val normZh = LocalLexicon.normalizeClause(chinese)
        val cleanEn = englishRaw.trim()
        if (normZh.isEmpty() || cleanEn.isEmpty() || cleanEn == "Translating…" ||
            PrivacyShield.isSensitiveText(normZh)
        ) {
            return false
        }
        val plainEn = SubtitlePayload.parseHighlightedText(cleanEn).joinToString("") { it.text }.lowercase()
        val added: Boolean
        synchronized(this) {
            val existingIdx = itemsList.indexOfFirst {
                LocalLexicon.normalizeClause(it.chinese) == normZh &&
                    it.plainEnglish.lowercase() == plainEn
            }
            if (existingIdx >= 0) {
                val existing = itemsList.removeAt(existingIdx)
                existing.lastSeenAtMs = System.currentTimeMillis()
                itemsList.add(0, existing)
                added = false
            } else {
                itemsList.add(
                    0,
                    SavedExpression(
                        chinese = normZh,
                        english = cleanEn,
                        scene = scene
                    )
                )
                while (itemsList.size > 500) {
                    itemsList.removeAt(itemsList.lastIndex)
                }
                added = true
            }
            saveLocked()
        }
        notifyChanged()
        return added
    }

    fun remove(id: String) {
        synchronized(this) {
            itemsList.removeAll { it.id == id }
            saveLocked()
        }
        notifyChanged()
    }

    fun clearAll() {
        synchronized(this) {
            itemsList.clear()
            activeMatchClause = ""
            activeMatchId = null
            saveLocked()
        }
        notifyChanged()
    }

    @Synchronized
    fun matchForNaturalRecall(rawClause: String): VaultMatch? {
        val norm = LocalLexicon.normalizeClause(rawClause)
        if (norm.isEmpty() || itemsList.isEmpty()) return null

        if (norm == activeMatchClause && activeMatchId != null) {
            val found = itemsList.firstOrNull { it.id == activeMatchId }
            if (found != null) {
                return VaultMatch(found, LocalLexicon.normalizeClause(found.chinese) != norm)
            }
        }

        val exactMatches = itemsList.filter { LocalLexicon.normalizeClause(it.chinese) == norm }
        if (exactMatches.isNotEmpty()) {
            val best = exactMatches.minWith(compareBy<SavedExpression> { it.seenCount }.thenBy { it.lastSeenAtMs })
            activeMatchClause = norm
            activeMatchId = best.id
            return VaultMatch(best, false)
        }

        val inputCjk = extractCjk(norm)
        if (inputCjk.size < 4) return null

        var bestItem: SavedExpression? = null
        var bestScore = 0.0
        for (item in itemsList) {
            val itemNorm = LocalLexicon.normalizeClause(item.chinese)
            val itemCjk = extractCjk(itemNorm)
            if (itemCjk.size < 3) continue

            if (itemNorm.length >= 4 && norm.contains(itemNorm)) {
                val coverage = itemCjk.size.toDouble() / inputCjk.size.toDouble()
                val score = maxOf(0.75, coverage)
                if (score > bestScore) {
                    bestScore = score
                    bestItem = item
                }
                continue
            }

            val sim = diceSimilarity(inputCjk, itemCjk)
            if (sim >= 0.72 && sim > bestScore) {
                bestScore = sim
                bestItem = item
            }
        }

        return bestItem?.let {
            activeMatchClause = norm
            activeMatchId = it.id
            VaultMatch(it, true)
        }
    }

    fun markRecalled(id: String) {
        synchronized(this) {
            val found = itemsList.firstOrNull { it.id == id } ?: return
            found.seenCount += 1
            found.lastSeenAtMs = System.currentTimeMillis()
            saveLocked()
        }
        notifyChanged()
    }

    @Synchronized
    fun finishUtterance() {
        activeMatchClause = ""
        activeMatchId = null
    }

    @Synchronized
    fun weeklyReviewItems(limit: Int = 7): List<SavedExpression> {
        if (itemsList.isEmpty()) return emptyList()
        val sevenDaysMs = 7L * 24 * 3600 * 1000
        val nowMs = System.currentTimeMillis()
        val recent = itemsList.filter { (nowMs - it.savedAtMs) <= sevenDaysMs }
        val pool = if (recent.isNotEmpty()) recent else itemsList
        return pool
            .sortedWith(compareBy<SavedExpression> { it.seenCount }.thenByDescending { it.savedAtMs })
            .take(limit)
    }

    private fun notifyChanged() {
        for (l in listeners.toList()) {
            l.invoke()
        }
    }

    private fun extractCjk(text: String): List<Char> {
        val list = ArrayList<Char>(text.length)
        for (ch in text) {
            if (ch in '\u4E00'..'\u9FFF') list.add(ch)
        }
        return list
    }

    private fun diceSimilarity(a: List<Char>, b: List<Char>): Double {
        if (a.isEmpty() || b.isEmpty()) return 0.0
        val freq = HashMap<Char, Int>()
        for (ch in a) freq[ch] = (freq[ch] ?: 0) + 1
        var overlap = 0
        for (ch in b) {
            val rem = freq[ch] ?: 0
            if (rem > 0) {
                overlap++
                freq[ch] = rem - 1
            }
        }
        return (2.0 * overlap) / (a.size + b.size)
    }
}
