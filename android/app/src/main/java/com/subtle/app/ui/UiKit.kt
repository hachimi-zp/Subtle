package com.subtle.app.ui

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import androidx.appcompat.widget.SwitchCompat

object UiKit {
    val COLOR_PAGE_BG = Color.parseColor("#F5F7FA")
    val COLOR_CARD_BG = Color.WHITE
    val COLOR_CARD_BORDER = Color.parseColor("#E4E8F0")
    val COLOR_TEXT_PRIMARY = Color.parseColor("#111827")
    val COLOR_TEXT_SECONDARY = Color.parseColor("#4B5563")
    val COLOR_TEXT_MUTED = Color.parseColor("#6B7280")
    val COLOR_ACCENT = Color.parseColor("#2563EB")
    val COLOR_ACCENT_SOFT = Color.parseColor("#EFF6FF")
    val COLOR_SUCCESS = Color.parseColor("#059669")
    val COLOR_SUCCESS_SOFT = Color.parseColor("#ECFDF5")
    val COLOR_WARN = Color.parseColor("#D97706")
    val COLOR_WARN_SOFT = Color.parseColor("#FFFBEB")

    fun dp(context: Context, value: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, context.resources.displayMetrics).toInt()

    fun dpF(context: Context, value: Float): Float =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, context.resources.displayMetrics)

    fun roundedBg(
        context: Context,
        fillColor: Int,
        radiusDp: Float = 16f,
        strokeColor: Int = Color.TRANSPARENT,
        strokeWidthDp: Float = 0f
    ): GradientDrawable = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        cornerRadius = dpF(context, radiusDp)
        setColor(fillColor)
        if (strokeWidthDp > 0f && strokeColor != Color.TRANSPARENT) {
            setStroke(maxOf(1, dp(context, strokeWidthDp)), strokeColor)
        }
    }

    fun cardLayout(context: Context, paddingDp: Float = 16f): LinearLayout =
        LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            val pad = dp(context, paddingDp)
            setPadding(pad, pad, pad, pad)
            background = roundedBg(context, COLOR_CARD_BG, 16f, COLOR_CARD_BORDER, 1f)
        }

    fun pillButton(
        context: Context,
        label: String,
        fillColor: Int = COLOR_ACCENT_SOFT,
        textColor: Int = COLOR_ACCENT,
        strokeColor: Int = Color.TRANSPARENT,
        textSizeSp: Float = 13f,
        bold: Boolean = true,
        onClick: () -> Unit
    ): TextView = TextView(context).apply {
        text = label
        setTextColor(textColor)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, textSizeSp)
        if (bold) setTypeface(typeface, Typeface.BOLD)
        gravity = Gravity.CENTER
        setPadding(dp(context, 13f), dp(context, 7.5f), dp(context, 13f), dp(context, 7.5f))
        background = roundedBg(
            context = context,
            fillColor = fillColor,
            radiusDp = 999f,
            strokeColor = strokeColor,
            strokeWidthDp = if (strokeColor != Color.TRANSPARENT) 1f else 0f
        )
        setOnClickListener { onClick() }
    }

    fun sectionHeader(context: Context, title: String): TextView =
        TextView(context).apply {
            text = title
            setTextColor(COLOR_TEXT_SECONDARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            setTypeface(typeface, Typeface.BOLD)
            setPadding(dp(context, 4f), dp(context, 12f), dp(context, 4f), dp(context, 6f))
        }

    fun switchRow(
        context: Context,
        title: String,
        subtitle: String? = null,
        checked: Boolean,
        onChanged: (Boolean) -> Unit
    ): Pair<LinearLayout, SwitchCompat> {
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(context, 6f), 0, dp(context, 6f))
        }
        val textCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        val titleTv = TextView(context).apply {
            text = title
            setTextColor(COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f)
        }
        textCol.addView(titleTv)
        if (!subtitle.isNullOrBlank()) {
            val subTv = TextView(context).apply {
                text = subtitle
                setTextColor(COLOR_TEXT_MUTED)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                setPadding(0, dp(context, 2f), 0, 0)
            }
            textCol.addView(subTv)
        }

        val sw = SwitchCompat(context).apply {
            isChecked = checked
            setOnCheckedChangeListener { _, isChecked -> onChanged(isChecked) }
        }

        row.addView(textCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            rightMargin = dp(context, 10f)
        })
        row.addView(sw, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))
        return row to sw
    }

    fun seekBarBlock(
        context: Context,
        title: String,
        initialValueText: String,
        maxProgress: Int,
        initialProgress: Int,
        onProgress: (Int, TextView) -> Unit
    ): Triple<LinearLayout, SeekBar, TextView> {
        val col = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, dp(context, 6f), 0, dp(context, 6f))
        }
        val topRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val labelTv = TextView(context).apply {
            text = title
            setTextColor(COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
        }
        val valueTv = TextView(context).apply {
            text = initialValueText
            setTextColor(COLOR_ACCENT)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(typeface, Typeface.BOLD)
        }
        topRow.addView(labelTv, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        topRow.addView(valueTv)

        val seek = SeekBar(context).apply {
            max = maxProgress
            progress = initialProgress.coerceIn(0, maxProgress)
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
                    if (fromUser) onProgress(progress, valueTv)
                }

                override fun onStartTrackingTouch(seekBar: SeekBar?) {}
                override fun onStopTrackingTouch(seekBar: SeekBar?) {}
            })
        }

        col.addView(topRow)
        col.addView(seek, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(context, 2f)
        })
        return Triple(col, seek, valueTv)
    }

    fun divider(context: Context): View = View(context).apply {
        setBackgroundColor(Color.parseColor("#EEF1F6"))
        layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            maxOf(1, dp(context, 1f))
        ).apply {
            topMargin = dp(context, 6f)
            bottomMargin = dp(context, 6f)
        }
    }
}
