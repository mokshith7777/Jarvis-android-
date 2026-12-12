package com.mokshith.jarvis.ai
import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Bitmap
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.view.Display
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * JARVIS Accessibility Service.
 *
 * Dumps the visible screen hierarchy for the LLM and emulates user
 * interactions (tap, swipe, scroll, type, global keys, screenshots).
 * Flutter talks to it through MainActivity's MethodChannel bridge using
 * the [instance] companion reference.
 */
class AgentAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var instance: AgentAccessibilityService? = null
            private set

        /** True while the service is bound and connected by the system. */
        val isConnected: Boolean get() = instance != null
    }

    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private val indexExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    @Volatile private var lastSocialIndexAt = 0L
    private val socialIndexPackages = setOf(
        "com.instagram.android", "com.google.android.youtube", "com.twitter.android",
        "com.whatsapp", "com.linkedin.android", "org.telegram.messenger", "com.android.chrome"
    )

    private fun collectSocialIndex(event: AccessibilityEvent, pkg: String) {
        if (event.eventType != AccessibilityEvent.TYPE_VIEW_SCROLLED || pkg !in socialIndexPackages) return
        if (!getSharedPreferences("jarvis_local_index", MODE_PRIVATE).getBoolean("social_indexing_enabled", false)) return
        val now = System.currentTimeMillis()
        if (now - lastSocialIndexAt < 3500L) return
        lastSocialIndexAt = now
        val root = rootInActiveWindow ?: event.source ?: return
        val text = StringBuilder()
        fun visit(node: AccessibilityNodeInfo?, depth: Int) {
            if (node == null) return
            try {
                if (depth > 18 || text.length >= 12000) return
                if (!node.isPassword) {
                    val value = node.text?.toString()?.trim().orEmpty()
                    val desc = node.contentDescription?.toString()?.trim().orEmpty()
                    if (value.isNotEmpty()) text.append(value).append('\n')
                    if (desc.isNotEmpty() && desc != value) text.append(desc).append('\n')
                }
                for (i in 0 until node.childCount) {
                    if (text.length >= 12000) break
                    visit(node.getChild(i), depth + 1)
                }
            } finally {
                try { node.recycle() } catch (_: Exception) {}
            }
        }
        try {
            visit(root, 0)
            val content = text.toString().trim().take(12000)
            if (content.length >= 24) {
                indexExecutor.execute {
                    try {
                        JarvisLocalIndexDb.getInstance(applicationContext)
                            .indexDocument("social_screen", pkg, content, now)
                    } catch (error: Exception) {
                        android.util.Log.w("JARVIS_INDEX", "Background screen indexing failed", error)
                    }
                }
            }
        } catch (error: Exception) {
            android.util.Log.w("JARVIS_INDEX", "Screen indexing failed", error)
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    // ------------------------------------------------------------------
    // Autonomous Macro Recording
    // ------------------------------------------------------------------
    @Volatile
    var isRecordingMacro: Boolean = false
        private set

    private val macroEvents = mutableListOf<Map<String, Any>>()

    fun startMacroRecording() {
        synchronized(macroEvents) {
            macroEvents.clear()
        }
        isRecordingMacro = true
    }

    fun stopMacroRecording(): List<Map<String, Any>> {
        isRecordingMacro = false
        synchronized(macroEvents) {
            return ArrayList(macroEvents)
        }
    }

    fun getMacroRecordingStatus(): Boolean = isRecordingMacro

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        val pkg = event.packageName?.toString() ?: ""
        if (pkg == packageName) return // Ignore self-interactions inside JARVIS
        collectSocialIndex(event, pkg)
        if (!isRecordingMacro) return

        when (event.eventType) {
            AccessibilityEvent.TYPE_VIEW_CLICKED -> {
                val node = event.source
                try {
                    val rect = Rect()
                    node?.getBoundsInScreen(rect)
                    val text = event.text?.joinToString(" ")?.trim() ?: ""
                    val desc = event.contentDescription?.toString()?.trim() ?: ""
                    val label = if (text.isNotEmpty()) text else desc
                    val viewId = node?.viewIdResourceName ?: ""
                    val map = mutableMapOf<String, Any>(
                        "type" to "click",
                        "label" to label,
                        "x" to rect.centerX(),
                        "y" to rect.centerY(),
                        "package" to pkg,
                        "viewId" to viewId,
                        "timestamp" to System.currentTimeMillis()
                    )
                    synchronized(macroEvents) { macroEvents.add(map) }
                } finally {
                    try { node?.recycle() } catch (_: Exception) {}
                }
            }
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> {
                val text = event.text?.joinToString("") ?: ""
                if (text.isNotEmpty()) {
                    val map = mutableMapOf<String, Any>(
                        "type" to "type",
                        "text" to text,
                        "package" to pkg,
                        "timestamp" to System.currentTimeMillis()
                    )
                    synchronized(macroEvents) {
                        if (macroEvents.isNotEmpty() && macroEvents.last()["type"] == "type") {
                            macroEvents[macroEvents.size - 1] = map
                        } else {
                            macroEvents.add(map)
                        }
                    }
                }
            }
            AccessibilityEvent.TYPE_VIEW_SCROLLED -> {
                val map = mutableMapOf<String, Any>(
                    "type" to "scroll",
                    "direction" to "down",
                    "package" to pkg,
                    "timestamp" to System.currentTimeMillis()
                )
                synchronized(macroEvents) {
                    val last = macroEvents.lastOrNull()
                    val lastTime = (last?.get("timestamp") as? Long) ?: 0L
                    if (last?.get("type") != "scroll" || (System.currentTimeMillis() - lastTime > 600)) {
                        macroEvents.add(map)
                    }
                }
            }
        }
    }

    override fun onInterrupt() {
        // No-op: automation is driven explicitly by the Dart side.
    }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        if (instance === this) instance = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        mainHandler.removeCallbacksAndMessages(null)
        indexExecutor.shutdownNow()
        super.onDestroy()
    }

    // ------------------------------------------------------------------
    // Screen dump
    // ------------------------------------------------------------------

    /**
     * Recursively traverses the foreground app's window tree and flattens
     * "interesting" nodes (visible nodes with a label or an interaction
     * affordance) into a list of maps.
     *
     * Window selection strategy, in order:
     * 1. [rootInActiveWindow], unless it belongs to JARVIS itself while
     *    another app is visibly in front (our own task never feeds the LLM —
     *    otherwise the agent reads its own transcript and gets confused).
     * 2. Otherwise the active/focused window from [windows].
     * 3. Otherwise the first non-JARVIS application window.
     *
     * Our own package is only dumped as a last resort (e.g. the user runs a
     * task that stays inside JARVIS).
     */
    fun dumpScreen(): List<Map<String, Any>> {
        val self = packageName
        val active = rootInActiveWindow
        if (active != null && active.packageName != self) {
            return traverseAll(listOf(active))
        }

        val candidates = mutableListOf<Pair<Boolean, AccessibilityNodeInfo>>()
        try {
            windows?.forEach { window ->
                val root = window.root ?: return@forEach
                candidates.add((window.isActive || window.isFocused) to root)
            }
        } catch (error: Exception) {
            android.util.Log.w("JARVIS_ACCESS", "Unable to enumerate accessibility windows", error)
        }

        val chosen = candidates.firstOrNull { it.first && it.second.packageName != self }?.second
            ?: candidates.firstOrNull { it.second.packageName != self }?.second
            ?: active
        for ((_, root) in candidates) {
            if (root !== chosen) {
                try { root.recycle() } catch (_: Exception) {}
            }
        }
        if (active != null && active !== chosen) {
            try { active.recycle() } catch (_: Exception) {}
        }
        return if (chosen != null) traverseAll(listOf(chosen)) else emptyList()
    }

    private fun traverseAll(
        roots: List<AccessibilityNodeInfo>
    ): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        var index = 0
        for (root in roots) {
            index = traverse(root, index, out)
        }
        return out
    }
    private fun traverse(
        node: AccessibilityNodeInfo?,
        startIndex: Int,
        out: MutableList<Map<String, Any>>
    ): Int {
        if (node == null) return startIndex
        var index = startIndex
        try {
            val rect = Rect()
            node.getBoundsInScreen(rect)
            val text = node.text?.toString().orEmpty()
            val desc = node.contentDescription?.toString().orEmpty()
            val className = node.className?.toString().orEmpty()
            val viewId = node.viewIdResourceName.orEmpty()
            val interactive = node.isClickable || node.isEditable || node.isScrollable ||
                node.isCheckable || node.isLongClickable
            val hasLabel = text.isNotBlank() || desc.isNotBlank()
            val onScreen = rect.width() > 0 && rect.height() > 0
            if (node.isVisibleToUser && onScreen && (interactive || hasLabel)) {
                out.add(hashMapOf(
                    "index" to index, "text" to text, "contentDescription" to desc,
                    "className" to className, "viewId" to viewId,
                    "isClickable" to node.isClickable, "isEditable" to node.isEditable,
                    "isScrollable" to node.isScrollable, "isCheckable" to node.isCheckable,
                    "isEnabled" to node.isEnabled, "left" to rect.left, "top" to rect.top,
                    "right" to rect.right, "bottom" to rect.bottom,
                    "centerX" to rect.centerX(), "centerY" to rect.centerY()
                ))
                index++
            }
            for (i in 0 until node.childCount) {
                val child = node.getChild(i) ?: continue
                index = traverse(child, index, out)
            }
        } finally {
            try { node.recycle() } catch (_: Exception) {}
        }
        return index
    }

    // ------------------------------------------------------------------
    // Gestures
    // ------------------------------------------------------------------

    /** Short tap at absolute screen coordinates. */
    fun clickAt(x: Float, y: Float, result: MethodChannel.Result) {
        val path = Path().apply { moveTo(x, y) }
        val stroke = GestureDescription.StrokeDescription(path, 0L, 80L)
        dispatch(GestureDescription.Builder().addStroke(stroke).build(), result)
    }

    /** Linear swipe between two points over [durationMs] milliseconds. */
    fun swipe(
        startX: Float,
        startY: Float,
        endX: Float,
        endY: Float,
        durationMs: Long,
        result: MethodChannel.Result
    ) {
        val path = Path().apply {
            moveTo(startX, startY)
            lineTo(endX, endY)
        }
        val clamped = durationMs.coerceIn(50L, 5000L)
        val stroke = GestureDescription.StrokeDescription(path, 0L, clamped)
        dispatch(GestureDescription.Builder().addStroke(stroke).build(), result)
    }
    /**
     * Scrolls the screen. Semantics: [direction] is the content direction to
     * reveal, so "down" reveals content further down the page (finger swipes
     * up). Prefers a native scroll action on the first scrollable node and
     * falls back to a swipe gesture.
     */
    fun scroll(direction: String, result: MethodChannel.Result) {
        val forward = direction.lowercase() == "down" || direction.lowercase() == "right"
        val vertical =
            direction.lowercase() == "down" || direction.lowercase() == "up"

        val scrollable = findFirstScrollable(rootInActiveWindow)
        if (scrollable != null) {
            try {
                val action = if (forward) AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
                    else AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
                if (scrollable.performAction(action)) {
                    result.success(true)
                    return
                }
            } finally {
                try { scrollable.recycle() } catch (_: Exception) {}
            }
        }

        // Gesture fallback.
        val metrics = resources.displayMetrics
        val w = metrics.widthPixels.toFloat()
        val h = metrics.heightPixels.toFloat()
        val cx = w / 2f
        val cy = h / 2f
        val dy = h * 0.30f
        val dx = w * 0.30f
        when (direction.lowercase()) {
            "down" -> swipe(cx, cy + dy / 2, cx, cy - dy / 2, 380, result)
            "up" -> swipe(cx, cy - dy / 2, cx, cy + dy / 2, 380, result)
            "left" -> swipe(cx - dx / 2, cy, cx + dx / 2, cy, 380, result)
            "right" -> swipe(cx + dx / 2, cy, cx - dx / 2, cy, 380, result)
            else -> {
                if (vertical) swipe(cx, cy + dy / 2, cx, cy - dy / 2, 380, result)
                else result.success(false)
            }
        }
    }

    private fun dispatch(gesture: GestureDescription, result: MethodChannel.Result) {
        val accepted = dispatchGesture(
            gesture,
            object : GestureResultCallback() {
                override fun onCompleted(gestureDescription: GestureDescription?) {
                    mainHandler.post { result.success(true) }
                }

                override fun onCancelled(gestureDescription: GestureDescription?) {
                    mainHandler.post { result.success(false) }
                }
            },
            mainHandler
        )
        if (!accepted) result.success(false)
    }

    private fun findFirstScrollable(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
        if (node == null) return null
        var retained = false
        try {
            if (node.isScrollable && node.isVisibleToUser) {
                retained = true
                return node
            }
            for (i in 0 until node.childCount) {
                val found = findFirstScrollable(node.getChild(i))
                if (found != null) return found
            }
            return null
        } finally {
            if (!retained) {
                try { node.recycle() } catch (_: Exception) {}
            }
        }
    }
    // ------------------------------------------------------------------
    // Text input
    // ------------------------------------------------------------------

    /**
     * Sets [text] into the currently focused editable node, or the first
     * editable node found on screen. Returns false when no input exists.
     */
    fun typeText(text: String): Boolean {
        val root = rootInActiveWindow ?: return false
        val focused = try {
            root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        } catch (error: Exception) {
            try { root.recycle() } catch (_: Exception) {}
            throw error
        }
        val target: AccessibilityNodeInfo?
        if (focused != null && focused.isEditable) {
            try { root.recycle() } catch (_: Exception) {}
            target = focused
        } else {
            try { focused?.recycle() } catch (_: Exception) {}
            target = findFirstEditable(root) // Consumes and recycles the root tree.
        }
        if (target == null) return false
        return try {
            target.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
            val args = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
            }
            target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
        } finally {
            try { target.recycle() } catch (_: Exception) {}
        }
    }

    private fun findFirstEditable(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
        if (node == null) return null
        var retained = false
        try {
            if (node.isEditable && node.isVisibleToUser && node.isEnabled) {
                retained = true
                return node
            }
            for (i in 0 until node.childCount) {
                val found = findFirstEditable(node.getChild(i))
                if (found != null) return found
            }
            return null
        } finally {
            if (!retained) {
                try { node.recycle() } catch (_: Exception) {}
            }
        }
    }

    // ------------------------------------------------------------------
    // Global keys
    // ------------------------------------------------------------------

    /** Handles back/home/recents/notifications/lock plus IME enter. */
    fun pressKey(key: String): Boolean = when (key.lowercase()) {
        "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
        "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
        "recents", "recent" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
        "notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
        "quick_settings" -> performGlobalAction(GLOBAL_ACTION_QUICK_SETTINGS)
        "power_dialog" -> performGlobalAction(GLOBAL_ACTION_POWER_DIALOG)
        "lock" -> Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN)
        "enter" -> pressImeEnter()
        else -> false
    }

    private fun pressImeEnter(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        val root = rootInActiveWindow ?: return false
        val target = try {
            root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        } finally {
            try { root.recycle() } catch (_: Exception) {}
        } ?: return false
        return try {
            target.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
        } finally {
            try { target.recycle() } catch (_: Exception) {}
        }
    }

    // ------------------------------------------------------------------
    // Screenshot (Android 11+ / API 30+)
    // ------------------------------------------------------------------

    /** Captures the screen and delivers a Base64-encoded PNG via [result]. */
    fun takeScreenshotBase64(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.error(
                "UNSUPPORTED",
                "Screenshots require Android 11 (API 30) or newer",
                null
            )
            return
        }
        takeScreenshot(
            Display.DEFAULT_DISPLAY,
            mainExecutor,
            object : TakeScreenshotCallback {
                override fun onSuccess(screenshotResult: ScreenshotResult) {
                    try {
                        val hwBuffer = screenshotResult.hardwareBuffer
                        val hwBitmap =
                            Bitmap.wrapHardwareBuffer(hwBuffer, screenshotResult.colorSpace)
                        hwBuffer.close()
                        if (hwBitmap == null) {
                            mainHandler.post {
                                result.error("FAILED", "wrapHardwareBuffer returned null", null)
                            }
                            return
                        }
                        val soft = hwBitmap.copy(Bitmap.Config.ARGB_8888, false)
                        hwBitmap.recycle()
                        val stream = ByteArrayOutputStream()
                        soft.compress(Bitmap.CompressFormat.PNG, 85, stream)
                        soft.recycle()
                        val b64 = Base64.encodeToString(stream.toByteArray(), Base64.NO_WRAP)
                        mainHandler.post { result.success(b64) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("FAILED", e.message, null) }
                    }
                }

                override fun onFailure(errorCode: Int) {
                    mainHandler.post {
                        result.error("FAILED", "takeScreenshot failed with code $errorCode", null)
                    }
                }
            }
        )
    }

    /** JPEG screen snapshot for an explicitly opted-in, owner-authorized request. */
    fun takeScreenshotWithMeta(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.error("UNSUPPORTED", "Screen snapshots require Android 11 (API 30) or newer.", null)
            return
        }
        val power = getSystemService(POWER_SERVICE) as? android.os.PowerManager
        val keyguard = getSystemService(android.content.Context.KEYGUARD_SERVICE) as? android.app.KeyguardManager
        if (power?.isInteractive != true || keyguard?.isKeyguardLocked == true) {
            result.error("SCREEN_OFF", "The device screen is currently off or locked.", null)
            return
        }

        fun capture(retriedIntervalError: Boolean) {
            takeScreenshot(
                Display.DEFAULT_DISPLAY,
                mainExecutor,
                object : TakeScreenshotCallback {
                    override fun onSuccess(screenshotResult: ScreenshotResult) {
                        try {
                            val hardware = screenshotResult.hardwareBuffer
                            val wrapped = Bitmap.wrapHardwareBuffer(hardware, screenshotResult.colorSpace)
                            hardware.close()
                            if (wrapped == null) {
                                mainHandler.post { result.error("FAILED", "The screen image could not be decoded.", null) }
                                return
                            }
                            val bitmap = wrapped.copy(Bitmap.Config.ARGB_8888, false)
                            wrapped.recycle()
                            if (bitmap == null) {
                                mainHandler.post { result.error("FAILED", "The screen image could not be prepared.", null) }
                                return
                            }
                            val originalWidth = bitmap.width
                            val originalHeight = bitmap.height
                            val longest = maxOf(originalWidth, originalHeight)
                            val scale = minOf(1.0, 1440.0 / longest.toDouble())
                            val output = if (scale < 1.0) {
                                Bitmap.createScaledBitmap(
                                    bitmap,
                                    (originalWidth * scale).toInt().coerceAtLeast(1),
                                    (originalHeight * scale).toInt().coerceAtLeast(1),
                                    true
                                )
                            } else bitmap
                            if (output !== bitmap) bitmap.recycle()

                            fun encode(quality: Int): ByteArray {
                                val stream = ByteArrayOutputStream()
                                output.compress(Bitmap.CompressFormat.JPEG, quality, stream)
                                return stream.toByteArray()
                            }
                            var bytes = encode(85)
                            if (bytes.size > 5_000_000) bytes = encode(70)
                            val width = output.width
                            val height = output.height
                            output.recycle()
                            if (bytes.size > 5_000_000) {
                                mainHandler.post { result.error("TOO_LARGE", "The screen image exceeds the 5 MB Telegram upload target.", null) }
                                return
                            }
                            val activePackage = rootInActiveWindow?.packageName?.toString() ?: "Unknown app"
                            val payload = mapOf(
                                "base64" to Base64.encodeToString(bytes, Base64.NO_WRAP),
                                "mimeType" to "image/jpeg",
                                "activePackage" to activePackage,
                                "width" to width,
                                "height" to height,
                                "timestamp" to System.currentTimeMillis()
                            )
                            mainHandler.post { result.success(payload) }
                        } catch (error: Exception) {
                            mainHandler.post { result.error("FAILED", error.message ?: "Screen snapshot failed.", null) }
                        }
                    }

                    override fun onFailure(errorCode: Int) {
                        // Android reports code 3 when another screenshot was requested too soon.
                        if (errorCode == 3 && !retriedIntervalError) {
                            mainHandler.postDelayed({ capture(true) }, 1100L)
                            return
                        }
                        val message = if (errorCode == AccessibilityService.ERROR_TAKE_SCREENSHOT_SECURE_WINDOW) {
                            "This screen is protected by Android FLAG_SECURE and cannot be captured."
                        } else {
                            "Android screen capture failed (code $errorCode). Check Accessibility access and try again."
                        }
                        mainHandler.post { result.error("SCREENSHOT_FAILED", message, errorCode) }
                    }
                }
            )
        }
        capture(false)
    }

}
