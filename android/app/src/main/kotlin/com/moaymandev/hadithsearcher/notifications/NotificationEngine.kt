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
            store.etag = null
            store.lastModified = null
        }
        syncVersionAndBaseline(store, currentVersion, nowMs, resetBaseline)

        NotificationChannels.ensureChannels(appContext, store.language)
        NotificationScheduler.syncSchedule(appContext, enabled)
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
            return SyncOutcome.SKIPPED
        }

        val nowMs = System.currentTimeMillis()
        val currentVersion = getInstalledVersionName(appContext)
        syncVersionAndBaseline(store, currentVersion, nowMs, resetBaseline = false)

        if (isForeground && !force) {
            val elapsed = nowMs - store.lastCheckTimestampMs
            if (elapsed in 0 until FOREGROUND_COOLDOWN_MS) {
                return SyncOutcome.SKIPPED
            }
        }

        val fetchResult = fetchFeed(store)
        val rawJson = when (fetchResult) {
            is FetchResult.Updated -> {
                saveFetchedFeed(store, fetchResult)
                store.lastCheckTimestampMs = nowMs
                fetchResult.body
            }
            FetchResult.NotModified -> {
                store.lastCheckTimestampMs = nowMs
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

        if (eligible.isNotEmpty()) {
            val postedIds = NotificationPoster.postBatch(appContext, eligible, store.language)
            if (postedIds.isNotEmpty()) {
                store.addDeliveredIds(postedIds)
            }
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
        }
        store.lastAppVersion = currentVersion
    }

    private fun saveFetchedFeed(store: NotificationStore, result: FetchResult.Updated) {
        if (store.writeCachedFeed(result.body)) {
            store.etag = result.etag
            store.lastModified = result.lastModified
        }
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
                if (store.readCachedFeed() != null) {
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
