package com.subtle.app.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.text.Editable
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.appcompat.widget.SwitchCompat
import com.subtle.app.R
import com.subtle.app.model.DisplayTier
import com.subtle.app.model.SceneKind
import com.subtle.app.model.SubtitlePayload
import com.subtle.app.service.AppContainer
import com.subtle.app.service.SubtleAccessibilityService

class MainActivity : AppCompatActivity() {

    private lateinit var container: AppContainer
    private lateinit var masterSwitch: SwitchCompat
    private lateinit var permissionContainer: LinearLayout
    private lateinit var weeklyReviewBanner: LinearLayout
    private lateinit var weeklyReviewTv: TextView
    private lateinit var inlinePreviewCard: SubtitleCardView
    private lateinit var inlineActionRow: LinearLayout
    private lateinit var footerStatusTv: TextView
    private lateinit var footerActionBtn: TextView
    private lateinit var playgroundInput: EditText

    private var selectedSimPackage: String = "com.tencent.mm"
    private var suppressPlaygroundWatcher: Boolean = false

    private val pipelineListener: (SubtitlePayload?, Boolean, String?) -> Unit = { payload, visible, toast ->
        runOnUiThread {
            updateInlineStage(payload, visible, toast)
        }
    }

    private val settingsListener: () -> Unit = {
        runOnUiThread {
            if (masterSwitch.isChecked != container.settings.isEnabled) {
                masterSwitch.isChecked = container.settings.isEnabled
            }
            updateInlineStage(
                container.pipeline.currentSubtitle,
                container.pipeline.isVisible,
                container.pipeline.actionToast
            )
            updateFooterStatus()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        container = AppContainer.get(applicationContext)

        val scroll = ScrollView(this).apply {
            isFillViewport = true
            setBackgroundColor(UiKit.COLOR_PAGE_BG)
        }

        val page = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            val pad = UiKit.dp(this@MainActivity, 16f)
            setPadding(pad, UiKit.dp(this@MainActivity, 14f), pad, UiKit.dp(this@MainActivity, 28f))
        }

        page.addView(buildHeaderBar())
        permissionContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        page.addView(permissionContainer, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(this@MainActivity, 12f)
        })

