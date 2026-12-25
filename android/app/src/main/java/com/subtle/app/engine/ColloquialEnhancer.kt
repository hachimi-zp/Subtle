package com.subtle.app.engine

object ColloquialEnhancer {
    private val standaloneClauseMap = mapOf(
        "我去" to "Whoa",
        "我靠" to "Whoa",
        "卧槽" to "Whoa",
        "我天" to "Oh man",
        "天哪" to "Oh my gosh",
        "天呐" to "Oh my gosh",
        "哇塞" to "Whoa",
        "真的假的" to "[[For real]]?",
        "真的吗" to "[[For real]]?",
        "不是吧" to "[[No way]]?",
        "不会吧" to "[[No way]]?",
        "真开播了" to "he actually [[went live]]!",
        "真开了" to "he actually [[went live]]!",
        "真的开播了" to "he actually [[went live]]!",
        "还真开了" to "he actually [[went live]]!",
        "开播了" to "is [[live]]!",
        "下播了" to "just ended the stream",
        "笑死" to "[[I'm dying]]",
        "笑死我了" to "[[I'm dying]]",
        "笑死了" to "[[I'm dying]]",
        "好家伙" to "Good grief",
        "有一说一" to "[[To be fair]]",
        "说实话" to "[[Honestly]]",
        "老实说" to "[[Honestly]]",
        "讲真" to "[[For real]]",
        "绝了" to "[[Unbelievable]]!",
        "离谱" to "That's [[wild]]",
        "太离谱了" to "That's [[ridiculous]]",
        "牛逼" to "[[Insane]]!",
        "太强了" to "That's [[next level]]!",
        "稳了" to "It's [[in the bag]]!",
        "麻了" to "I'm [[so over it]]",
        "人麻了" to "I'm [[so over it]]",
        "破防了" to "That [[hit a nerve]]",
        "上头了" to "I'm [[totally hooked]]",
        "真香" to "Okay, it's [[actually awesome]]",
        "算了" to "[[Never mind]]",
        "算了吧" to "[[Forget it]]",
        "行吧" to "[[Fair enough]]",
        "没毛病" to "[[Makes total sense]]",
        "有道理" to "[[Fair point]]",
        "确实" to "[[True that]]",
        "懂了" to "[[Gotcha]]",
        "搞定了" to "[[All set]]",
        "完蛋了" to "We're [[screwed]]",
        "完了" to "Oh no"
    )

    private val preMtReplacements = listOf(
        "放鸽子" to "取消约会",
        "鸽了" to "临时取消不去了",
        "emo了" to "心情很低落",
        "摸鱼" to "上班偷懒",
        "摆烂" to "放弃不管了",
        "内卷" to "过度竞争",
        "拉胯" to "表现很差",
        "踩坑" to "遇到麻烦问题",
        "避坑" to "避免遇到坑",
        "兜底" to "负责处理好",
        "拉齐" to "达成一致",
        "对齐" to "沟通一致"
    )

    private val postMtReplacements = listOf(
        "is on the air" to "is live",
        "on the air" to "live",
        "started live broadcast" to "went live",
        "live broadcast" to "live stream",
        "it's real or fake" to "for real?",
        "real or fake" to "for real?",
        "I'll go," to "Whoa,",
        "I'm going," to "Whoa,"
    )

    private data class ClausePiece(val text: String, val trailingPunct: String)

