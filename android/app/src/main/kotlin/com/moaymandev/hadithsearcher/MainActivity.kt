package com.moaymandev.hadithsearcher

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import com.moaymandev.hadithsearcher.notifications.NotificationEngine
import com.moaymandev.hadithsearcher.notifications.NotificationPoster
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.sentry.Sentry
import io.sentry.protocol.User
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var updatesChannel: MethodChannel? = null
    private var telemetryChannel: MethodChannel? = null
    private var sharedTextChannel: MethodChannel? = null
    private var pendingSharedText: Map<String, Any>? = null
    private var shareListenerReady = false
    private var notificationsChannel: MethodChannel? = null
    private var pendingNotificationAction: Map<String, Any?>? = null
    private var notificationListenerReady = false
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingSaveFileResult: MethodChannel.Result? = null
    private var pendingSaveFileContent: String? = null
    private var pendingPickFileResult: MethodChannel.Result? = null
    private val notificationExecutor = Executors.newSingleThreadExecutor()
    private val fileTransferExecutor = Executors.newSingleThreadExecutor()
    private var dataTransferChannel: MethodChannel? = null
    private var replayPlatform: ReplayPlatform? = null
    @Volatile
    private var engineAttached = false

    private fun replyOnUiThread(block: () -> Unit) {
        runOnUiThread {
            if (engineAttached && !isDestroyed) block()
        }
    }

    private fun guardedResult(result: MethodChannel.Result): MethodChannel.Result =
        object : MethodChannel.Result {
            override fun success(value: Any?) = replyOnUiThread { result.success(value) }
            override fun error(code: String, message: String?, details: Any?) =
                replyOnUiThread { result.error(code, message, details) }
            override fun notImplemented() = replyOnUiThread { result.notImplemented() }
        }

    private fun receiveNotificationIntent(intent: Intent?) {
        if (intent == null) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        val action = intent.getStringExtra(NotificationPoster.EXTRA_NOTIFICATION_ACTION) ?: return
        val id = if (intent.hasExtra(NotificationPoster.EXTRA_NOTIFICATION_ID)) {
            intent.getIntExtra(NotificationPoster.EXTRA_NOTIFICATION_ID, -1).takeIf { it > 0 }
        } else {
            null
        }
        if (id != null) {
            NotificationPoster.cancelNotification(this, id)
        }
        val body = intent.getStringExtra(NotificationPoster.EXTRA_NOTIFICATION_BODY).orEmpty()
        val url = intent.getStringExtra(NotificationPoster.EXTRA_NOTIFICATION_URL)
        val payload = mapOf<String, Any?>(
            "id" to id,
            "action" to action,
            "body" to body,
            "url" to url,
        )
        if (notificationListenerReady) {
            notificationsChannel?.invokeMethod("notificationAction", payload)
        } else {
            pendingNotificationAction = payload
        }
        intent.removeExtra(NotificationPoster.EXTRA_NOTIFICATION_ID)
        intent.removeExtra(NotificationPoster.EXTRA_NOTIFICATION_ACTION)
        intent.removeExtra(NotificationPoster.EXTRA_NOTIFICATION_BODY)
        intent.removeExtra(NotificationPoster.EXTRA_NOTIFICATION_URL)
    }

    private fun receiveSharedText(intent: Intent?) {
        if (intent == null || (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        if (intent.type != "text/plain") return
        val extra = when (intent.action) {
            Intent.ACTION_SEND -> Intent.EXTRA_TEXT
            Intent.ACTION_PROCESS_TEXT -> Intent.EXTRA_PROCESS_TEXT
            else -> return
        }
        val text = intent.getCharSequenceExtra(extra)?.toString()?.trim()
        if (text.isNullOrEmpty()) return
        val sharedText = mapOf("text" to text, "autoSearch" to (extra == Intent.EXTRA_PROCESS_TEXT))
        if (shareListenerReady) {
            sharedTextChannel?.invokeMethod("sharedText", sharedText)
        } else {
            pendingSharedText = sharedText
        }
        intent.removeExtra(extra)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receiveSharedText(intent)
        receiveNotificationIntent(intent)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.enableEdgeToEdge(window)
        receiveSharedText(intent)
        receiveNotificationIntent(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            EXPORT_FILE_REQUEST_CODE -> {
                val result = pendingSaveFileResult
                val content = pendingSaveFileContent
                pendingSaveFileResult = null
                pendingSaveFileContent = null
                if (result == null) return
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null || content == null) {
                    result.success(false)
                    return
                }
                fileTransferExecutor.execute {
                    try {
                        val stream = contentResolver.openOutputStream(uri, "wt")
                            ?: contentResolver.openOutputStream(uri)
                            ?: throw IllegalStateException("Could not open output stream")
                        stream.use { out ->
                            out.write(content.toByteArray(Charsets.UTF_8))
                            out.flush()
                        }
                        replyOnUiThread { result.success(true) }
                    } catch (error: Throwable) {
                        replyOnUiThread {
                            result.error("export_write_failed", error.javaClass.simpleName, null)
                        }
                    }
                }
                return
            }
            IMPORT_FILE_REQUEST_CODE -> {
                val result = pendingPickFileResult
                pendingPickFileResult = null
                if (result == null) return
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success(null)
                    return
                }
                fileTransferExecutor.execute {
                    try {
                        val stream = contentResolver.openInputStream(uri)
                            ?: throw IllegalStateException("Could not open input stream")
                        val bytes = stream.use { input ->
                            val buffer = java.io.ByteArrayOutputStream()
                            val chunk = ByteArray(8192)
                            var total = 0
                            var bomChecked = false
                            var checkedJsonStart = false
                            while (true) {
                                val read = input.read(chunk)
                                if (read == -1) break
                                var writeStart = 0
                                if (!bomChecked) {
                                    bomChecked = true
                                    if (read >= 3 &&
                                        chunk[0] == 0xEF.toByte() &&
                                        chunk[1] == 0xBB.toByte() &&
                                        chunk[2] == 0xBF.toByte()
                                    ) {
                                        writeStart = 3
                                    }
                                }
                                if (!checkedJsonStart) {
                                    var index = writeStart
                                    while (index < read && chunk[index].toInt().toChar().isWhitespace()) {
                                        index++
                                    }
                                    if (index < read) {
                                        if (chunk[index] != '{'.code.toByte()) {
                                            throw IllegalArgumentException("Not a JSON backup object")
                                        }
                                        checkedJsonStart = true
                                    }
                                }
                                val written = read - writeStart
                                total += written
                                if (total > MAX_IMPORT_BYTES) {
                                    throw IllegalArgumentException("Backup file too large")
                                }
                                if (written > 0) {
                                    buffer.write(chunk, writeStart, written)
                                }
                            }
                            buffer.toByteArray()
                        }
                        val decoder = Charsets.UTF_8.newDecoder()
                            .onMalformedInput(CodingErrorAction.REPORT)
                            .onUnmappableCharacter(CodingErrorAction.REPORT)
                        val text = decoder.decode(ByteBuffer.wrap(bytes)).toString()
                        replyOnUiThread { result.success(text) }
                    } catch (error: CharacterCodingException) {
                        replyOnUiThread {
                            result.error("invalid_backup_file", error.javaClass.simpleName, null)
                        }
                    } catch (error: IllegalArgumentException) {
                        replyOnUiThread {
                            val code = if (error.message == "Not a JSON backup object") {
                                "invalid_backup_file"
                            } else {
                                "import_read_failed"
                            }
                            result.error(code, error.javaClass.simpleName, null)
                        }
                    } catch (error: Throwable) {
                        replyOnUiThread {
                            result.error("import_read_failed", error.javaClass.simpleName, null)
                        }
                    }
                }
                return
            }
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        engineAttached = true
        replayPlatform = ReplayPlatform(this, flutterEngine.dartExecutor.binaryMessenger)
        updatesChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hadithsearcher/updates")
        updatesChannel?.setMethodCallHandler { call, result ->
            if (call.method == "supportedAbis") {
                result.success(Build.SUPPORTED_ABIS.toList())
            } else if (call.method == "availableVersionCode") {
                DistributionUpdates.availableVersionCode(this, guardedResult(result))
            } else {
                result.notImplemented()
            }
        }
        sharedTextChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hadithsearcher/shared_text")
        sharedTextChannel?.setMethodCallHandler { call, result ->
            if (call.method == "consumeSharedText") {
                shareListenerReady = true
                result.success(pendingSharedText)
                pendingSharedText = null
            } else {
                result.notImplemented()
            }
        }
        notificationsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hadithsearcher/notifications")
        notificationsChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                        result.success(NotificationPoster.hasNotificationPermission(this))
                    } else if (ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.POST_NOTIFICATIONS,
                        ) == PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(NotificationPoster.hasNotificationPermission(this))
                    } else {
                        pendingPermissionResult?.success(false)
                        pendingPermissionResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            NOTIFICATION_PERMISSION_REQUEST_CODE,
                        )
                    }
                }
                "hasPermission" -> {
                    result.success(NotificationPoster.hasNotificationPermission(this))
                }
                "openNotificationSettings" -> {
                    val settingsIntent = Intent().apply {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            action = Settings.ACTION_APP_NOTIFICATION_SETTINGS
                            putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        } else {
                            action = "android.settings.APP_NOTIFICATION_SETTINGS"
                            putExtra("app_package", packageName)
                            putExtra("app_uid", applicationInfo.uid)
                        }
                    }
                    runCatching { startActivity(settingsIntent) }
                    result.success(null)
                }
                "configure" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val language = call.argument<String>("language") ?: "ar"
                    val feedUrl = call.argument<String>("feedUrl").orEmpty()
                    val resetBaseline = call.argument<Boolean>("resetBaseline") ?: false
                    notificationExecutor.execute {
                        try {
                            NotificationEngine.configure(
                                context = applicationContext,
                                enabled = enabled,
                                language = language,
                                feedUrl = feedUrl,
                                resetBaseline = resetBaseline,
                            )
                            replyOnUiThread { result.success(null) }
                        } catch (error: Throwable) {
                            replyOnUiThread {
                                result.error("notifications_configure", error.javaClass.simpleName, null)
                            }
                        }
                    }
                }
                "syncForeground" -> {
                    val force = call.argument<Boolean>("force") ?: false
                    notificationExecutor.execute {
                        try {
                            NotificationEngine.sync(
                                context = applicationContext,
                                isForeground = true,
                                force = force,
                                deliverNotifications = true,
                            )
                            replyOnUiThread { result.success(null) }
                        } catch (error: Throwable) {
                            replyOnUiThread {
                                result.error("notifications_sync", error.javaClass.simpleName, null)
                            }
                        }
                    }
                }
                "getHistoryJson" -> {
                    val forceRefresh = call.argument<Boolean>("forceRefresh") ?: false
                    val cacheOnly = call.argument<Boolean>("cacheOnly") ?: false
                    notificationExecutor.execute {
                        try {
                            val json = NotificationEngine.getHistoryJson(
                                context = applicationContext,
                                forceRefresh = forceRefresh,
                                cacheOnly = cacheOnly,
                            )
                            replyOnUiThread { result.success(json) }
                        } catch (error: Throwable) {
                            replyOnUiThread {
                                result.error("notifications_history", error.javaClass.simpleName, null)
                            }
                        }
                    }
                }
                "consumePendingAction" -> {
                    notificationListenerReady = true
                    result.success(pendingNotificationAction)
                    pendingNotificationAction = null
                }
                else -> result.notImplemented()
            }
        }
        dataTransferChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hadithsearcher/data_transfer")
        dataTransferChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "saveFile" -> {
                    val fileName = call.argument<String>("fileName") ?: "hadith_searcher_backup.json"
                    val content = call.argument<String>("content") ?: ""
                    pendingSaveFileResult?.success(false)
                    pendingSaveFileResult = result
                    pendingSaveFileContent = content
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/json"
                        putExtra(Intent.EXTRA_TITLE, fileName)
                    }
                    try {
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, EXPORT_FILE_REQUEST_CODE)
                    } catch (error: ActivityNotFoundException) {
                        pendingSaveFileResult = null
                        pendingSaveFileContent = null
                        result.error("no_file_picker", error.javaClass.simpleName, null)
                    }
                }
                "pickFile" -> {
                    pendingPickFileResult?.success(null)
                    pendingPickFileResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(
                            Intent.EXTRA_MIME_TYPES,
                            arrayOf("application/json", "text/plain", "application/octet-stream"),
                        )
                    }
                    try {
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, IMPORT_FILE_REQUEST_CODE)
                    } catch (error: ActivityNotFoundException) {
                        pendingPickFileResult = null
                        result.error("no_file_picker", error.javaClass.simpleName, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        telemetryChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hadithsearcher/telemetry")
        telemetryChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "configureDiagnosticsPrivacy" -> {
                        val installationId = call.argument<String>("installationId")
                        val distribution = call.argument<String>("distribution")
                        val options = Sentry.getCurrentScopes().options
                        val original = options.beforeSend
                        options.beforeSend = io.sentry.SentryOptions.BeforeSendCallback { event, hint ->
                            val report = if (original == null) event else original.execute(event, hint)
                            report?.apply {
                                user = installationId?.let { id -> User().apply { this.id = id } }
                                request = null
                                message = null
                                exceptions?.forEach { it.value = it.type }
                                breadcrumbs = emptyList()
                                distribution?.let { setTag("distribution", it) }
                            }
                        }
                        result.success(null)
                    }
                    "prepareDiagnosticsShutdown" -> {
                        val options = Sentry.getCurrentScopes().options
                        options.beforeSend = io.sentry.SentryOptions.BeforeSendCallback { _, _ -> null }
                        options.shutdownTimeoutMillis = 0
                        options.flushTimeoutMillis = 0
                        result.success(null)
                    }
                    "clearDiagnosticsCache" -> {
                        val cache = File(cacheDir, "sentry")
                        fileTransferExecutor.execute {
                            val deleted = !cache.exists() || cache.deleteRecursively()
                            replyOnUiThread {
                                if (deleted) result.success(null)
                                else result.error("cache", "Could not clear diagnostics cache", null)
                            }
                        }
                    }
                    "analyticsDeviceContext" -> {
                        val token = call.argument<String>("projectToken").orEmpty()
                        val previousId = if (token.isEmpty()) null else {
                            val preferences = getSharedPreferences("posthog-android-$token", MODE_PRIVATE)
                            // The old client never identified users. Migrate only a generated UUID.
                            preferences.getString("anonymousId", null)?.takeIf {
                                runCatching { java.util.UUID.fromString(it).toString() == it }.getOrDefault(false)
                            }
                        }
                        val properties = mutableMapOf(
                            "deviceType" to if (resources.configuration.smallestScreenWidthDp >= 600) "Tablet" else "Mobile",
                            "osVersion" to Build.VERSION.RELEASE,
                        )
                        if (previousId != null) properties["previousId"] = previousId
                        result.success(properties)
                    }
                    "clearLegacyAnalytics" -> {
                        val directories = listOf(
                            File(cacheDir, "posthog-disk-queue"),
                            File(cacheDir, "posthog-disk-replay-queue"),
                            File(cacheDir, "posthog-disk-logs-queue"),
                            File(applicationInfo.dataDir, "app_app_posthog-disk-queue")
                        )
                        val token = call.argument<String>("projectToken") ?: ""
                        fileTransferExecutor.execute {
                            val deleted = directories.map { !it.exists() || it.deleteRecursively() }.all { it }
                            val identityCleared = if (token.isNotEmpty()) {
                                applicationContext.getSharedPreferences("posthog-android-$token", MODE_PRIVATE)
                                    .edit().clear().commit()
                            } else true
                            replyOnUiThread {
                                if (deleted && identityCleared) result.success(null)
                                else result.error("cache", "Could not clear analytics cache", null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        engineAttached = false
        replayPlatform?.close()
        replayPlatform = null
        shareListenerReady = false
        sharedTextChannel?.setMethodCallHandler(null)
        sharedTextChannel = null
        updatesChannel?.setMethodCallHandler(null)
        updatesChannel = null
        telemetryChannel?.setMethodCallHandler(null)
        telemetryChannel = null
        notificationListenerReady = false
        notificationsChannel?.setMethodCallHandler(null)
        notificationsChannel = null
        dataTransferChannel?.setMethodCallHandler(null)
        dataTransferChannel = null
        pendingPermissionResult = null
        pendingSaveFileResult = null
        pendingSaveFileContent = null
        pendingPickFileResult = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        notificationExecutor.shutdown()
        fileTransferExecutor.shutdown()
        super.onDestroy()
    }

    companion object {
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1001
        private const val EXPORT_FILE_REQUEST_CODE = 1002
        private const val IMPORT_FILE_REQUEST_CODE = 1003
        private const val MAX_IMPORT_BYTES = 50 * 1024 * 1024
    }
}