        page.addView(buildWeeklyReviewBanner(), LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(this@MainActivity, 10f)
        })

        page.addView(buildInlineSubtitleStage(), LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(this@MainActivity, 12f)
        })

        page.addView(buildPlaygroundCard(), LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(this@MainActivity, 12f)
        })

        page.addView(buildQuietFooter(), LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = UiKit.dp(this@MainActivity, 14f)
        })

        scroll.addView(page)
        setContentView(scroll)

        container.pipeline.addStateListener(pipelineListener)
        container.settings.addListener(settingsListener)

        updateInlineStage(
            container.pipeline.currentSubtitle,
            container.pipeline.isVisible,
            container.pipeline.actionToast
        )
        updateFooterStatus()

        if (!container.settings.hasCompletedOnboarding) {
            OnboardingDialog(this, container.settings) {
                SettingsDialog(this, container, initialTab = 2).show()
            }.show()
        }
    }

    override fun onResume() {
        super.onResume()
        refreshPermissionBanner()
        container.overlayController.refreshNow()
        updateFooterStatus()
    }

    override fun onDestroy() {
        container.pipeline.removeStateListener(pipelineListener)
        container.settings.removeListener(settingsListener)
        super.onDestroy()
    }

    private fun buildHeaderBar(): LinearLayout {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }

        val iconView = ImageView(this).apply {
            setImageResource(R.mipmap.ic_launcher_round)
        }
        val iconSize = UiKit.dp(this, 38f)
        row.addView(iconView, LinearLayout.LayoutParams(iconSize, iconSize).apply {
            rightMargin = UiKit.dp(this@MainActivity, 10f)
        })

        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        val nameTv = TextView(this).apply {
            text = "Subtle · 潜幕"
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18.5f)
            setTypeface(typeface, Typeface.BOLD)
        }
        val subTv = TextView(this).apply {
            text = "微信中文打字 · 双语电影字幕"
            setTextColor(UiKit.COLOR_TEXT_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
        }
        titleCol.addView(nameTv)
        titleCol.addView(subTv)
        row.addView(titleCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))

        val guideBtn = UiKit.pillButton(
            context = this,
            label = "引导",
            fillColor = Color.WHITE,
            textColor = UiKit.COLOR_TEXT_SECONDARY,
            strokeColor = UiKit.COLOR_CARD_BORDER,
            textSizeSp = 12.5f
        ) {
            OnboardingDialog(this, container.settings) {
                SettingsDialog(this, container, initialTab = 2).show()
            }.show()
        }
        row.addView(guideBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            rightMargin = UiKit.dp(this@MainActivity, 6f)
        })

        val settingsBtn = UiKit.pillButton(
            context = this,
            label = "设置",
            fillColor = Color.WHITE,
            textColor = UiKit.COLOR_TEXT_PRIMARY,
            strokeColor = UiKit.COLOR_CARD_BORDER,
            textSizeSp = 12.5f
        ) {
            SettingsDialog(this, container, initialTab = 0).show()
        }
        row.addView(settingsBtn, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            rightMargin = UiKit.dp(this@MainActivity, 8f)
        })

        masterSwitch = SwitchCompat(this).apply {
            isChecked = container.settings.isEnabled
            setOnCheckedChangeListener { _, checked ->
                if (container.settings.isEnabled != checked) {
                    container.settings.isEnabled = checked
                    container.settings.notifyChanged()
                }
            }
        }
        row.addView(masterSwitch)
        return row
    }

    private fun refreshPermissionBanner() {
        permissionContainer.removeAllViews()
        val hasOverlay = Settings.canDrawOverlays(this)
        val hasAccessibility = SubtleAccessibilityService.isServiceEnabled(this)
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val ignoringBattery = pm?.isIgnoringBatteryOptimizations(packageName) == true

        if (hasOverlay && hasAccessibility) {
            val readyCard = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                val p = UiKit.dp(this@MainActivity, 13f)
                setPadding(p, UiKit.dp(this@MainActivity, 11f), p, UiKit.dp(this@MainActivity, 11f))
                background = UiKit.roundedBg(
                    this@MainActivity,
                    UiKit.COLOR_SUCCESS_SOFT,
                    14f,
                    Color.parseColor("#A7F3D0"),
                    1f
                )
            }
            val topLine = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val okTv = TextView(this).apply {
                text = "✓ 已就绪 · 现在去微信正常打字，顶部就会浮现英文字幕"
                setTextColor(Color.parseColor("#065F46"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                setTypeface(typeface, Typeface.BOLD)
            }
            topLine.addView(okTv, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
            readyCard.addView(topLine)

            if (!ignoringBattery) {
                val keepRow = LinearLayout(this).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    setPadding(0, UiKit.dp(this@MainActivity, 8f), 0, 0)
                }
                val tipTv = TextView(this).apply {
                    text = "建议开启省电白名单并在最近任务加锁，防止聊微信时被系统清理"
                    setTextColor(Color.parseColor("#047857"))
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
                }
                val wlBtn = UiKit.pillButton(
                    context = this,
                    label = "防杀后台",
                    fillColor = Color.WHITE,
                    textColor = UiKit.COLOR_SUCCESS,
                    textSizeSp = 11.5f
                ) {
                    SettingsDialog.requestBatteryWhitelist(this)
                }
                keepRow.addView(tipTv, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    rightMargin = UiKit.dp(this@MainActivity, 8f)
                })
                keepRow.addView(wlBtn)
                readyCard.addView(keepRow)
            }
            permissionContainer.addView(readyCard)
            return
        }

        val card = UiKit.cardLayout(this, 15f).apply {
            background = UiKit.roundedBg(
                this@MainActivity,
                Color.WHITE,
                16f,
                Color.parseColor("#FCD34D"),
                1.2f
            )
        }

        val headerTv = TextView(this).apply {
            text = "开启两步权限，即可在微信顶部伴随显示"
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f)
            setTypeface(typeface, Typeface.BOLD)
            setPadding(0, 0, 0, UiKit.dp(this@MainActivity, 10f))
        }
        card.addView(headerTv)

        card.addView(
            buildPermissionStepRow(
                stepTitle = "① 悬浮窗权限",
                stepDesc = "允许在微信顶部显示不挡键盘、不抢焦点的电影字幕条",
                granted = hasOverlay,
                actionLabel = "去开启"
            ) {
                openOverlayPermissionSettings()
            }
        )

        card.addView(UiKit.divider(this))

        card.addView(
            buildPermissionStepRow(
                stepTitle = "② 无障碍输入伴随",
                stepDesc = "在系统无障碍 → 已下载的应用中开启「Subtle · 潜幕」（自动跳过密码与支付宝）",
                granted = hasAccessibility,
                actionLabel = "去开启"
            ) {
                openAccessibilitySettings()
            }
        )

        if (!hasAccessibility) {
            val restrictedHelp = TextView(this).apply {
                text = "开关灰色点不动（提示“受限制的设置”）？点此打开应用详情 → 点右上角 ⋮ 选择「允许受限制的设置」 ↗"
                setTextColor(UiKit.COLOR_ACCENT)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
                setLineSpacing(UiKit.dpF(this@MainActivity, 1.5f), 1.08f)
                val p = UiKit.dp(this@MainActivity, 10f)
                setPadding(p, UiKit.dp(this@MainActivity, 8f), p, UiKit.dp(this@MainActivity, 8f))
                background = UiKit.roundedBg(this@MainActivity, UiKit.COLOR_ACCENT_SOFT, 10f)
                setOnClickListener { openAppDetailsSettings() }
            }
            card.addView(restrictedHelp, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = UiKit.dp(this@MainActivity, 8f)
            })
        }

        permissionContainer.addView(card)
    }

    private fun buildPermissionStepRow(
        stepTitle: String,
        stepDesc: String,
        granted: Boolean,
        actionLabel: String,
        onAction: () -> Unit
    ): LinearLayout {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, UiKit.dp(this@MainActivity, 4f), 0, UiKit.dp(this@MainActivity, 4f))
        }
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val t = TextView(this).apply {
            text = stepTitle
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setTypeface(typeface, Typeface.BOLD)
        }
        val d = TextView(this).apply {
            text = stepDesc
            setTextColor(UiKit.COLOR_TEXT_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setPadding(0, UiKit.dp(this@MainActivity, 2f), 0, 0)
        }
        col.addView(t)
        col.addView(d)

        val pill = if (granted) {
            UiKit.pillButton(
                context = this,
                label = "已开启 ✓",
                fillColor = UiKit.COLOR_SUCCESS_SOFT,
                textColor = UiKit.COLOR_SUCCESS,
                textSizeSp = 12f
            ) {}
        } else {
            UiKit.pillButton(
                context = this,
                label = actionLabel,
                fillColor = UiKit.COLOR_ACCENT,
                textColor = Color.WHITE,
                textSizeSp = 12.5f,
                onClick = onAction
            )
        }

        row.addView(col, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            rightMargin = UiKit.dp(this@MainActivity, 10f)
        })
        row.addView(pill)
        return row
    }

    private fun buildWeeklyReviewBanner(): LinearLayout {
        weeklyReviewBanner = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = View.GONE
            val p = UiKit.dp(this@MainActivity, 12f)
            setPadding(p, UiKit.dp(this@MainActivity, 9f), p, UiKit.dp(this@MainActivity, 9f))
            background = UiKit.roundedBg(
                this@MainActivity,
                UiKit.COLOR_WARN_SOFT,
                12f,
                Color.parseColor("#FDE68A"),
                1f
            )
        }
        weeklyReviewTv = TextView(this).apply {
            text = "★ 本周有收藏表达值得再看一眼"
            setTextColor(Color.parseColor("#92400E"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            setTypeface(typeface, Typeface.BOLD)
        }
        val openBtn = UiKit.pillButton(
            context = this,
            label = "去看看 →",
            fillColor = Color.WHITE,
            textColor = UiKit.COLOR_ACCENT,
            textSizeSp = 12f
        ) {
            container.settings.lastWeeklyReviewMs = System.currentTimeMillis()
            container.settings.notifyChanged()
            weeklyReviewBanner.visibility = View.GONE
            SettingsDialog(this, container, initialTab = 3).show()
        }
        weeklyReviewBanner.addView(weeklyReviewTv, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            rightMargin = UiKit.dp(this@MainActivity, 8f)
        })
        weeklyReviewBanner.addView(openBtn)
        return weeklyReviewBanner
    }

    private fun buildInlineSubtitleStage(): FrameLayout {
        val stage = FrameLayout(this).apply {
            val pad = UiKit.dp(this@MainActivity, 16f)
            setPadding(pad, UiKit.dp(this@MainActivity, 18f), pad, UiKit.dp(this@MainActivity, 18f))
            background = UiKit.roundedBg(this@MainActivity, Color.parseColor("#1E2536"), 18f)
            minimumHeight = UiKit.dp(this@MainActivity, 108f)
        }

        inlinePreviewCard = SubtitleCardView(this)
        stage.addView(inlinePreviewCard, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.CENTER
        ))

        inlineActionRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }

        val saveChip = TextView(this).apply {
            text = "★ 收藏"
            setTextColor(Color.rgb(255, 224, 140))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setTypeface(typeface, Typeface.BOLD)
            setPadding(UiKit.dp(this@MainActivity, 8f), UiKit.dp(this@MainActivity, 3f), UiKit.dp(this@MainActivity, 8f), UiKit.dp(this@MainActivity, 3f))
            background = UiKit.roundedBg(this@MainActivity, Color.argb(55, 255, 210, 100), 999f)
            setOnClickListener {
                container.pipeline.saveCurrentExpression()
            }
        }

        val copyChip = TextView(this).apply {
            text = "复制"
            setTextColor(Color.argb(210, 226, 232, 240))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setPadding(UiKit.dp(this@MainActivity, 8f), UiKit.dp(this@MainActivity, 3f), UiKit.dp(this@MainActivity, 8f), UiKit.dp(this@MainActivity, 3f))
            background = UiKit.roundedBg(this@MainActivity, Color.argb(45, 255, 255, 255), 999f)
            setOnClickListener {
                val plain = container.pipeline.currentPlainEnglish() ?: return@setOnClickListener
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("Subtle English", plain))
                container.pipeline.flashActionToast("已复制 ✓")
            }
        }

        inlineActionRow.addView(saveChip, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            rightMargin = UiKit.dp(this@MainActivity, 6f)
        })
        inlineActionRow.addView(copyChip)

        stage.addView(inlineActionRow, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.TOP or Gravity.END
        ))

        return stage
    }

    private fun updateInlineStage(payload: SubtitlePayload?, visible: Boolean, toast: String?) {
        val activePayload = if (visible && payload != null) {
            inlineActionRow.visibility = View.VISIBLE
            payload
        } else {
            inlineActionRow.visibility = View.GONE
            SubtitlePayload.create(
                sourceChinese = "在下方体验区或去微信输入中文，这里与屏幕顶部将同步浮现字幕",
                englishRaw = "Subtle [[bilingual subtitles]] as you chat in WeChat.",
                tier = DisplayTier.PHRASE,
                scene = SceneKind.CASUAL
            )
        }

        inlinePreviewCard.bind(
            payload = activePayload,
            settings = container.settings,
            actionToast = if (visible) toast else null,
            maxCardWidthPx = resources.displayMetrics.widthPixels - UiKit.dp(this, 68f)
        )
    }

    private fun buildPlaygroundCard(): LinearLayout {
        val card = UiKit.cardLayout(this, 16f)

        val topRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val titleTv = TextView(this).apply {
            text = "即时体验区"
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTypeface(typeface, Typeface.BOLD)
        }
        val hideBtn = TextView(this).apply {
            text = "隐藏字幕"
            setTextColor(UiKit.COLOR_TEXT_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setPadding(UiKit.dp(this@MainActivity, 8f), UiKit.dp(this@MainActivity, 4f), UiKit.dp(this@MainActivity, 4f), UiKit.dp(this@MainActivity, 4f))
            setOnClickListener { container.pipeline.hideImmediately() }
        }
        topRow.addView(titleTv, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        topRow.addView(hideBtn)
        card.addView(topRow)

        // Scene selector pills
        val sceneRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, UiKit.dp(this@MainActivity, 10f), 0, UiKit.dp(this@MainActivity, 10f))
        }
        val scenes = listOf(
            "com.tencent.mm" to "微信口语",
            "com.ss.android.lark" to "飞书职场",
            "com.termux" to "代码技术"
        )
        val sceneBtns = ArrayList<Pair<String, TextView>>()

        fun refreshScenePills() {
            for ((pkg, btn) in sceneBtns) {
                val active = pkg == selectedSimPackage
                btn.background = UiKit.roundedBg(
                    this,
                    if (active) UiKit.COLOR_ACCENT_SOFT else Color.parseColor("#F3F4F6"),
                    999f,
                    if (active) UiKit.COLOR_ACCENT else Color.TRANSPARENT,
                    1f
                )
                btn.setTextColor(if (active) UiKit.COLOR_ACCENT else UiKit.COLOR_TEXT_SECONDARY)
            }
        }

        for ((pkg, label) in scenes) {
            val btn = UiKit.pillButton(this, label, textSizeSp = 12f) {
                selectedSimPackage = pkg
                refreshScenePills()
                val current = playgroundInput.text?.toString().orEmpty().trim()
                if (current.isNotEmpty()) {
                    container.pipeline.handleTypingUpdate(current, selectedSimPackage, isPasswordField = false, bypassWhitelist = true)
                }
            }
            sceneBtns.add(pkg to btn)
            sceneRow.addView(btn, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                rightMargin = UiKit.dp(this@MainActivity, 8f)
            })
        }
        refreshScenePills()
        card.addView(sceneRow)

        // Input box + Simulate Send button
        val inputRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.BOTTOM
        }

        playgroundInput = EditText(this).apply {
            hint = "在这里打中文试试（如：这件事我来兜底）…"
            setTextColor(UiKit.COLOR_TEXT_PRIMARY)
            setHintTextColor(Color.parseColor("#9CA3AF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f)
            minLines = 1
            maxLines = 4
            val pH = UiKit.dp(this@MainActivity, 12f)
            val pV = UiKit.dp(this@MainActivity, 10f)
            setPadding(pH, pV, pH, pV)
            background = UiKit.roundedBg(
                this@MainActivity,
                Color.parseColor("#F9FAFB"),
                12f,
                UiKit.COLOR_CARD_BORDER,
                1f
            )
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    if (suppressPlaygroundWatcher) return
                    val text = s?.toString().orEmpty()
                    container.pipeline.handleTypingUpdate(text, selectedSimPackage, isPasswordField = false, bypassWhitelist = true)
                }
            })
        }

        val sendBtn = UiKit.pillButton(
            context = this,
            label = "模拟发送",
            fillColor = UiKit.COLOR_ACCENT,
            textColor = Color.WHITE,
            textSizeSp = 13.5f
        ) {
            val committed = playgroundInput.text?.toString().orEmpty().trim()
            if (committed.isEmpty()) return@pillButton
            container.pipeline.handleCommitOrSend(committed, selectedSimPackage, bypassWhitelist = true)
            suppressPlaygroundWatcher = true
            playgroundInput.setText("")
            suppressPlaygroundWatcher = false
        }

        inputRow.addView(playgroundInput, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            rightMargin = UiKit.dp(this@MainActivity, 8f)
        })
        inputRow.addView(sendBtn)
        card.addView(inputRow)

        // Quick sample chips
        val sampleScroll = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            setPadding(0, UiKit.dp(this@MainActivity, 10f), 0, 0)
        }
        val sampleRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val samples = listOf(
            "没问题（多点几次看轮换）" to "没问题",
            "这件事我来兜底" to "这件事我来兜底",
            "康神开播了（弹幕口语）" to "康神开播了，真的假的。我去，真开播了",
            "妥协（尾部词识别）" to "我不打算再妥协了",
            "长句自动换行测试" to "平时人们聊天时不会想到刻意切换成英语来打字，如果在微信打字时上方能安静显示地道英文字幕，看多了自然就记住了。"
        )

        for ((chipLabel, sampleText) in samples) {
            val chip = UiKit.pillButton(
                context = this,
                label = chipLabel,
                fillColor = Color.parseColor("#F3F4F6"),
                textColor = UiKit.COLOR_TEXT_SECONDARY,
                textSizeSp = 12f,
                bold = false
            ) {
                suppressPlaygroundWatcher = true
                playgroundInput.setText(sampleText)
                playgroundInput.setSelection(sampleText.length)
                suppressPlaygroundWatcher = false
                container.pipeline.handleCommitOrSend(sampleText, selectedSimPackage, bypassWhitelist = true)
            }
            sampleRow.addView(chip, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                rightMargin = UiKit.dp(this@MainActivity, 8f)
            })
        }
        sampleScroll.addView(sampleRow)
        card.addView(sampleScroll)

        return card
    }

    private fun buildQuietFooter(): LinearLayout {
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }

        footerStatusTv = TextView(this).apply {
            setTextColor(UiKit.COLOR_TEXT_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            gravity = Gravity.CENTER
        }
        col.addView(footerStatusTv)

        footerActionBtn = TextView(this).apply {
            text = "口语精翻推荐配 DeepSeek / 智谱免费 API →"
            setTextColor(UiKit.COLOR_ACCENT)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            setPadding(0, UiKit.dp(this@MainActivity, 6f), 0, UiKit.dp(this@MainActivity, 4f))
            setOnClickListener {
                SettingsDialog(this@MainActivity, container, initialTab = 2).show()
            }
        }
        col.addView(footerActionBtn)

        return col
    }

    private fun updateFooterStatus() {
        val s = container.settings
        val engineText = when {
            s.isLlmConfigured -> "AI 地道精翻（${s.llmModel}）"
            s.localOnlyMode -> "本机离线模式（词库 + 口头禅 + 表达库）"
            s.enableFreeOnlineFallback -> "本地词库 + 免费在线整句"
            else -> "纯离线词库模式"
        }
        val durText = if (s.keepSubtitlePinned) "常驻（回桌面自动收起）" else "停留 ${s.displayDurationSeconds.toInt()} 秒"
        footerStatusTv.text = "当前引擎：$engineText  ·  $durText"
        footerActionBtn.text = if (s.localOnlyMode) {
            "需要整句联网或 DeepSeek / 智谱免费精翻？点此开启 →"
        } else {
            "口语精翻推荐配 DeepSeek / 智谱免费 API →"
        }

        val weekly = container.vault.weeklyReviewItems()
        if (s.isWeeklyReviewDue && weekly.isNotEmpty()) {
            weeklyReviewTv.text = "★ 本周有 ${weekly.size} 句收藏表达值得再看一眼"
            weeklyReviewBanner.visibility = View.VISIBLE
        } else {
            weeklyReviewBanner.visibility = View.GONE
        }
    }

    private fun openOverlayPermissionSettings() {
        try {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:$packageName")
            )
            startActivity(intent)
        } catch (_: Exception) {
            Toast.makeText(this, "请在系统设置中开启 Subtle 的悬浮窗权限", Toast.LENGTH_LONG).show()
        }
    }

    private fun openAccessibilitySettings() {
        try {
            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            Toast.makeText(this, "请找到「已下载的应用 / Subtle · 潜幕」并开启", Toast.LENGTH_LONG).show()
        } catch (_: Exception) {
            Toast.makeText(this, "请在系统设置 -> 无障碍 中开启 Subtle", Toast.LENGTH_LONG).show()
        }
    }

    private fun openAppDetailsSettings() {
        try {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName")
            )
            startActivity(intent)
            Toast.makeText(this, "点右上角 ⋮ 选择「允许受限制的设置」后再回无障碍开启", Toast.LENGTH_LONG).show()
        } catch (_: Exception) {
        }
    }
}
