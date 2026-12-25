package com.subtle.app.service

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.provider.Settings
import android.text.TextUtils
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.InputMethodManager
import androidx.core.content.ContextCompat
import com.subtle.app.engine.PrivacyShield

class SubtleAccessibilityService : AccessibilityService() {
    private var lastNonEmptyClause: String = ""
    private var lastTypingPackage: String = ""
    private var lastTypingTimestampMs: Long = 0L

    private var cachedImePackages: Set<String> = emptySet()
    private var lastImeRefreshMs: Long = 0L

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == Intent.ACTION_SCREEN_OFF) {
                lastNonEmptyClause = ""
                AppContainer.get(applicationContext).pipeline.handleHomeOrScreenOff()
            }
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        val container = AppContainer.get(applicationContext)
        container.overlayController.refreshNow()
        refreshImePackages()
        try {
            ContextCompat.registerReceiver(
                this,
                screenReceiver,
                IntentFilter(Intent.ACTION_SCREEN_OFF),
                ContextCompat.RECEIVER_NOT_EXPORTED
            )
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(screenReceiver)
        } catch (_: Exception) {
        }
        super.onDestroy()
    }

    override fun onInterrupt() {
        // Nothing required on interrupt
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        val container = AppContainer.get(applicationContext)
        if (!container.settings.isEnabled) return

        val pkg = event.packageName?.toString()?.trim().orEmpty()
        if (pkg.isEmpty() || pkg == packageName || pkg == "com.android.systemui") return

        // Ignore keyboard / IME candidate bar events so only the target app's input box is observed
        if (isImePackage(pkg)) return

        when (event.eventType) {
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED -> {
                if (container.sceneDetector.isLauncher(pkg)) {
                    lastNonEmptyClause = ""
                    lastTypingPackage = ""
                    container.pipeline.handleHomeOrScreenOff()
                } else if (!container.sceneDetector.isAllowed(
                        pkg,
                        container.settings.useAppWhitelist,
                        container.settings.parsedWhitelistEntries
                    )
                ) {
                    lastNonEmptyClause = ""
                    lastTypingPackage = ""
                    container.pipeline.clearContextHistory()
                    container.pipeline.hideImmediately()
                } else if (lastTypingPackage.isNotEmpty() && pkg != lastTypingPackage) {
                    // Switching to a different app clears any stale unsent draft from the previous app
                    lastNonEmptyClause = ""
                }
            }

            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> {
                handleTextChangedEvent(event, pkg, container)
            }

            AccessibilityEvent.TYPE_VIEW_FOCUSED -> {
                handleViewFocusedEvent(event, pkg, container)
            }
        }
    }

    private fun handleTextChangedEvent(
        event: AccessibilityEvent,
        pkg: String,
        container: AppContainer
    ) {
        val node = event.source
        if (node != null) {
            try {
                if (event.isPassword || node.isPassword) {
                    lastNonEmptyClause = ""
                    container.pipeline.handleTypingUpdate("", pkg, isPasswordField = true)
                    return
                }
                if (!isEditableInputNode(node, event.className)) return
                val rawText = extractNodeTextWithoutHint(node)
                val clause = extractActiveClause(rawText, node.textSelectionEnd)
                processInputClause(clause, pkg, event, container)
            } finally {
                recycleCompat(node)
            }
            return
        }

        if (event.isPassword) {
            lastNonEmptyClause = ""
            container.pipeline.handleTypingUpdate("", pkg, isPasswordField = true)
            return
        }

        // Fallback when OEM/custom View omits event.source on TYPE_VIEW_TEXT_CHANGED
        val cls = event.className?.toString().orEmpty()
        if (!cls.contains("EditText", ignoreCase = true) &&
            !cls.contains("AutoComplete", ignoreCase = true)
        ) {
            return
        }
        val fallbackRaw = if (event.removedCount > 0 && event.addedCount == 0 &&
            event.beforeText?.length == event.removedCount
        ) {
            ""
        } else {
            event.text.joinToString("")
        }
        val clause = extractActiveClause(fallbackRaw, -1)
        processInputClause(clause, pkg, event, container)
    }

    private fun handleViewFocusedEvent(
        event: AccessibilityEvent,
        pkg: String,
        container: AppContainer
    ) {
        val node = event.source ?: return
        try {
            if (event.isPassword || node.isPassword) {
                lastNonEmptyClause = ""
                container.pipeline.handleTypingUpdate("", pkg, isPasswordField = true)
                return
            }
            if (!isEditableInputNode(node, event.className)) return
            val rawText = extractNodeTextWithoutHint(node)
            val clause = extractActiveClause(rawText, node.textSelectionEnd)
            if (clause.isNotEmpty()) {
                lastNonEmptyClause = clause
                lastTypingPackage = pkg
                lastTypingTimestampMs = System.currentTimeMillis()
                container.pipeline.handleTypingUpdate(clause, pkg, isPasswordField = false)
            } else {
                // Focusing an empty input box must reset stale draft text so it isn't misread as Send
                lastNonEmptyClause = ""
            }
        } finally {
            recycleCompat(node)
        }
    }

    @Suppress("DEPRECATION")
    private fun recycleCompat(node: AccessibilityNodeInfo) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            try {
                node.recycle()
            } catch (_: Exception) {
            }
        }
    }

    private fun processInputClause(
        clause: String,
        pkg: String,
        event: AccessibilityEvent,
        container: AppContainer
    ) {
        val now = System.currentTimeMillis()
        if (clause.isNotEmpty()) {
            lastNonEmptyClause = clause
            lastTypingPackage = pkg
            lastTypingTimestampMs = now
            container.pipeline.handleTypingUpdate(clause, pkg, isPasswordField = false)
            return
        }

        // Detect tapping "发送" in WeChat / Feishu / QQ while distinguishing single-char Backspace deletion
        val wasRecentSameApp = pkg == lastTypingPackage && (now - lastTypingTimestampMs) < 120_000L
        val prev = lastNonEmptyClause
        val isSingleCharBackspace = event.removedCount == 1 && event.addedCount == 0
        val isBulkClear = prev.length >= 2 && !isSingleCharBackspace
        if (wasRecentSameApp && isBulkClear && PrivacyShield.chineseCharacterCount(prev) >= 2) {
            lastNonEmptyClause = ""
            container.pipeline.handleCommitOrSend(prev, pkg)
        } else {
            lastNonEmptyClause = ""
            container.pipeline.handleTypingUpdate("", pkg, isPasswordField = false)
        }
    }

    private fun isEditableInputNode(node: AccessibilityNodeInfo, eventClassName: CharSequence?): Boolean {
        if (node.isEditable) return true
        val cls = (node.className ?: eventClassName)?.toString().orEmpty()
        return cls.contains("EditText", ignoreCase = true) ||
            cls.contains("AutoComplete", ignoreCase = true)
    }

    private fun extractNodeTextWithoutHint(node: AccessibilityNodeInfo): String {
        if (node.isShowingHintText) return ""
        val text = node.text?.toString().orEmpty()
        if (text.isEmpty()) return ""
        val hint = node.hintText?.toString().orEmpty()
        if (hint.isNotEmpty() && text == hint) return ""
        return text
    }

    private fun extractActiveClause(rawText: String, selectionEnd: Int): String {
        if (rawText.isBlank()) return ""
        val slice = if (selectionEnd in 1..rawText.length) {
            rawText.substring(0, selectionEnd)
        } else {
            rawText
        }
        val activeLine = slice.lineSequence()
            .map { it.trim() }
            .lastOrNull { it.isNotEmpty() }
            .orEmpty()
        if (activeLine.length <= 160) return activeLine

        // For very long paragraphs, keep the latest ~150 chars starting after a sentence boundary
        val tail = activeLine.takeLast(160)
        val breakIdx = tail.indexOfFirst { "。！？!?;；".contains(it) }
        return if (breakIdx in 0..70 && breakIdx + 1 < tail.length) {
            tail.substring(breakIdx + 1).trim()
        } else {
            tail.trim()
        }
    }

    private fun isImePackage(pkg: String): Boolean {
        val lower = pkg.lowercase()
        if (lower.contains("inputmethod") ||
            lower.startsWith("com.baidu.input") ||
            lower.startsWith("com.sohu.inputmethod") ||
            lower.startsWith("com.tencent.wetype") ||
            lower.startsWith("com.iflytek.inputmethod") ||
            lower.startsWith("com.google.android.inputmethod")
        ) {
            return true
        }
        val now = System.currentTimeMillis()
        if (now - lastImeRefreshMs > 30_000L) {
            refreshImePackages()
        }
        return cachedImePackages.contains(lower)
    }

    private fun refreshImePackages() {
        lastImeRefreshMs = System.currentTimeMillis()
        try {
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager ?: return
            val set = HashSet<String>()
            for (imi in imm.enabledInputMethodList) {
                set.add(imi.packageName.lowercase())
            }
            cachedImePackages = set
        } catch (_: Exception) {
        }
    }

    companion object {
        fun isServiceEnabled(context: Context): Boolean {
            val expected = ComponentName(context, SubtleAccessibilityService::class.java)
            val enabledServices = Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
            ) ?: return false

            val splitter = TextUtils.SimpleStringSplitter(':')
            splitter.setString(enabledServices)
            while (splitter.hasNext()) {
                val componentStr = splitter.next()
                val enabledComponent = ComponentName.unflattenFromString(componentStr)
                if (enabledComponent != null && enabledComponent == expected) {
                    return true
                }
            }
            return false
        }
    }
}
