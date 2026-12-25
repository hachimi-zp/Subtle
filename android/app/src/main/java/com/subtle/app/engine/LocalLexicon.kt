package com.subtle.app.engine

import com.subtle.app.model.SceneKind
import org.json.JSONObject
import java.io.BufferedReader

data class WordMatch(val chinese: String, val gloss: String)

data class PhraseMatch(
    val chinese: String,
    val englishVariant: String,
    val scene: SceneKind,
    val variantIndex: Int,
    val totalVariants: Int
)

class LocalLexicon {
    private data class PhraseGroup(
        val id: Int,
        val scene: SceneKind,
        val variants: List<String>
    )

    @Volatile
    private var dictionary: Map<String, String> = emptyMap()
    @Volatile
    private var stopwords: Set<String> = emptySet()
    @Volatile
    private var phraseLookup: Map<String, PhraseGroup> = emptyMap()
    private val rotationCursor = HashMap<Int, Int>()
    private var activePhraseGroupId: Int? = null
    private var activeVariantIndex: Int? = null

    @Volatile
    var dictionaryCount: Int = 0
        private set
    @Volatile
    var phraseGroupCount: Int = 0
        private set

    fun load(
        dictionaryReader: BufferedReader?,
        phrasesJson: String?,
        stopwordsJson: String?
    ) {
        val dict = HashMap<String, String>(85_000)
        dictionaryReader?.useLines { lines ->
            for (line in lines) {
                val tab = line.indexOf('\t')
                if (tab <= 0 || tab >= line.length - 1) continue
                val key = line.substring(0, tab)
                val value = line.substring(tab + 1)
                if (key.isNotEmpty() && value.isNotEmpty()) {
                    dict[key] = value
                }
            }
        }
        dictionary = dict
        dictionaryCount = dict.size

        val stops = HashSet<String>()
        if (!stopwordsJson.isNullOrBlank()) {
            try {
                val arr = JSONObject(stopwordsJson).optJSONArray("words")
                if (arr != null) {
                    for (i in 0 until arr.length()) {
                        val w = arr.optString(i)
                        if (w.isNotEmpty()) stops.add(w)
                    }
                }
            } catch (_: Exception) {
            }
        }
        stopwords = stops

        val pLookup = HashMap<String, PhraseGroup>()
        var gCount = 0
        if (!phrasesJson.isNullOrBlank()) {
            try {
                val entries = JSONObject(phrasesJson).optJSONArray("entries")
                if (entries != null) {
                    for (idx in 0 until entries.length()) {
                        val entry = entries.optJSONObject(idx) ?: continue
                        val zhArr = entry.optJSONArray("zh") ?: continue
                        val varArr = entry.optJSONArray("variants") ?: continue
                        val variants = ArrayList<String>(varArr.length())
                        for (j in 0 until varArr.length()) {
                            val v = varArr.optString(j)
                            if (v.isNotEmpty()) variants.add(v)
                        }
                        if (variants.isEmpty()) continue
                        val group = PhraseGroup(
                            id = idx,
                            scene = SceneKind.parse(entry.optString("scene")),
                            variants = variants
                        )
                        for (j in 0 until zhArr.length()) {
                            val norm = normalizeClause(zhArr.optString(j))
                            if (norm.isNotEmpty()) {
                                pLookup[norm] = group
                            }
                        }
                        gCount++
                    }
                }
            } catch (_: Exception) {
            }
        }
        phraseLookup = pLookup
        phraseGroupCount = gCount
    }

    @Synchronized
    fun matchPhrase(clause: String): PhraseMatch? {
        val normalized = normalizeClause(clause)
        if (normalized.isEmpty()) return null
        val group = phraseLookup[normalized] ?: return null
        val count = group.variants.size

        val idx = if (activePhraseGroupId == group.id && activeVariantIndex != null) {
            activeVariantIndex!!
        } else {
            val next = (rotationCursor[group.id] ?: 0) % count
            activePhraseGroupId = group.id
            activeVariantIndex = next
            next
        }
        return PhraseMatch(normalized, group.variants[idx], group.scene, idx, count)
    }

    @Synchronized
    fun finishPhraseUtterance() {
        val gid = activePhraseGroupId
        val idx = activeVariantIndex
        if (gid != null && idx != null) {
            rotationCursor[gid] = idx + 1
        }
        activePhraseGroupId = null
        activeVariantIndex = null
    }

    fun matchTrailingWord(text: String, filterStopwords: Boolean): WordMatch? {
        val trimmed = normalizeClause(text)
        if (trimmed.isEmpty()) return null

        matchExactSuffix(trimmed, filterStopwords)?.let { return it }

        val stripped = trimmed.trimEnd { MODAL_PARTICLES.contains(it) }
        if (stripped != trimmed && stripped.isNotEmpty()) {
            return matchExactSuffix(stripped, filterStopwords)
        }
        return null
    }

    private fun matchExactSuffix(text: String, filterStopwords: Boolean): WordMatch? {
        val cjk = ArrayList<Char>(6)
        for (i in text.length - 1 downTo 0) {
            val ch = text[i]
            if (ch in '\u4E00'..'\u9FFF') {
                cjk.add(ch)
                if (cjk.size >= 6) break
            } else {
                break
            }
        }
        if (cjk.size < 2) return null
        cjk.reverse()
        val tail = cjk.joinToString("")

        for (len in minOf(6, tail.length) downTo 2) {
            val candidate = tail.substring(tail.length - len)
            if (filterStopwords && stopwords.contains(candidate)) {
                if (dictionary.containsKey(candidate)) return null
                continue
            }
            val gloss = dictionary[candidate]
            if (gloss != null) {
                return WordMatch(candidate, gloss)
            }
        }
        return null
    }

    fun extractSentenceKeywordsGloss(text: String): String? {
        val clean = normalizeClause(text)
        if (clean.length < 2) return null

        val results = ArrayList<String>(3)
        val seen = HashSet<String>()
        var idx = 0

        while (idx < clean.length && results.size < 3) {
            var matched = false
            val maxLen = minOf(6, clean.length - idx)
            for (len in maxLen downTo 2) {
                val word = clean.substring(idx, idx + len)
                if (stopwords.contains(word)) {
                    if (dictionary.containsKey(word)) {
                        idx += len
                        matched = true
                        break
                    }
                    continue
                }
                val gloss = dictionary[word]
                if (gloss != null && seen.add(word)) {
                    val first = gloss.split(" · ").firstOrNull() ?: gloss
                    results.add("$word: $first")
                    idx += len
                    matched = true
                    break
                }
            }
            if (!matched) idx++
        }
        return if (results.isEmpty()) null else results.joinToString("  ·  ")
    }

    companion object {
        private const val TRIM_PUNCT = " \t\r\n，。！？、；：,.!?;:~～…·\"'“”‘’"
        private const val MODAL_PARTICLES = "了的吧啊呢吗呀哦啦嘛哈呗"

        fun normalizeClause(text: String?): String {
            return text.orEmpty().trim { TRIM_PUNCT.contains(it) }
        }
    }
}