    suspend fun translateEnhanced(
        input: String,
        lexicon: LocalLexicon,
        mtTranslate: suspend (String) -> String?
    ): String? {
        val pieces = splitClauses(input)
        if (pieces.isEmpty()) return null

        val needsClauseStitching = pieces.any { piece ->
            val core = piece.text.trim()
            if (standaloneClauseMap.containsKey(core)) return@any true
            if ((core.endsWith("开播了") && core.length > 3) ||
                (core.endsWith("下播了") && core.length > 3) ||
                (core.endsWith("鸽了") && core.length > 2)
            ) {
                return@any true
            }
            if (pieces.size > 1 && lexicon.matchPhrase(core) != null) {
                lexicon.finishPhraseUtterance()
                return@any true
            }
            false
        }

        if (!needsClauseStitching) {
            val prepped = applyPreMt(input)
            val rawMt = mtTranslate(prepped) ?: return null
            val polished = applyPostMt(rawMt).trim()
            return polished.ifEmpty { null }
        }

        val translatedPieces = ArrayList<String>(pieces.size)
        var usedHighlight = false

        for (piece in pieces) {
            val core = piece.text.trim()
            if (core.isEmpty()) continue
            val punct = mapPunctuation(piece.trailingPunct)
            var rendered: String? = null

            val direct = standaloneClauseMap[core]
            if (direct != null) {
                rendered = direct
            } else if (pieces.size > 1) {
                val phrase = lexicon.matchPhrase(core)
                if (phrase != null) {
                    rendered = phrase.englishVariant
                    lexicon.finishPhraseUtterance()
                }
            }

            if (rendered == null) {
                when {
                    core.endsWith("开播了") && core.length > 3 -> {
                        val subZh = core.dropLast(3)
                        val subEn = mtTranslate(subZh) ?: subZh
                        rendered = "${cleanTrailingPunct(subEn)} is [[live]]"
                    }
                    core.endsWith("下播了") && core.length > 3 -> {
                        val subZh = core.dropLast(3)
                        val subEn = mtTranslate(subZh) ?: subZh
                        rendered = "${cleanTrailingPunct(subEn)} ended the stream"
                    }
                    core.endsWith("鸽了") && core.length > 2 -> {
                        val subZh = core.dropLast(2)
                        val subEn = mtTranslate(subZh) ?: subZh
                        rendered = "${cleanTrailingPunct(subEn)} [[bailed]]"
                    }
                }
            }

            if (rendered != null) {
                var hit = rendered
                if (hit.contains("[[")) {
                    if (usedHighlight) {
                        hit = hit.replace("[[", "").replace("]]", "")
                    } else {
                        usedHighlight = true
                    }
                }
                translatedPieces.add(attachPunctuation(hit, punct))
                continue
            }

            val prepped = applyPreMt(core)
            val rawMt = mtTranslate(prepped) ?: return null
            val polished = applyPostMt(rawMt)
            translatedPieces.add(attachPunctuation(polished, punct))
        }

        val joined = translatedPieces.joinToString(" ").replace("  ", " ").trim()
        return joined.ifEmpty { null }
    }

    private fun splitClauses(text: String): List<ClausePiece> {
        val delimiters = "，。！？；,.!?;"
        val result = ArrayList<ClausePiece>()
        val current = StringBuilder()

        for (ch in text) {
            if (delimiters.contains(ch)) {
                val trimmed = current.toString().trim()
                if (trimmed.isNotEmpty()) {
                    result.add(ClausePiece(trimmed, ch.toString()))
                }
                current.setLength(0)
            } else {
                current.append(ch)
            }
        }
        val tail = current.toString().trim()
        if (tail.isNotEmpty()) {
            result.add(ClausePiece(tail, ""))
        }
        return result
    }

    private fun mapPunctuation(zhPunct: String): String = when (zhPunct) {
        "，", "," -> ","
        "。", "." -> "."
        "！", "!" -> "!"
        "？", "?" -> "?"
        "；", ";" -> ";"
        else -> ""
    }

    private fun attachPunctuation(english: String, punct: String): String {
        val trimmed = english.trim()
        if (trimmed.isEmpty()) return ""
        val last = trimmed.last()
        if (last == '?' || last == '!') return trimmed
        if (punct.isEmpty()) return trimmed
        return cleanTrailingPunct(trimmed) + punct
    }

    private fun cleanTrailingPunct(text: String): String {
        return text.trim().trimEnd { ".,;:!?。，；：！？".contains(it) }
    }

    private fun applyPreMt(text: String): String {
        var out = text
        for ((src, dst) in preMtReplacements) {
            if (out.contains(src)) out = out.replace(src, dst)
        }
        return out
    }

    private fun applyPostMt(text: String): String {
        var out = text
        for ((src, dst) in postMtReplacements) {
            out = Regex(Regex.escape(src), RegexOption.IGNORE_CASE).replace(out, dst)
        }
        return out
    }
}
