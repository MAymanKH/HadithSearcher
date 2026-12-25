package com.moaymandev.hadithsearcher.notifications

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.sentry.Sentry
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL

enum class SyncOutcome {
    SUCCESS,
    SKIPPED,
    RETRY,
    FAILURE,
}

object NotificationEngine {
    private const val FOREGROUND_COOLDOWN_MS = 30L * 60L * 1000L
    private const val BACKGROUND_COOLDOWN_MS = 15L * 60L * 1000L
    private const val HTTP_TIMEOUT_MS = 10_000
    private const val MAX_FEED_BYTES = 2 * 1024 * 1024
    private val syncLock = Any()

    fun configure(
        context: Context,
        enabled: Boolean,
        language: String,
        feedUrl: String,
        resetBaseline: Boolean,
    ) = synchronized(syncLock) {
        val appContext = context.applicationContext
        val store = NotificationStore(appContext)
        val nowMs = System.currentTimeMillis()
        val currentVersion = getInstalledVersionName(appContext)

        store.enabled = enabled
        store.language = language
        if (feedUrl.isNotBlank() && store.feedUrl != feedUrl) {
            store.feedUrl = feedUrl
            store.clearFeedMetadata()
        }
        syncVersionAndBaseline(store, currentVersion, nowMs, resetBaseline)

        NotificationChannels.ensureChannels(appContext, store.language)
        val updateExisting =
            enabled && store.scheduleVersion != NotificationScheduler.SCHEDULE_VERSION
        NotificationScheduler.syncSchedule(
            context = appContext,
            enabled = enabled,
            updateExisting = updateExisting,
        )
        if (enabled) {
            store.scheduleVersion = NotificationScheduler.SCHEDULE_VERSION
        }
    }

    fun sync(
        context: Context,
        isForeground: Boolean,
        force: Boolean,
        deliverNotifications: Boolean,
    ): SyncOutcome = synchronized(syncLock) {
        val appContext = context.applicationContext
        val store = NotificationStore(appContext)
        if (deliverNotifications && !store.enabled) {
            if (!isForeground) {
                NotificationScheduler.syncSchedule(appContext, enabled = false)
            }
            return SyncOutcome.SKIPPED
        }

        if (!isForeground && store.enabled &&
            store.scheduleVersion != NotificationScheduler.SCHEDULE_VERSION
        ) {
            NotificationScheduler.syncSchedule(
                context = appContext,
                enabled = true,
                updateExisting = true,
            )
            store.scheduleVersion = NotificationScheduler.SCHEDULE_VERSION
        }

        if (deliverNotifications && !NotificationPoster.hasNotificationPermission(appContext)) {
            return SyncOutcome.SKIPPED
        }

        val nowMs = System.currentTimeMillis()
        val currentVersion = getInstalledVersionName(appContext)
        syncVersionAndBaseline(store, currentVersion, nowMs, resetBaseline = false)

        if (!force) {
            val cooldownMs = if (isForeground) FOREGROUND_COOLDOWN_MS else BACKGROUND_COOLDOWN_MS
            val elapsed = nowMs - store.lastCheckTimestampMs
            if (elapsed in 0 until cooldownMs) {
                return SyncOutcome.SKIPPED
            }
        }

        var cacheMatchesFeed = false
        val fetchResult = fetchFeed(store)
        val rawJson = when (fetchResult) {
            is FetchResult.Updated -> {
                cacheMatchesFeed = saveFetchedFeed(store, fetchResult)
                store.lastCheckTimestampMs = nowMs
                fetchResult.body
            }
            FetchResult.NotModified -> {
                store.lastCheckTimestampMs = nowMs
                if (!deliverNotifications || !store.enabled || !needsCacheEvaluation(store, nowMs)) {
                    return SyncOutcome.SUCCESS
                }
                cacheMatchesFeed = store.hasCachedFeed()
                store.readCachedFeed()
            }
            FetchResult.RetryableError -> return SyncOutcome.RETRY
            FetchResult.PermanentError -> return SyncOutcome.FAILURE
        }

        if (!deliverNotifications || !store.enabled || rawJson.isNullOrBlank()) {
            return SyncOutcome.SUCCESS
        }

        val items = try {
            NotificationFeedParser.parse(rawJson)
        } catch (error: Throwable) {
            reportDiagnosticsError("notifications.parseFeed", error)
            return SyncOutcome.FAILURE
        }

        val deliveredIds = store.getDeliveredIds()
        val baselineMs = store.baselineTimestampMs
        val eligible = items.filter { item ->
            !deliveredIds.contains(item.id) &&
                item.isApplicable(currentVersion, nowMs) &&
                !item.isExpired(nowMs) &&
                item.publishedAtMs > baselineMs
        }.sortedWith(compareBy<RemoteNotificationItem> { it.publishedAtMs }.thenBy { it.id })

        val postedIds = if (eligible.isNotEmpty()) {
            NotificationPoster.postBatch(appContext, eligible, store.language).also { posted ->
                if (posted.isNotEmpty()) {
                    store.addDeliveredIds(posted)
                }
            }
        } else {
            emptyList()
        }

        val allEligiblePosted = eligible.isEmpty() || postedIds.size == eligible.size
        if (cacheMatchesFeed && allEligiblePosted) {
            val updatedDeliveredIds = if (postedIds.isEmpty()) deliveredIds else deliveredIds + postedIds
            val nextPendingPublishMs = items.asSequence()
                .filter { item ->
                    !updatedDeliveredIds.contains(item.id) &&
                        item.publishedAtMs > nowMs &&
                        item.publishedAtMs > baselineMs &&
                        item.isApplicableToVersion(currentVersion) &&
                        !item.isExpired(item.publishedAtMs)
                }
                .minOfOrNull { it.publishedAtMs } ?: 0L
            store.markCacheEvaluated(
                evaluated = true,
                nextPendingPublishMs = nextPendingPublishMs,
            )
        } else {
            store.markCacheEvaluated(evaluated = false)
        }

        SyncOutcome.SUCCESS
    }

