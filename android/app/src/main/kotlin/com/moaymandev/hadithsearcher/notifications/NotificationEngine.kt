package com.moaymandev.hadithsearcher.notifications

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import java.io.IOException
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
        val previousVersion = store.lastAppVersion
        val appUpdated = previousVersion != null && previousVersion != currentVersion

        store.enabled = enabled
        store.language = language
        if (feedUrl.isNotBlank()) {
            store.feedUrl = feedUrl
        }
        if (resetBaseline || store.baselineTimestampMs == 0L || appUpdated) {
            store.baselineTimestampMs = nowMs
        }
        store.lastAppVersion = currentVersion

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
        val previousVersion = store.lastAppVersion
        if (previousVersion == null) {
            store.lastAppVersion = currentVersion
            if (store.baselineTimestampMs == 0L) {
                store.baselineTimestampMs = nowMs
            }
        } else if (previousVersion != currentVersion) {
            // Skip historical notifications after an app update.
            store.lastAppVersion = currentVersion
            store.baselineTimestampMs = maxOf(store.baselineTimestampMs, nowMs)
        }

        if (isForeground && !force) {
            val elapsed = nowMs - store.lastCheckTimestampMs
            if (elapsed in 0 until FOREGROUND_COOLDOWN_MS) {
                return SyncOutcome.SKIPPED
            }
        }

        val fetchResult = fetchFeed(store)
        val rawJson = when (fetchResult) {
            is FetchResult.Updated -> {
                store.writeCachedFeed(fetchResult.body)
                if (fetchResult.etag != null) store.etag = fetchResult.etag
                if (fetchResult.lastModified != null) store.lastModified = fetchResult.lastModified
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

        val items = runCatching { NotificationFeedParser.parse(rawJson) }.getOrNull()
            ?: return SyncOutcome.FAILURE

        val deliveredIds = store.getDeliveredIds()
        val baselineMs = store.baselineTimestampMs
        val eligible = items.filter { item ->
            !deliveredIds.contains(item.id) &&
                item.isApplicable(currentVersion, nowMs) &&
                !item.isExpired(nowMs) &&
                item.publishedAtMs > baselineMs
        }.sortedWith(compareBy<RemoteNotificationItem> { it.publishedAtMs }.thenBy { it.id })

        if (eligible.isNotEmpty()) {
            val posted = NotificationPoster.postBatch(appContext, eligible, store.language)
            if (posted) {
                store.addDeliveredIds(eligible.map { it.id })
            }
        }

        SyncOutcome.SUCCESS
    }

    fun getHistoryJson(context: Context, forceRefresh: Boolean): String? = synchronized(syncLock) {
        val appContext = context.applicationContext
        val store = NotificationStore(appContext)
        val cached = store.readCachedFeed()
        if (forceRefresh || cached.isNullOrBlank()) {
            val fetchResult = fetchFeed(store)
            when (fetchResult) {
                is FetchResult.Updated -> {
                    store.writeCachedFeed(fetchResult.body)
                    if (fetchResult.etag != null) store.etag = fetchResult.etag
                    if (fetchResult.lastModified != null) store.lastModified = fetchResult.lastModified
                    return fetchResult.body
                }
                FetchResult.NotModified -> return cached
                FetchResult.RetryableError, FetchResult.PermanentError -> return cached
            }
        }
        cached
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
                    val body = connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                    FetchResult.Updated(
                        body = body,
                        etag = connection.getHeaderField("ETag"),
                        lastModified = connection.getHeaderField("Last-Modified"),
                    )
                }
                code in 500..599 || code == 429 -> FetchResult.RetryableError
                else -> FetchResult.PermanentError
            }
        } catch (_: IOException) {
            FetchResult.RetryableError
        } catch (_: Exception) {
            FetchResult.PermanentError
        } finally {
            connection?.disconnect()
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
