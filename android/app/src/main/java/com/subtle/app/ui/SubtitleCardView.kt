package com.subtle.app.ui

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.TextUtils
import android.text.style.ForegroundColorSpan
import android.text.style.StyleSpan
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import com.subtle.app.model.AppSettings
import com.subtle.app.model.DisplayStyle
import com.subtle.app.model.DisplayTier
import com.subtle.app.model.SubtitleFontStyle
import com.subtle.app.model.SubtitlePayload

class SubtitleCardView(context: Context) : LinearLayout(context) {
    private val metaRow: LinearLayout
    private val chineseView: TextView
    private val badgeView: TextView
    private val englishView: TextView
    private val bgDrawable = GradientDrawable()
    private val badgeBgDrawable = GradientDrawable()

    init {
        orientation = VERTICAL
        gravity = Gravity.CENTER_HORIZONTAL
        background = bgDrawable

        metaRow = LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER
        }

        chineseView = TextView(context).apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            setTextColor(Color.argb(205, 236, 240, 248))
        }

        badgeView = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 10f)
            setPadding(dp(6f), dp(1.5f), dp(6f), dp(1.5f))
            background = badgeBgDrawable
            isSingleLine = true
        }

        metaRow.addView(
            chineseView,
            LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                gravity = Gravity.CENTER_VERTICAL
            }
        )
        metaRow.addView(
            badgeView,
            LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                leftMargin = dp(8f)
                gravity = Gravity.CENTER_VERTICAL
            }
        )

        englishView = TextView(context).apply {
            isSingleLine = false
            maxLines = 6
            ellipsize = TextUtils.TruncateAt.END
            setTextColor(Color.rgb(248, 250, 252))
            setLineSpacing(dpF(2f), 1.08f)
        }

        addView(metaRow, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = dp(3f)
        })
        addView(englishView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
    }

    fun bind(
        payload: SubtitlePayload,
        settings: AppSettings,
        actionToast: String? = null,
        maxCardWidthPx: Int = 0
    ) {
        val isMovieBar = settings.displayStyle == DisplayStyle.MOVIE_BAR
        val hPad = if (isMovieBar) dp(16f) else dp(13f)
        val vPad = if (isMovieBar) dp(9f) else dp(6.5f)
        setPadding(hPad, vPad, hPad, vPad)

        val clampedBox = settings.boxOpacity.coerceIn(0f, 1f)
        val bgAlpha = (clampedBox * 255f).toInt()
        bgDrawable.shape = GradientDrawable.RECTANGLE
        bgDrawable.cornerRadius = dpF(if (isMovieBar) 16f else 20f)
        bgDrawable.setColor(Color.argb(bgAlpha, 18, 21, 29))
        if (bgAlpha > 18) {
            bgDrawable.setStroke(
                maxOf(1, dp(0.8f)),
                Color.argb((bgAlpha * 0.34f).toInt(), 255, 255, 255)
            )
        } else {
            bgDrawable.setStroke(0, Color.TRANSPARENT)
        }

        alpha = settings.opacity.coerceIn(0.25f, 1.0f)

        val targetMaxWidth = if (maxCardWidthPx > 0) {
            (maxCardWidthPx - hPad * 2).coerceAtLeast(dp(180f))
        } else {
            (resources.displayMetrics.widthPixels - dp(44f) - hPad * 2).coerceAtLeast(dp(180f))
        }
        englishView.maxWidth = targetMaxWidth
        chineseView.maxWidth = (targetMaxWidth - dp(58f)).coerceAtLeast(dp(120f))

        // Strong dark halo when boxOpacity is transparent so white/gold text stays legible over light WeChat chats
        if (clampedBox < 0.52f) {
            englishView.setShadowLayer(8f, 0f, 1.8f, Color.argb(245, 0, 0, 0))
            chineseView.setShadowLayer(6f, 0f, 1.4f, Color.argb(235, 0, 0, 0))
        } else {
            englishView.setShadowLayer(3f, 0f, 1f, Color.argb(150, 0, 0, 0))
            chineseView.setShadowLayer(2f, 0f, 1f, Color.argb(120, 0, 0, 0))
        }

        val showZh = settings.showChineseSource && payload.sourceChinese.isNotBlank()
        val hasToast = !actionToast.isNullOrBlank()
        if (showZh || hasToast || isMovieBar) {
            metaRow.visibility = View.VISIBLE
            if (showZh) {
                chineseView.visibility = View.VISIBLE
                chineseView.text = payload.sourceChinese
                chineseView.setTextSize(
                    TypedValue.COMPLEX_UNIT_SP,
                    (settings.fontSizeSp * 0.72f).coerceIn(10.5f, 15f)
                )
            } else {
                chineseView.visibility = View.GONE
            }

            badgeBgDrawable.shape = GradientDrawable.RECTANGLE
            badgeBgDrawable.cornerRadius = dpF(8f)
            if (hasToast) {
                badgeView.visibility = View.VISIBLE
                badgeView.text = actionToast
                badgeView.setTextColor(Color.rgb(167, 243, 208))
                badgeBgDrawable.setColor(Color.argb(72, 16, 185, 129))
            } else if (isMovieBar) {
                badgeView.visibility = View.VISIBLE
                val badgeLabel = if (payload.isStreaming) {
                    "${payload.tier.badgeText} · …"
                } else {
                    payload.tier.badgeText
                }
                badgeView.text = badgeLabel
                val warmBadge = payload.tier == DisplayTier.SAVED ||
                    payload.tier == DisplayTier.PHRASE ||
                    payload.tier == DisplayTier.IDIOMATIC_SENTENCE
                if (warmBadge) {
                    badgeView.setTextColor(Color.rgb(255, 224, 140))
                    badgeBgDrawable.setColor(Color.argb(54, 255, 210, 100))
                } else {
                    badgeView.setTextColor(Color.argb(200, 226, 232, 240))
                    badgeBgDrawable.setColor(Color.argb(38, 255, 255, 255))
                }
            } else {
                badgeView.visibility = View.GONE
            }
        } else {
            metaRow.visibility = View.GONE
        }

        englishView.gravity = if (isMovieBar) Gravity.CENTER else Gravity.START
        englishView.typeface = resolveTypeface(settings.fontStyle)
        englishView.setTextSize(TypedValue.COMPLEX_UNIT_SP, settings.fontSizeSp.coerceIn(12f, 26f))

        val ssb = SpannableStringBuilder()
        val warmGold = Color.rgb(255, 219, 122)
        for (seg in payload.segments) {
            val start = ssb.length
            ssb.append(seg.text)
            val end = ssb.length
            if (seg.isHighlighted && end > start) {
                ssb.setSpan(ForegroundColorSpan(warmGold), start, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                ssb.setSpan(StyleSpan(Typeface.BOLD), start, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }
        englishView.text = ssb
    }

    private fun resolveTypeface(style: SubtitleFontStyle): Typeface = when (style) {
        SubtitleFontStyle.SANS_DEFAULT -> Typeface.create("sans-serif-medium", Typeface.NORMAL)
        SubtitleFontStyle.SERIF_MOVIE -> Typeface.SERIF
        SubtitleFontStyle.MONO_TECH -> Typeface.MONOSPACE
        SubtitleFontStyle.SANS_LIGHT -> Typeface.create("sans-serif-light", Typeface.NORMAL)
        SubtitleFontStyle.SERIF_CLASSIC -> Typeface.create("serif", Typeface.ITALIC)
    }

    private fun dp(value: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, resources.displayMetrics).toInt()

    private fun dpF(value: Float): Float =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, resources.displayMetrics)
}
