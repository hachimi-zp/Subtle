package com.subtle.app.service

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.PixelFormat
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import com.subtle.app.engine.TranslationPipeline
import com.subtle.app.model.AppSettings
import com.subtle.app.model.SubtitlePayload
import com.subtle.app.ui.SubtitleCardView

class OverlayController(
    private val appContext: Context,
    private val settings: AppSettings,
    private val pipeline: TranslationPipeline
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val windowManager = appContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager

    private var wrapperView: FrameLayout? = null
    private var cardView: SubtitleCardView? = null
    private var layoutParams: WindowManager.LayoutParams? = null
    private var isAttached: Boolean = false
    private var attachedTouchable: Boolean = false

    init {
        pipeline.addStateListener { payload, visible, toast ->
            mainHandler.post {
                render(payload, visible, toast)
            }
        }
        settings.addListener {
            mainHandler.post {
                render(pipeline.currentSubtitle, pipeline.isVisible, pipeline.actionToast)
            }
        }
    }

    fun refreshNow() {
        mainHandler.post {
            render(pipeline.currentSubtitle, pipeline.isVisible, pipeline.actionToast)
        }
    }

    private fun render(payload: SubtitlePayload?, visible: Boolean, toast: String?) {
        if (!Settings.canDrawOverlays(appContext) || !settings.isEnabled) {
            detachOverlay()
            return
        }

        if (!visible || payload == null) {
            wrapperView?.visibility = View.GONE
            return
        }

        val wantTouchable = settings.touchToCopyEnabled
        if (!isAttached || attachedTouchable != wantTouchable) {
            detachOverlay()
            if (!attachOverlay(wantTouchable)) return
        }

        val params = layoutParams ?: return
        val wrapper = wrapperView ?: return
        val card = cardView ?: return

        val desiredY = dpToPx(settings.topOffsetDp.toFloat())
        if (params.y != desiredY) {
            params.y = desiredY
            try {
                windowManager.updateViewLayout(wrapper, params)
            } catch (_: Exception) {
            }
        }

        val screenWidth = appContext.resources.displayMetrics.widthPixels
        card.bind(
            payload = payload,
            settings = settings,
            actionToast = toast,
            maxCardWidthPx = (screenWidth - dpToPx(32f)).coerceAtLeast(dpToPx(220f))
        )
        wrapper.visibility = View.VISIBLE
    }

    private fun attachOverlay(touchable: Boolean): Boolean {
        return try {
            val card = SubtitleCardView(appContext)
            if (touchable) {
                card.setOnClickListener {
                    copyCurrentEnglishToClipboard()
                }
                card.setOnLongClickListener {
                    pipeline.saveCurrentExpression()
                    true
                }
            }

            val wrapper = FrameLayout(appContext).apply {
                addView(
                    card,
                    FrameLayout.LayoutParams(
                        FrameLayout.LayoutParams.WRAP_CONTENT,
                        FrameLayout.LayoutParams.WRAP_CONTENT,
                        Gravity.CENTER
                    )
                )
            }

            var flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
            if (!touchable) {
                flags = flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
            }

            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                flags,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                y = dpToPx(settings.topOffsetDp.toFloat())
            }

            windowManager.addView(wrapper, params)
            wrapperView = wrapper
            cardView = card
            layoutParams = params
            isAttached = true
            attachedTouchable = touchable
            true
        } catch (_: Exception) {
            isAttached = false
            wrapperView = null
            cardView = null
            layoutParams = null
            false
        }
    }

    private fun detachOverlay() {
        val view = wrapperView
        if (view != null && isAttached) {
            try {
                windowManager.removeViewImmediate(view)
            } catch (_: Exception) {
                try {
                    windowManager.removeView(view)
                } catch (_: Exception) {
                }
            }
        }
        wrapperView = null
        cardView = null
        layoutParams = null
        isAttached = false
    }

    private fun copyCurrentEnglishToClipboard() {
        val plain = pipeline.currentPlainEnglish() ?: return
        try {
            val cm = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            cm.setPrimaryClip(ClipData.newPlainText("Subtle English", plain))
            pipeline.flashActionToast("已复制英文 ✓")
        } catch (_: Exception) {
        }
    }

    private fun dpToPx(dp: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, dp, appContext.resources.displayMetrics).toInt()
}