    fun getHistoryJson(
        context: Context,
        forceRefresh: Boolean,
        cacheOnly: Boolean = false,
    ): String? = synchronized(syncLock) {
        val appContext = context.applicationContext
        val store = NotificationStore(appContext)
        val cached = store.readCachedFeed()
        if (cacheOnly) {
            return cached
        }
        if (forceRefresh || cached.isNullOrBlank()) {
            val fetchResult = fetchFeed(store)
            when (fetchResult) {
                is FetchResult.Updated -> {
                    saveFetchedFeed(store, fetchResult)
                    return fetchResult.body
                }
                FetchResult.NotModified -> return cached
                FetchResult.RetryableError, FetchResult.PermanentError -> return cached
            }
        }
        cached
    }

    private fun syncVersionAndBaseline(
        store: NotificationStore,
        currentVersion: String,
        nowMs: Long,
        resetBaseline: Boolean,
    ) {
        val previousVersion = store.lastAppVersion
        val appUpdated = previousVersion != null && previousVersion != currentVersion
        if (resetBaseline || store.baselineTimestampMs == 0L || appUpdated) {
            store.baselineTimestampMs = maxOf(store.baselineTimestampMs, nowMs)
            store.markCacheEvaluated(evaluated = false)
        }
        if (previousVersion != currentVersion) {
            store.lastAppVersion = currentVersion
        }
    }

    private fun needsCacheEvaluation(store: NotificationStore, nowMs: Long): Boolean {
        if (!store.cacheEvaluated) return true
        val nextPendingMs = store.nextPendingPublishMs
        return nextPendingMs > 0L && nowMs >= nextPendingMs
    }

    private fun saveFetchedFeed(store: NotificationStore, result: FetchResult.Updated): Boolean {
        if (store.writeCachedFeed(result.body)) {
            store.saveFeedMetadata(result.etag, result.lastModified)
            return true
        }
        return false
    }

    private sealed class FetchResult {
        data class Updated(
            val body: String,
            val etag: String?,
            val lastModified: String?,
        ) : FetchResult()

        data object NotModified : FetchResult()
        data object RetryableError : FetchResult()
        data object PermanentError : FetchResult()
    }

    private fun fetchFeed(store: NotificationStore): FetchResult {
        var connection: HttpURLConnection? = null
        return try {
            val url = URL(store.feedUrl)
            connection = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = HTTP_TIMEOUT_MS
                readTimeout = HTTP_TIMEOUT_MS
                useCaches = false
                setRequestProperty("Accept", "application/json")
                if (store.hasCachedFeed()) {
                    store.etag?.let { setRequestProperty("If-None-Match", it) }
                    store.lastModified?.let { setRequestProperty("If-Modified-Since", it) }
                }
            }
            val code = connection.responseCode
            when {
                code == HttpURLConnection.HTTP_NOT_MODIFIED -> FetchResult.NotModified
                code == HttpURLConnection.HTTP_OK -> {
                    val body = readBoundedUtf8(connection.inputStream, MAX_FEED_BYTES)
                    if (body == null) {
                        reportDiagnosticsError(
                            operation = "notifications.fetchFeed",
                            error = IllegalStateException("Notification feed exceeded size limit"),
                            details = mapOf("max_bytes" to MAX_FEED_BYTES, "host" to url.host),
                        )
                        FetchResult.PermanentError
                    } else {
                        FetchResult.Updated(
                            body = body,
                            etag = connection.getHeaderField("ETag"),
                            lastModified = connection.getHeaderField("Last-Modified"),
                        )
                    }
                }
                code in 500..599 || code == 429 -> FetchResult.RetryableError
                else -> {
                    reportDiagnosticsError(
                        operation = "notifications.fetchFeed",
                        error = IllegalStateException("Unexpected HTTP status"),
                        details = mapOf("status_code" to code, "host" to url.host),
                    )
                    FetchResult.PermanentError
                }
            }
        } catch (_: IOException) {
            FetchResult.RetryableError
        } catch (error: Exception) {
            reportDiagnosticsError("notifications.fetchFeed", error)
            FetchResult.PermanentError
        } finally {
            connection?.disconnect()
        }
    }

    private fun readBoundedUtf8(stream: InputStream, maxBytes: Int): String? {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        var total = 0
        stream.use { input ->
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                total += read
                if (total > maxBytes) return null
                output.write(buffer, 0, read)
            }
        }
        return String(output.toByteArray(), Charsets.UTF_8)
    }

    private fun reportDiagnosticsError(
        operation: String,
        error: Throwable,
        details: Map<String, Any> = emptyMap(),
    ) {
        if (!Sentry.isEnabled()) return
        runCatching {
            Sentry.captureException(error) { scope ->
                scope.setTag("operation", operation)
                scope.fingerprint = listOf(operation, error.javaClass.simpleName)
                if (details.isNotEmpty()) {
                    scope.setContexts("failure", details)
                }
            }
        }
    }

    private fun getInstalledVersionName(context: Context): String {
        return runCatching {
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    context.packageName,
                    PackageManager.PackageInfoFlags.of(0),
                )
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(context.packageName, 0)
            }
            info.versionName ?: "0.0.0"
        }.getOrDefault("0.0.0")
    }
}
