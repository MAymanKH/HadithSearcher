package com.moaymandev.hadithsearcher

import android.Manifest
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
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var sharedTextChannel: MethodChannel? = null
    private var pendingSharedText: Map<String, Any>? = null
    private var shareListenerReady = false
    private var notificationsChannel: MethodChannel? = null
    private var pendingNotificationAction: Map<String, Any?>? = null
    private var notificationListenerReady = false
    private var pendingPermissionResult: MethodChannel.Result? = null
    private val notificationExecutor = Executors.newSingleThreadExecutor()
    private var replayPlatform: ReplayPlatform? = null

    private fun receiveNotificationIntent(intent: Intent?) {
        if (intent == null) return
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
        if (intent?.type != "text/plain") return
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
        replayPlatform = ReplayPlatform(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hadithsearcher/updates")
            .setMethodCallHandler { call, result ->
                if (call.method == "supportedAbis") {
                    result.success(Build.SUPPORTED_ABIS.toList())
                } else if (call.method == "availableVersionCode") {
                    DistributionUpdates.availableVersionCode(this, result)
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
                        result.success(true)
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
                            runOnUiThread { result.success(null) }
                        } catch (error: Throwable) {
                            runOnUiThread {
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
                            runOnUiThread { result.success(null) }
                        } catch (error: Throwable) {
                            runOnUiThread {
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
                            runOnUiThread { result.success(json) }
                        } catch (error: Throwable) {
                            runOnUiThread {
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hadithsearcher/telemetry")
            .setMethodCallHandler { call, result ->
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
                        val deleted = !cache.exists() || cache.deleteRecursively()
                        if (deleted) result.success(null)
                        else result.error("cache", "Could not clear diagnostics cache", null)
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
                        val deleted = directories.map { !it.exists() || it.deleteRecursively() }.all { it }
                        val token = call.argument<String>("projectToken") ?: ""
                        val identityCleared = if (token.isNotEmpty()) {
                            getSharedPreferences("posthog-android-$token", MODE_PRIVATE).edit().clear().commit()
                        } else true
                        if (deleted && identityCleared) result.success(null)
                        else result.error("cache", "Could not clear analytics cache", null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        replayPlatform?.close()
        replayPlatform = null
        notificationListenerReady = false
        notificationsChannel?.setMethodCallHandler(null)
        notificationsChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        notificationExecutor.shutdown()
        super.onDestroy()
    }

    companion object {
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1001
    }
}
