package com.moaymandev.hadithsearcher.notifications

import android.content.Context
import java.io.File

class NotificationStore(context: Context) {
    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val cacheFile = File(appContext.filesDir, CACHE_FILE_NAME)

    var enabled: Boolean
        get() = prefs.getBoolean(KEY_ENABLED, false)
        set(value) {
            prefs.edit().putBoolean(KEY_ENABLED, value).apply()
        }

    var language: String
        get() = prefs.getString(KEY_LANGUAGE, "ar") ?: "ar"
        set(value) {
            val normalized = if (value == "en") "en" else "ar"
            prefs.edit().putString(KEY_LANGUAGE, normalized).apply()
        }

    var feedUrl: String
        get() = prefs.getString(KEY_FEED_URL, DEFAULT_FEED_URL) ?: DEFAULT_FEED_URL
        set(value) {
            if (value.isNotBlank()) {
                prefs.edit().putString(KEY_FEED_URL, value).apply()
            }
        }

    var baselineTimestampMs: Long
        get() = prefs.getLong(KEY_BASELINE_MS, 0L)
        set(value) {
            prefs.edit().putLong(KEY_BASELINE_MS, value).apply()
        }

    var lastCheckTimestampMs: Long
        get() = prefs.getLong(KEY_LAST_CHECK_MS, 0L)
        set(value) {
            prefs.edit().putLong(KEY_LAST_CHECK_MS, value).apply()
        }

    var lastAppVersion: String?
        get() = prefs.getString(KEY_LAST_APP_VERSION, null)
        set(value) {
            prefs.edit().putString(KEY_LAST_APP_VERSION, value).apply()
        }

    val etag: String?
        get() = prefs.getString(KEY_ETAG, null)

    val lastModified: String?
        get() = prefs.getString(KEY_LAST_MODIFIED, null)

    var scheduleVersion: Int
        get() = prefs.getInt(KEY_SCHEDULE_VERSION, 0)
        set(value) {
            prefs.edit().putInt(KEY_SCHEDULE_VERSION, value).apply()
        }

    val cacheEvaluated: Boolean
        get() = prefs.getBoolean(KEY_CACHE_EVALUATED, false)

    val nextPendingPublishMs: Long
        get() = prefs.getLong(KEY_NEXT_PENDING_PUBLISH_MS, 0L)

    fun saveFeedMetadata(etag: String?, lastModified: String?) {
        prefs.edit()
            .putString(KEY_ETAG, etag)
            .putString(KEY_LAST_MODIFIED, lastModified)
            .putBoolean(KEY_CACHE_EVALUATED, false)
            .putLong(KEY_NEXT_PENDING_PUBLISH_MS, 0L)
            .apply()
    }

    fun clearFeedMetadata() {
        saveFeedMetadata(etag = null, lastModified = null)
    }

    fun markCacheEvaluated(evaluated: Boolean, nextPendingPublishMs: Long = 0L) {
        prefs.edit()
            .putBoolean(KEY_CACHE_EVALUATED, evaluated)
            .putLong(KEY_NEXT_PENDING_PUBLISH_MS, if (evaluated) nextPendingPublishMs else 0L)
            .apply()
    }

    fun hasCachedFeed(): Boolean = cacheFile.exists() && cacheFile.length() > 0L

    fun getDeliveredIds(): Set<Int> {
        val raw = prefs.getStringSet(KEY_DELIVERED_IDS, emptySet()) ?: emptySet()
        return raw.mapNotNull { it.toIntOrNull() }.toSet()
    }

    fun addDeliveredIds(ids: Collection<Int>) {
        if (ids.isEmpty()) return
        val updated = HashSet(prefs.getStringSet(KEY_DELIVERED_IDS, emptySet()) ?: emptySet())
        for (id in ids) {
            updated.add(id.toString())
        }
        prefs.edit().putStringSet(KEY_DELIVERED_IDS, updated).commit()
    }

    fun readCachedFeed(): String? {
        return runCatching {
            if (cacheFile.exists()) cacheFile.readText(Charsets.UTF_8) else null
        }.getOrNull()
    }

    fun writeCachedFeed(rawJson: String): Boolean {
        val tmp = File(appContext.filesDir, "$CACHE_FILE_NAME.${System.nanoTime()}.tmp")
        return try {
            tmp.writeText(rawJson, Charsets.UTF_8)
            if (!tmp.renameTo(cacheFile)) {
                cacheFile.writeText(rawJson, Charsets.UTF_8)
                tmp.delete()
            }
            true
        } catch (_: Exception) {
            tmp.delete()
            false
        }
    }

    companion object {
        const val DEFAULT_FEED_URL = "https://hadith-searcher-notifications.pages.dev/notifications.json"
        private const val PREFS_NAME = "hadithsearcher_notifications"
        private const val CACHE_FILE_NAME = "notifications_cache.json"
        private const val KEY_ENABLED = "enabled"
        private const val KEY_LANGUAGE = "language"
        private const val KEY_FEED_URL = "feed_url"
        private const val KEY_BASELINE_MS = "baseline_timestamp_ms"
        private const val KEY_LAST_CHECK_MS = "last_check_timestamp_ms"
        private const val KEY_LAST_APP_VERSION = "last_app_version"
        private const val KEY_ETAG = "etag"
        private const val KEY_LAST_MODIFIED = "last_modified"
        private const val KEY_DELIVERED_IDS = "delivered_ids"
        private const val KEY_SCHEDULE_VERSION = "schedule_version"
        private const val KEY_CACHE_EVALUATED = "cache_evaluated"
        private const val KEY_NEXT_PENDING_PUBLISH_MS = "next_pending_publish_ms"
    }
}
