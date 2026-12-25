package com.subtle.app.ui

import android.app.Dialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.Window
import android.view.WindowManager
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.TextView
import com.subtle.app.R
import com.subtle.app.engine.LLMConfig
import com.subtle.app.engine.SavedExpression
import com.subtle.app.model.DisplayStyle
import com.subtle.app.model.DisplayTier
import com.subtle.app.model.LLMPreset
import com.subtle.app.model.SceneKind
import com.subtle.app.model.SubtitleFontStyle
import com.subtle.app.model.SubtitlePayload
import com.subtle.app.service.AppContainer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

class SettingsDialog(
    context: Context,
    private val container: AppContainer,
    initialTab: Int = 0
) : Dialog(context, R.style.Theme_Subtle) {

    private val settings get() = container.settings
    private val uiScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var activeTab = initialTab.coerceIn(0, 3)

    private lateinit var vaultWeeklyContainer: LinearLayout
    private lateinit var vaultAllContainer: LinearLayout
    private lateinit var vaultCountTitle: TextView

    private val samplePayload = SubtitlePayload.create(
        sourceChinese = "这件事我来兜底",
        englishRaw = "I've [[got this covered]].",
        tier = DisplayTier.PHRASE,
        scene = SceneKind.WORK
    )
    private lateinit var previewCard: SubtitleCardView

    init {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)

        val root = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(UiKit.COLOR_PAGE_BG)
        }

        // Top navigation bar
        val topBar = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(UiKit.dp(context, 16f), UiKit.dp(context, 14f), UiKit.dp(context, 16f), UiKit.dp(context, 10f))
            setBackgroundColor(Color.WHITE)
        }

        val titleTv = TextView(context).apply {
            text = "偏好设置"
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
            setTypeface(typeface, Typeface.BOLD)
        }

        val testTopBtn = UiKit.pillButton(
            context = context,
            label = "顶部预览",
            fillColor = Color.parseColor("#F3F4F6"),
            textColor = UiKit.COLOR_TEXT_SECONDARY,
            textSizeSp = 12.5f
        ) {
            container.pipeline.showPreviewSample()
        }

        val doneBtn = UiKit.pillButton(
            context = context,
            label = "完成",
            fillColor = UiKit.COLOR_ACCENT,
            textColor = Color.WHITE,
            textSizeSp = 13f
        ) {
            dismiss()
        }

        topBar.addView(titleTv, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        topBar.addView(testTopBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            rightMargin = UiKit.dp(context, 8f)
        })
        topBar.addView(doneBtn)

        // Custom 3-pill segmented control (never truncates into "...")
        val segmentWrap = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            val p = UiKit.dp(context, 4f)
            setPadding(p, p, p, p)
            background = UiKit.roundedBg(context, Color.parseColor("#E5E9F2"), 12f)
        }

        val tabTitles = listOf("外观与字体", "时长与通用", "翻译引擎", "表达库")
        val tabButtons = ArrayList<TextView>(4)
        val tabPages = listOf(
            buildAppearanceTab(context),
            buildGeneralTab(context),
            buildEngineTab(context),
            buildVaultTab(context)
        )

        val pageHost = FrameLayout(context)
        for (page in tabPages) {
            pageHost.addView(page, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT
            ))
        }

        fun selectTab(index: Int) {
            activeTab = index
            for (i in tabButtons.indices) {
                val selected = i == index
                val btn = tabButtons[i]
                btn.setTextColor(if (selected) UiKit.COLOR_TEXT_PRIMARY else UiKit.COLOR_TEXT_MUTED)
                btn.setTypeface(null, if (selected) Typeface.BOLD else Typeface.NORMAL)
                btn.background = if (selected) {
                    UiKit.roundedBg(context, Color.WHITE, 9f)
                } else {
                    null
                }
                tabPages[i].visibility = if (selected) View.VISIBLE else View.GONE
            }
            if (index == 3) {
                refreshVaultSection(context)
            }
        }

        for (i in tabTitles.indices) {
            val btn = TextView(context).apply {
                text = tabTitles[i]
                gravity = Gravity.CENTER
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                setPadding(0, UiKit.dp(context, 8f), 0, UiKit.dp(context, 8f))
                setOnClickListener { selectTab(i) }
            }
            tabButtons.add(btn)
            segmentWrap.addView(btn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        }

        val segmentOuter = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.WHITE)
            setPadding(UiKit.dp(context, 16f), 0, UiKit.dp(context, 16f), UiKit.dp(context, 12f))
            addView(segmentWrap)
        }

        val scrollView = ScrollView(context).apply {
            isFillViewport = true
            val pad = UiKit.dp(context, 16f)
            setPadding(pad, UiKit.dp(context, 10f), pad, UiKit.dp(context, 28f))
            clipToPadding = false
            addView(pageHost)
        }

        val footerHint = TextView(context).apply {
            text = "所有修改实时生效并自动保存"
            setTextColor(UiKit.COLOR_TEXT_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            gravity = Gravity.CENTER
            setPadding(0, UiKit.dp(context, 6f), 0, UiKit.dp(context, 10f))
            setBackgroundColor(UiKit.COLOR_PAGE_BG)
        }

        root.addView(topBar)
        root.addView(segmentOuter)
        root.addView(scrollView, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            0,
            1f
        ))
        root.addView(footerHint)

        setContentView(root)
        window?.setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT)
        selectTab(activeTab)

        setOnDismissListener {
            uiScope.cancel()
        }
    }

    private fun refreshInlinePreview() {
        if (::previewCard.isInitialized) {
            previewCard.bind(
                payload = samplePayload,
                settings = settings,
                maxCardWidthPx = context.resources.displayMetrics.widthPixels - UiKit.dp(context, 72f)
            )
        }
    }

    private fun buildAppearanceTab(context: Context): LinearLayout {
        val col = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }

        // Dark stage preview card
        val stage = FrameLayout(context).apply {
            val pad = UiKit.dp(context, 18f)
            setPadding(pad, UiKit.dp(context, 22f), pad, UiKit.dp(context, 22f))
            background = UiKit.roundedBg(context, Color.parseColor("#232B3D"), 18f)
        }
        previewCard = SubtitleCardView(context)
        stage.addView(previewCard, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.CENTER
        ))
        refreshInlinePreview()
        col.addView(stage)

        // Style & Font section
        col.addView(UiKit.sectionHeader(context, "样式与字体"))
        val styleCard = UiKit.cardLayout(context)

        val modeLabel = TextView(context).apply {
            text = "展示形态"
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
        }
        styleCard.addView(modeLabel)

        val styleRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, UiKit.dp(context, 8f), 0, UiKit.dp(context, 8f))
        }
        lateinit var movieBtn: TextView
        lateinit var pillBtn: TextView

        fun updateStyleButtons() {
            val isMovie = settings.displayStyle == DisplayStyle.MOVIE_BAR
            movieBtn.background = UiKit.roundedBg(
                context,
                if (isMovie) UiKit.COLOR_ACCENT_SOFT else Color.parseColor("#F3F4F6"),
                10f,
                if (isMovie) UiKit.COLOR_ACCENT else Color.TRANSPARENT,
                1f
            )
            movieBtn.setTextColor(if (isMovie) UiKit.COLOR_ACCENT else UiKit.COLOR_TEXT_SECONDARY)
            pillBtn.background = UiKit.roundedBg(
                context,
                if (!isMovie) UiKit.COLOR_ACCENT_SOFT else Color.parseColor("#F3F4F6"),
                10f,
                if (!isMovie) UiKit.COLOR_ACCENT else Color.TRANSPARENT,
                1f
            )
            pillBtn.setTextColor(if (!isMovie) UiKit.COLOR_ACCENT else UiKit.COLOR_TEXT_SECONDARY)
        }

        movieBtn = UiKit.pillButton(context, "电影字幕横条（推荐）") {
            settings.displayStyle = DisplayStyle.MOVIE_BAR
            settings.notifyChanged()
            updateStyleButtons()
            refreshInlinePreview()
        }
        pillBtn = UiKit.pillButton(context, "轻量小胶囊") {
            settings.displayStyle = DisplayStyle.COMPACT_PILL
            settings.notifyChanged()
            updateStyleButtons()
            refreshInlinePreview()
        }
        updateStyleButtons()

        styleRow.addView(movieBtn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            rightMargin = UiKit.dp(context, 8f)
        })
        styleRow.addView(pillBtn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        styleCard.addView(styleRow)
        styleCard.addView(UiKit.divider(context))

        val fontTitle = TextView(context).apply {
            text = "字幕字体"
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setPadding(0, UiKit.dp(context, 4f), 0, UiKit.dp(context, 4f))
        }
        styleCard.addView(fontTitle)

        val fonts = SubtitleFontStyle.values()
        val fontSpinner = Spinner(context).apply {
            adapter = ArrayAdapter(
                context,
                android.R.layout.simple_spinner_dropdown_item,
                fonts.map { it.chineseTitle }
            )
            setSelection(fonts.indexOf(settings.fontStyle).coerceAtLeast(0))
            onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
                override fun onItemSelected(parent: AdapterView<*>?, view: View?, pos: Int, id: Long) {
                    val chosen = fonts[pos]
                    if (settings.fontStyle != chosen) {
                        settings.fontStyle = chosen
                        settings.notifyChanged()
                        refreshInlinePreview()
                    }
                }

                override fun onNothingSelected(parent: AdapterView<*>?) {}
            }
        }
        styleCard.addView(fontSpinner)
        styleCard.addView(UiKit.divider(context))

        val (zhRow, _) = UiKit.switchRow(
            context = context,
            title = "在英文上方显示对应中文小字",
            checked = settings.showChineseSource
        ) { checked ->
            settings.showChineseSource = checked
            settings.notifyChanged()
            refreshInlinePreview()
        }
        styleCard.addView(zhRow)
        col.addView(styleCard)

        // Opacity, size & position section
        col.addView(UiKit.sectionHeader(context, "框体透明度、字号与屏幕位置"))
        val dimCard = UiKit.cardLayout(context)

        val (boxBlock, _, _) = UiKit.seekBarBlock(
            context = context,
            title = "下方框体透明度（0% 为无框纯电影字幕）",
            initialValueText = "${(settings.boxOpacity * 100).roundToInt()}%",
            maxProgress = 100,
            initialProgress = (settings.boxOpacity * 100).roundToInt()
        ) { p, tv ->
            settings.boxOpacity = p / 100f
            tv.text = "$p%"
            settings.notifyChanged()
            refreshInlinePreview()
        }
        dimCard.addView(boxBlock)
        dimCard.addView(UiKit.divider(context))

        val (opBlock, _, _) = UiKit.seekBarBlock(
            context = context,
            title = "字幕整体透明度",
            initialValueText = "${(settings.opacity * 100).roundToInt()}%",
            maxProgress = 65,
            initialProgress = ((settings.opacity - 0.35f) * 100).roundToInt()
        ) { p, tv ->
            val actual = 35 + p
            settings.opacity = actual / 100f
            tv.text = "$actual%"
            settings.notifyChanged()
            refreshInlinePreview()
        }
        dimCard.addView(opBlock)
        dimCard.addView(UiKit.divider(context))

        val (sizeBlock, _, _) = UiKit.seekBarBlock(
            context = context,
            title = "字幕字号",
            initialValueText = "${settings.fontSizeSp.roundToInt()} sp",
            maxProgress = 12,
            initialProgress = (settings.fontSizeSp.roundToInt() - 13)
        ) { p, tv ->
            val sp = 13 + p
            settings.fontSizeSp = sp.toFloat()
            tv.text = "$sp sp"
            settings.notifyChanged()
            refreshInlinePreview()
        }
        dimCard.addView(sizeBlock)
        dimCard.addView(UiKit.divider(context))

        val (posBlock, _, _) = UiKit.seekBarBlock(
            context = context,
            title = "距屏幕顶部距离（默认微信标题栏下方）",
            initialValueText = "${settings.topOffsetDp} dp",
            maxProgress = 440,
            initialProgress = (settings.topOffsetDp - 24)
        ) { p, tv ->
            val dpVal = 24 + p
            settings.topOffsetDp = dpVal
            tv.text = "$dpVal dp"
            settings.notifyChanged()
        }
        dimCard.addView(posBlock)

        col.addView(dimCard)
        return col
    }

    private fun buildGeneralTab(context: Context): LinearLayout {
        val col = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }

        col.addView(UiKit.sectionHeader(context, "字幕停留时长"))
        val durCard = UiKit.cardLayout(context)

        lateinit var durationSliderWrap: LinearLayout
        val (pinRow, pinSwitch) = UiKit.switchRow(
            context = context,
            title = "字幕一直常驻显示（推荐）",
            subtitle = "开启后不会因翻译稍慢而提前消失；回到手机桌面或锁屏时会自动收起",
            checked = settings.keepSubtitlePinned
        ) { checked ->
            settings.keepSubtitlePinned = checked
            durationSliderWrap.visibility = if (checked) View.GONE else View.VISIBLE
            settings.notifyChanged()
        }
        durCard.addView(pinRow)

        val presetRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, UiKit.dp(context, 8f), 0, UiKit.dp(context, 4f))
        }

        val (durBlock, durSeek, durTv) = UiKit.seekBarBlock(
            context = context,
            title = "自动淡出时长",
            initialValueText = "${settings.displayDurationSeconds.roundToInt()} 秒",
            maxProgress = 28,
            initialProgress = (settings.displayDurationSeconds.roundToInt() - 2)
        ) { p, tv ->
            val sec = 2 + p
            settings.displayDurationSeconds = sec.toFloat()
            tv.text = "$sec 秒"
            settings.notifyChanged()
        }
        durationSliderWrap = durBlock
        durationSliderWrap.visibility = if (settings.keepSubtitlePinned) View.GONE else View.VISIBLE

        val quickOptions = listOf(3 to "3秒", 6 to "6秒", 12 to "12秒", -1 to "常驻")
        for ((sec, label) in quickOptions) {
            val chip = UiKit.pillButton(
                context = context,
                label = label,
                fillColor = Color.parseColor("#F3F4F6"),
                textColor = UiKit.COLOR_TEXT_PRIMARY,
                textSizeSp = 12f
            ) {
                if (sec < 0) {
                    settings.keepSubtitlePinned = true
                    pinSwitch.isChecked = true
                    durationSliderWrap.visibility = View.GONE
                } else {
                    settings.keepSubtitlePinned = false
                    settings.displayDurationSeconds = sec.toFloat()
                    pinSwitch.isChecked = false
                    durSeek.progress = (sec - 2).coerceIn(0, 28)
                    durTv.text = "$sec 秒"
                    durationSliderWrap.visibility = View.VISIBLE
                }
                settings.notifyChanged()
            }
            presetRow.addView(chip, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                rightMargin = UiKit.dp(context, 6f)
            })
        }
        durCard.addView(presetRow)
        durCard.addView(durationSliderWrap)
        col.addView(durCard)

        col.addView(UiKit.sectionHeader(context, "触控交互与触发节奏"))
        val interCard = UiKit.cardLayout(context)

        val (copyRow, _) = UiKit.switchRow(
            context = context,
            title = "轻触顶部字幕复制 / 长按一句收藏",
            subtitle = "默认关闭（手指 100% 穿透）；开启后轻点复制英文，长按字幕即可一句收藏到表达库",
            checked = settings.touchToCopyEnabled
        ) { checked ->
            settings.touchToCopyEnabled = checked
            settings.notifyChanged()
        }
        interCard.addView(copyRow)
        interCard.addView(UiKit.divider(context))

        val (pauseBlock, _, _) = UiKit.seekBarBlock(
            context = context,
            title = "打字停顿触发整句速度",
            initialValueText = "${settings.pauseTriggerMs} ms",
            maxProgress = 23,
            initialProgress = ((settings.pauseTriggerMs - 350L) / 50L).toInt()
        ) { p, tv ->
            val ms = 350L + p * 50L
            settings.pauseTriggerMs = ms
            tv.text = "$ms ms"
            settings.notifyChanged()
        }
        interCard.addView(pauseBlock)
        col.addView(interCard)

        col.addView(UiKit.sectionHeader(context, "生效应用范围（隐私白名单）"))
        val wlCard = UiKit.cardLayout(context)
        val wlInput = buildStyledInput(
            context,
            "包名逗号分隔（默认微信/飞书/钉钉/QQ/小红书）",
            settings.appWhitelistText
        ) {
            settings.appWhitelistText = it
            settings.notifyChanged()
        }
        wlInput.visibility = if (settings.useAppWhitelist) View.VISIBLE else View.GONE

        val (wlRow, _) = UiKit.switchRow(
            context = context,
            title = "仅在白名单应用中生效",
            subtitle = "开启后仅在下方指定 App（如微信 com.tencent.mm）显示字幕；密码框与支付宝始终强制跳过",
            checked = settings.useAppWhitelist
        ) { checked ->
            settings.useAppWhitelist = checked
            wlInput.visibility = if (checked) View.VISIBLE else View.GONE
            settings.notifyChanged()
        }
        wlCard.addView(wlRow)
        wlCard.addView(wlInput)
        col.addView(wlCard)

        col.addView(UiKit.sectionHeader(context, "微信常驻保活（防止系统杀后台）"))
        val keepAliveCard = UiKit.cardLayout(context)
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val ignoringBattery = pm?.isIgnoringBatteryOptimizations(context.packageName) == true

        val keepDesc = TextView(context).apply {
            text = if (ignoringBattery) {
                "✓ 已加入系统电池优化白名单。建议同时在手机「最近任务」列表将 Subtle 下拉加锁。"
            } else {
                "国产手机系统常会在后台清理无障碍服务。建议点击下方按钮将 Subtle 加入省电白名单，并在多任务界面给 Subtle 加锁。"
            }
            setTextColor(if (ignoringBattery) UiKit.COLOR_SUCCESS else UiKit.COLOR_TEXT_SECONDARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setLineSpacing(UiKit.dpF(context, 2f), 1.1f)
        }
        keepAliveCard.addView(keepDesc)

        val batBtn = UiKit.pillButton(
            context = context,
            label = if (ignoringBattery) "已开启省电白名单（点此查看）" else "一键加入电池省电白名单",
            fillColor = if (ignoringBattery) UiKit.COLOR_SUCCESS_SOFT else UiKit.COLOR_ACCENT_SOFT,
            textColor = if (ignoringBattery) UiKit.COLOR_SUCCESS else UiKit.COLOR_ACCENT
        ) {
            requestBatteryWhitelist(context)
        }
        keepAliveCard.addView(batBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(context, 10f)
        })
        col.addView(keepAliveCard)

        return col
    }

    private fun buildEngineTab(context: Context): LinearLayout {
        val col = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }

        col.addView(UiKit.sectionHeader(context, "隐私与联网策略（默认本机模式）"))
        val privacyCard = UiKit.cardLayout(context)
        lateinit var localOnlySwitch: androidx.appcompat.widget.SwitchCompat
        lateinit var freeOnlineSwitch: androidx.appcompat.widget.SwitchCompat
        val (localRow, lSw) = UiKit.switchRow(
            context = context,
            title = "纯本机离线模式（默认开启）",
            subtitle = "开启后打字内容绝不上传联网，仅用本机 8 万词库、口头禅与个人表达库；关闭后可使用免费在线整句或 AI 精翻",
            checked = settings.localOnlyMode
        ) { checked ->
            settings.localOnlyMode = checked
            if (checked) {
                container.pipeline.clearContextHistory()
                freeOnlineSwitch.isChecked = false
            } else {
                freeOnlineSwitch.isChecked = settings.enableFreeOnlineFallback
            }
            settings.notifyChanged()
        }
        localOnlySwitch = lSw
        privacyCard.addView(localRow)
        col.addView(privacyCard)

        val tipBanner = TextView(context).apply {
            text = "💡 想要像真人美剧/弹幕一样地道的口语神翻译，推荐开启下方 AI 精翻：选「智谱 GLM-4-Flash」官方完全免费，或选「DeepSeek」每月仅几毛钱；API Key 将使用 Android Keystore 硬件加密存储。"
            setTextColor(Color.parseColor("#92400E"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            setLineSpacing(UiKit.dpF(context, 2f), 1.12f)
            val p = UiKit.dp(context, 13f)
            setPadding(p, p, p, p)
            background = UiKit.roundedBg(context, Color.parseColor("#FEF3C7"), 14f, Color.parseColor("#FDE68A"), 1f)
        }
        col.addView(tipBanner, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(context, 10f)
        })

        col.addView(UiKit.sectionHeader(context, "L3 · AI 母语级口语精翻（推荐 DeepSeek / 智谱免费）"))
        val llmCard = UiKit.cardLayout(context)

        val (llmSwitchRow, llmSwitch) = UiKit.switchRow(
            context = context,
            title = "启用 AI 口语地道精翻",
            subtitle = "支持轻上下文连贯翻译与暖金色核心短语高亮",
            checked = settings.enableLlmL3
        ) { checked ->
            settings.enableLlmL3 = checked
            if (checked && !settings.isLocalLoopbackLlm && settings.localOnlyMode) {
                settings.localOnlyMode = false
                localOnlySwitch.isChecked = false
            }
            settings.notifyChanged()
        }
        llmCard.addView(llmSwitchRow)
        llmCard.addView(UiKit.divider(context))

        val presetLabel = TextView(context).apply {
            text = "模型服务商预设"
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
        }
        llmCard.addView(presetLabel)

        val presets = LLMPreset.values()
        val hintTv = TextView(context).apply {
            setTextColor(UiKit.COLOR_TEXT_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setPadding(0, UiKit.dp(context, 4f), 0, UiKit.dp(context, 6f))
        }

        lateinit var portalBtn: TextView
        lateinit var apiKeyInput: EditText
        lateinit var modelInput: EditText
        lateinit var baseUrlInput: EditText
        var suppressPresetSpinnerCallback = false

        fun updatePortalUi(preset: LLMPreset) {
            hintTv.text = preset.shortGuideHint
            if (preset.apiKeyPortalUrl != null) {
                portalBtn.visibility = View.VISIBLE
                portalBtn.text = "去官网获取 ${preset.displayName.substringBefore("（")} API Key ↗"
            } else {
                portalBtn.visibility = View.GONE
            }
        }

        val presetSpinner = Spinner(context).apply {
            adapter = ArrayAdapter(
                context,
                android.R.layout.simple_spinner_dropdown_item,
                presets.map { it.displayName }
            )
            setSelection(presets.indexOf(settings.llmPreset).coerceAtLeast(0))
            onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
                override fun onItemSelected(parent: AdapterView<*>?, view: View?, pos: Int, id: Long) {
                    if (suppressPresetSpinnerCallback) return
                    val p = presets[pos]
                    if (settings.llmPreset != p) {
                        settings.applyPreset(p)
                        if (p != LLMPreset.CUSTOM) {
                            baseUrlInput.setText(settings.llmBaseUrl)
                            modelInput.setText(settings.llmModel)
                        }
                    }
                    updatePortalUi(p)
                }

                override fun onNothingSelected(parent: AdapterView<*>?) {}
            }
        }

        portalBtn = UiKit.pillButton(
            context = context,
            label = "去官网获取 API Key ↗",
            fillColor = UiKit.COLOR_ACCENT_SOFT,
            textColor = UiKit.COLOR_ACCENT,
            textSizeSp = 12.5f
        ) {
            val url = settings.llmPreset.apiKeyPortalUrl ?: return@pillButton
            try {
                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
            } catch (_: Exception) {
            }
        }

        apiKeyInput = buildStyledInput(context, "粘贴 API Key（如 sk-...）", settings.llmApiKey, isPassword = true) {
            settings.llmApiKey = it.trim()
            if (settings.llmApiKey.isNotEmpty() && !settings.enableLlmL3) {
                settings.enableLlmL3 = true
                llmSwitch.isChecked = true
            }
            settings.notifyChanged()
        }
        modelInput = buildStyledInput(context, "模型名称（如 deepseek-chat / glm-4-flash）", settings.llmModel) {
            settings.llmModel = it.trim()
            settings.notifyChanged()
        }
        baseUrlInput = buildStyledInput(context, "接口 Base URL（如 https://api.deepseek.com/v1）", settings.llmBaseUrl) {
            settings.llmBaseUrl = it.trim()
            settings.notifyChanged()
        }

        updatePortalUi(settings.llmPreset)

        val testResultTv = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            visibility = View.GONE
            setPadding(0, UiKit.dp(context, 8f), 0, 0)
        }

        val testBtn = UiKit.pillButton(
            context = context,
            label = "测试连接并启用精翻",
            fillColor = UiKit.COLOR_ACCENT,
            textColor = Color.WHITE
        ) {
            val cfg = LLMConfig(
                baseUrl = settings.llmBaseUrl.trim(),
                model = settings.llmModel.trim(),
                apiKey = settings.llmApiKey.trim()
            )
            if (cfg.apiKey.isEmpty() || cfg.baseUrl.isEmpty() || cfg.model.isEmpty()) {
                testResultTv.visibility = View.VISIBLE
                testResultTv.setTextColor(UiKit.COLOR_WARN)
                testResultTv.text = "请先粘贴 API Key（如无密钥可点上方按钮去智谱或 DeepSeek 官网免费获取）"
                return@pillButton
            }
            testResultTv.visibility = View.VISIBLE
            testResultTv.setTextColor(UiKit.COLOR_TEXT_SECONDARY)
            testResultTv.text = "正在测试「康神开播了，真的假的？我去，真开播了！」…"

            uiScope.launch {
                try {
                    val sample = container.llmTranslator.testConnection(cfg)
                    if (!settings.isLocalLoopbackLlm) {
                        settings.localOnlyMode = false
                        localOnlySwitch.isChecked = false
                    }
                    settings.enableLlmL3 = true
                    llmSwitch.isChecked = true
                    settings.notifyChanged()
                    testResultTv.setTextColor(UiKit.COLOR_SUCCESS)
                    testResultTv.text = "✓ 连接成功，AI 精翻已启用！\n示例译文：${sample.replace("[[", "").replace("]]", "")}"
                } catch (e: Exception) {
                    testResultTv.setTextColor(Color.parseColor("#DC2626"))
                    testResultTv.text = "连接失败：${e.message ?: "请检查 API Key 与网络"}"
                }
            }
        }

        llmCard.addView(presetSpinner)
        llmCard.addView(hintTv)
        llmCard.addView(portalBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            bottomMargin = UiKit.dp(context, 10f)
        })
        llmCard.addView(fieldCaption(context, "API Key（经 Android Keystore 硬件加密存储）"))
        llmCard.addView(apiKeyInput)
        llmCard.addView(fieldCaption(context, "模型名称 (Model)"))
        llmCard.addView(modelInput)
        llmCard.addView(fieldCaption(context, "接口地址 (Base URL)"))
        llmCard.addView(baseUrlInput)
        llmCard.addView(testBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(context, 12f)
        })
        llmCard.addView(testResultTv)
        col.addView(llmCard)

        col.addView(UiKit.sectionHeader(context, "上下文、免费在线兜底与语境过滤"))
        val extraCard = UiKit.cardLayout(context)

        val (ctxRow, _) = UiKit.switchRow(
            context = context,
            title = "轻上下文连贯翻译（最近 2 句）",
            subtitle = "AI 精翻时参考当前聊天前两句，解决中文省略主语翻不准问题",
            checked = settings.enableContextMemory
        ) {
            settings.enableContextMemory = it
            if (!it) container.pipeline.clearContextHistory()
            settings.notifyChanged()
        }
        extraCard.addView(ctxRow)

        val clearCtxBtn = UiKit.pillButton(
            context = context,
            label = "立即彻底清空上下文缓存",
            fillColor = Color.parseColor("#F3F4F6"),
            textColor = UiKit.COLOR_TEXT_SECONDARY,
            textSizeSp = 12f
        ) {
            container.pipeline.clearContextHistory()
            container.pipeline.flashActionToast("上下文已清空 ✓")
        }
        extraCard.addView(clearCtxBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(context, 4f)
            bottomMargin = UiKit.dp(context, 4f)
        })
        extraCard.addView(UiKit.divider(context))

        val (freeRow, fSw) = UiKit.switchRow(
            context = context,
            title = "免费在线整句翻译兜底 (L2)",
            subtitle = "开启后将自动关闭纯本机离线模式，未配 API Key 时自动翻译整句",
            checked = !settings.localOnlyMode && settings.enableFreeOnlineFallback
        ) {
            settings.enableFreeOnlineFallback = it
            if (it && settings.localOnlyMode) {
                settings.localOnlyMode = false
                localOnlySwitch.isChecked = false
            }
            settings.notifyChanged()
        }
        freeOnlineSwitch = fSw
        extraCard.addView(freeRow)
        extraCard.addView(UiKit.divider(context))

        val (stopRow, _) = UiKit.switchRow(
            context = context,
            title = "过滤超简单基础虚词",
            subtitle = "打“的、了、今天、我们”时不弹窗，只把注意力留给值得看的表达",
            checked = settings.enableStopwordFilter
        ) {
            settings.enableStopwordFilter = it
            settings.notifyChanged()
        }
        extraCard.addView(stopRow)
        extraCard.addView(UiKit.divider(context))

        val (sceneRow, _) = UiKit.switchRow(
            context = context,
            title = "按微信 / 飞书自动切换口语或职场语气",
            checked = settings.enableSceneAdaptation
        ) {
            settings.enableSceneAdaptation = it
            settings.notifyChanged()
        }
        extraCard.addView(sceneRow)
        col.addView(extraCard)

        return col
    }

    private fun buildVaultTab(context: Context): LinearLayout {
        val col = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }

        col.addView(UiKit.sectionHeader(context, "每周表达回顾（自愿开启 · 零打扰）"))
        val weeklyCard = UiKit.cardLayout(context)
        val (remRow, _) = UiKit.switchRow(
            context = context,
            title = "每周温和提醒回顾少量值得记住的句子",
            subtitle = "默认关闭；开启后每 7 天仅在首页安静提示一次，绝不打断微信聊天",
            checked = settings.enableWeeklyReviewReminder
        ) {
            settings.enableWeeklyReviewReminder = it
            settings.notifyChanged()
        }
        weeklyCard.addView(remRow)
        weeklyCard.addView(UiKit.divider(context))

        vaultWeeklyContainer = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        weeklyCard.addView(vaultWeeklyContainer)
        col.addView(weeklyCard)

        vaultCountTitle = UiKit.sectionHeader(context, "我的个人表达库（仅保存在手机本机）")
        col.addView(vaultCountTitle)

        val allCard = UiKit.cardLayout(context)
        vaultAllContainer = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        allCard.addView(vaultAllContainer)
        col.addView(allCard)

        refreshVaultSection(context)
        return col
    }

    private fun refreshVaultSection(context: Context) {
        if (!::vaultWeeklyContainer.isInitialized) return
        val items = container.vault.items()
        vaultCountTitle.text = "我的个人表达库（共 ${items.size} 条 · 仅保存在手机本机）"

        vaultWeeklyContainer.removeAllViews()
        val weekly = container.vault.weeklyReviewItems(7)
        if (weekly.isEmpty()) {
            vaultWeeklyContainer.addView(TextView(context).apply {
                text = "遇到喜欢的英文字幕，点首页「★ 收藏」（或开启轻触后长按悬浮字幕）即可收入本机表达库。下次输入相同或相似中文时会自动优先复现它。"
                setTextColor(UiKit.COLOR_TEXT_MUTED)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                setLineSpacing(UiKit.dpF(context, 2f), 1.1f)
            })
        } else {
            for (item in weekly) {
                vaultWeeklyContainer.addView(buildVaultItemRow(context, item, allowDelete = false))
            }
            val markBtn = UiKit.pillButton(
                context = context,
                label = "标记本周已回顾 ✓",
                fillColor = UiKit.COLOR_SUCCESS_SOFT,
                textColor = UiKit.COLOR_SUCCESS,
                textSizeSp = 12f
            ) {
                settings.lastWeeklyReviewMs = System.currentTimeMillis()
                settings.notifyChanged()
                container.pipeline.flashActionToast("本周已回顾 ✓")
            }
            vaultWeeklyContainer.addView(markBtn, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                gravity = Gravity.END
                topMargin = UiKit.dp(context, 6f)
            })
        }

        vaultAllContainer.removeAllViews()
        if (items.isEmpty()) {
            vaultAllContainer.addView(TextView(context).apply {
                text = "还没有收藏表达。去首页体验区点「★ 收藏」，或开启触控后在微信长按顶部字幕即可收藏。"
                setTextColor(UiKit.COLOR_TEXT_MUTED)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            })
        } else {
            for (item in items) {
                vaultAllContainer.addView(buildVaultItemRow(context, item, allowDelete = true))
            }
        }
    }

    private fun buildVaultItemRow(context: Context, item: SavedExpression, allowDelete: Boolean): LinearLayout {
        val box = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val p = UiKit.dp(context, 10f)
            setPadding(p, UiKit.dp(context, 8f), p, UiKit.dp(context, 8f))
            background = UiKit.roundedBg(context, Color.parseColor("#F9FAFB"), 10f)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = UiKit.dp(context, 6f)
            }
        }

        val textCol = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        textCol.addView(TextView(context).apply {
            text = "${item.chinese}  ·  复现 ${item.seenCount} 次"
            setTextColor(UiKit.COLOR_TEXT_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
        })
        textCol.addView(TextView(context).apply {
            text = item.plainEnglish
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setTypeface(typeface, Typeface.BOLD)
            setPadding(0, UiKit.dp(context, 2f), 0, 0)
        })
        box.addView(textCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            rightMargin = UiKit.dp(context, 8f)
        })

        val copyBtn = UiKit.pillButton(
            context = context,
            label = "复制",
            fillColor = Color.WHITE,
            textColor = UiKit.COLOR_TEXT_SECONDARY,
            strokeColor = UiKit.COLOR_CARD_BORDER,
            textSizeSp = 11.5f
        ) {
            try {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("Subtle English", item.plainEnglish))
                container.pipeline.flashActionToast("已复制 ✓")
            } catch (_: Exception) {
            }
        }
        box.addView(copyBtn)

        if (allowDelete) {
            val delBtn = UiKit.pillButton(
                context = context,
                label = "删",
                fillColor = Color.parseColor("#FEF2F2"),
                textColor = Color.parseColor("#DC2626"),
                textSizeSp = 11.5f
            ) {
                container.vault.remove(item.id)
                refreshVaultSection(context)
            }
            box.addView(delBtn, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                leftMargin = UiKit.dp(context, 6f)
            })
        }

        return box
    }

    private fun fieldCaption(context: Context, label: String): TextView =
        TextView(context).apply {
            text = label
            setTextColor(UiKit.COLOR_TEXT_SECONDARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setPadding(0, UiKit.dp(context, 8f), 0, UiKit.dp(context, 4f))
        }

    private fun buildStyledInput(
        context: Context,
        hintText: String,
        initialValue: String,
        isPassword: Boolean = false,
        onTextChanged: (String) -> Unit
    ): EditText = EditText(context).apply {
        hint = hintText
        setText(initialValue)
        setTextColor(UiKit.COLOR_TEXT_PRIMARY)
        setHintTextColor(Color.parseColor("#9CA3AF"))
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
        isSingleLine = true
        inputType = if (isPassword) {
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        } else {
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        }
        val padH = UiKit.dp(context, 12f)
        val padV = UiKit.dp(context, 9f)
        setPadding(padH, padV, padH, padV)
        background = UiKit.roundedBg(context, Color.parseColor("#F9FAFB"), 10f, UiKit.COLOR_CARD_BORDER, 1f)
        addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                onTextChanged(s?.toString().orEmpty())
            }
        })
    }

    companion object {
        fun requestBatteryWhitelist(context: Context) {
            try {
                val intent = Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:${context.packageName}")
                )
                context.startActivity(intent)
            } catch (_: Exception) {
                try {
                    context.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                } catch (_: Exception) {
                }
            }
        }
    }
}
