package com.subtle.app.ui

import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.Window
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import com.subtle.app.model.AppSettings

class OnboardingDialog(
    context: Context,
    private val settings: AppSettings,
    private val onOpenSettingsEngineTab: (() -> Unit)? = null
) : Dialog(context) {

    private data class StepInfo(
        val badge: String,
        val title: String,
        val body: String,
        val tip: String
    )

    private val steps = listOf(
        StepInfo(
            badge = "第 1 / 3 步 · 零负担伴随",
            title = "微信原输入法打字，自动看双语字幕",
            body = "不用换掉你顺手的输入法，也没有打卡、背词和测验。\n\n平时在微信、飞书、小红书正常打中文，屏幕顶部（微信标题栏下方，完全不挡键盘）会安静浮现地道英文，靠余光自然混个脸熟。",
            tip = "小贴士：字幕默认一直常驻显示；当你回到手机桌面或锁屏时会自动收起，绝不挡图标。"
        ),
        StepInfo(
            badge = "第 2 / 3 步 · 两步开启",
            title = "点亮悬浮窗与无障碍，锁后台更稳",
            body = "首次使用只需在首页点亮两项系统开关：\n① 悬浮窗权限（展示顶部电影字幕条）\n② 无障碍输入伴随（仅读取你正在敲的输入框）\n\n密码框、支付宝、手机号与验证码会自动静默跳过。",
            tip = "国产手机必看：建议点一下首页的「省电白名单」，并在多任务界面把 Subtle 卡片下拉加锁，聊微信时不会被杀后台。"
        ),
        StepInfo(
            badge = "第 3 / 3 步 · 外观与精翻",
            title = "无框透明字幕 & 免费/极低成本口语精翻",
            body = "点击首页右上角「设置」即可自由调整：\n• 下方框体透明度（调到 0% 即无框纯电影字幕）、5 款字体、字号与上下高度\n• 翻译引擎：开箱自带免费词库与在线翻译；想要最地道的口语/弹幕神翻译，推荐在「设置 → 翻译引擎」填入 DeepSeek 或官方免费的智谱 GLM-4-Flash 密钥。",
            tip = "现在可以先在首页「即时体验区」敲两句中文，立刻感受电影字幕效果！"
        )
    )

    private var stepIndex = 0

    init {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        window?.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))

        val root = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            val pad = UiKit.dp(context, 22f)
            setPadding(pad, pad, pad, pad)
            background = UiKit.roundedBg(context, Color.WHITE, 22f)
        }

        val badgeTv = TextView(context).apply {
            setTextColor(UiKit.COLOR_ACCENT)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setTypeface(typeface, Typeface.BOLD)
            setPadding(UiKit.dp(context, 10f), UiKit.dp(context, 4f), UiKit.dp(context, 10f), UiKit.dp(context, 4f))
            background = UiKit.roundedBg(context, UiKit.COLOR_ACCENT_SOFT, 999f)
        }

        val titleTv = TextView(context).apply {
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18.5f)
            setTypeface(typeface, Typeface.BOLD)
            setPadding(0, UiKit.dp(context, 12f), 0, UiKit.dp(context, 8f))
        }

        val bodyTv = TextView(context).apply {
            setTextColor(UiKit.COLOR_TEXT_SECONDARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setLineSpacing(UiKit.dpF(context, 3f), 1.12f)
        }

        val tipBox = TextView(context).apply {
            setTextColor(Color.parseColor("#1E40AF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            setLineSpacing(UiKit.dpF(context, 2f), 1.1f)
            val p = UiKit.dp(context, 12f)
            setPadding(p, p, p, p)
            background = UiKit.roundedBg(context, UiKit.COLOR_ACCENT_SOFT, 12f)
        }

        val engineShortcutBtn = UiKit.pillButton(
            context = context,
            label = "顺手去配置 DeepSeek / 智谱免费精翻 →",
            fillColor = Color.parseColor("#FEF3C7"),
            textColor = Color.parseColor("#92400E"),
            textSizeSp = 12.5f
        ) {
            completeAndDismiss()
            onOpenSettingsEngineTab?.invoke()
        }

        val footer = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, UiKit.dp(context, 18f), 0, 0)
        }

        lateinit var prevBtn: TextView
        lateinit var nextBtn: TextView

        fun updateStepUi() {
            val s = steps[stepIndex]
            badgeTv.text = s.badge
            titleTv.text = s.title
            bodyTv.text = s.body
            tipBox.text = s.tip
            prevBtn.visibility = if (stepIndex > 0) View.VISIBLE else View.INVISIBLE
            engineShortcutBtn.visibility = if (stepIndex == steps.lastIndex && onOpenSettingsEngineTab != null) {
                View.VISIBLE
            } else {
                View.GONE
            }
            nextBtn.text = if (stepIndex == steps.lastIndex) "开始使用" else "下一步"
        }

        prevBtn = UiKit.pillButton(
            context = context,
            label = "上一步",
            fillColor = Color.parseColor("#F3F4F6"),
            textColor = UiKit.COLOR_TEXT_SECONDARY
        ) {
            if (stepIndex > 0) {
                stepIndex--
                updateStepUi()
            }
        }

        val skipBtn = TextView(context).apply {
            text = "跳过"
            setTextColor(UiKit.COLOR_TEXT_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            gravity = Gravity.CENTER
            setPadding(UiKit.dp(context, 12f), UiKit.dp(context, 6f), UiKit.dp(context, 12f), UiKit.dp(context, 6f))
            setOnClickListener { completeAndDismiss() }
        }

        nextBtn = UiKit.pillButton(
            context = context,
            label = "下一步",
            fillColor = UiKit.COLOR_ACCENT,
            textColor = Color.WHITE
        ) {
            if (stepIndex < steps.lastIndex) {
                stepIndex++
                updateStepUi()
            } else {
                completeAndDismiss()
            }
        }

        footer.addView(prevBtn)
        footer.addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
        footer.addView(skipBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            rightMargin = UiKit.dp(context, 8f)
        })
        footer.addView(nextBtn)

        root.addView(badgeTv, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))
        root.addView(titleTv)
        root.addView(bodyTv)
        root.addView(tipBox, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(context, 14f)
        })
        root.addView(engineShortcutBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(context, 10f)
        })
        root.addView(footer)

        setContentView(root)
        updateStepUi()

        val width = (context.resources.displayMetrics.widthPixels * 0.90f).toInt()
        window?.setLayout(width, WindowManager.LayoutParams.WRAP_CONTENT)
    }

    private fun completeAndDismiss() {
        if (!settings.hasCompletedOnboarding) {
            settings.hasCompletedOnboarding = true
            settings.notifyChanged()
        }
        dismiss()
    }
}
