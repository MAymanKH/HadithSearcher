package com.moaymandev.hadithsearcher.notifications

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.time.Instant
import java.time.OffsetDateTime

enum class NotificationChannelType(val id: String, val summaryNotificationId: Int) {
    HADITHS("hadiths", 1),
    UPDATES("updates", 2),
    OTHERS("others", 3);

    val groupKey: String
        get() = "com.moaymandev.hadithsearcher.GROUP_$id"

    companion object {
        fun fromCategory(category: String): NotificationChannelType =
            when (category.trim().lowercase()) {
                "hadith" -> HADITHS
                "update" -> UPDATES
                else -> OTHERS
            }
    }
}

data class RemoteNotificationItem(
    val id: Int,
    val category: String,
    val title: String,
    val body: String,
    val publishedAtMs: Long,
    val expiresAtMs: Long?,
    val action: String,
    val url: String?,
    val minVersion: String?,
    val maxVersion: String?,
) {
    val channel: NotificationChannelType
        get() = NotificationChannelType.fromCategory(category)

    fun isPublished(nowMs: Long): Boolean = publishedAtMs <= nowMs

    fun isExpired(nowMs: Long): Boolean = expiresAtMs != null && nowMs >= expiresAtMs

    fun isApplicableToVersion(appVersion: String): Boolean {
        if (minVersion != null && compareSemanticVersions(appVersion, minVersion) < 0) {
            return false
        }
        if (maxVersion != null && compareSemanticVersions(appVersion, maxVersion) > 0) {
            return false
        }
        return true
    }

    fun isApplicable(appVersion: String, nowMs: Long): Boolean =
        isPublished(nowMs) && isApplicableToVersion(appVersion)
}

object NotificationFeedParser {
    fun parse(rawJson: String): List<RemoteNotificationItem> {
        val trimmed = rawJson.trim()
        val array = when {
            trimmed.startsWith("[") -> JSONArray(trimmed)
            trimmed.startsWith("{") -> JSONObject(trimmed).optJSONArray("notifications")
                ?: throw IllegalArgumentException("Missing notifications array")
            else -> throw IllegalArgumentException("Invalid notifications JSON")
        }

        val seenIds = HashSet<Int>()
        val result = ArrayList<RemoteNotificationItem>()
        for (index in 0 until array.length()) {
            val obj = array.optJSONObject(index) ?: continue
            val item = parseItem(obj) ?: continue
            if (seenIds.add(item.id)) {
                result.add(item)
            }
        }
        return result
    }

    private fun JSONObject.optNonNullString(key: String): String? {
        if (!has(key) || isNull(key)) return null
        return (opt(key) as? String)?.trim()?.takeIf { it.isNotEmpty() }
    }

    private fun parseItem(obj: JSONObject): RemoteNotificationItem? {
        val rawId = obj.opt("id") ?: return null
        val id = when (rawId) {
            is Int -> rawId
            is Long -> if (rawId in 1..Int.MAX_VALUE) rawId.toInt() else -1
            else -> -1
        }
        if (id <= 0) return null

        val category = obj.optNonNullString("category") ?: return null
        val title = obj.optNonNullString("title") ?: return null
        val body = obj.optNonNullString("body") ?: return null
        val publishedRaw = obj.optNonNullString("published_at") ?: return null

        val publishedAtMs = parseIsoTimestampMs(publishedRaw) ?: return null

        val expiresAtMs = if (!obj.has("expires_at") || obj.isNull("expires_at")) {
            null
        } else {
            val expiresRaw = obj.optNonNullString("expires_at") ?: return null
            parseIsoTimestampMs(expiresRaw) ?: return null
        }

        var action = when (obj.optNonNullString("action")?.lowercase()) {
            "search" -> "search"
            "update" -> "update"
            "url" -> "url"
            else -> "none"
        }

        val url = obj.optNonNullString("url")?.takeIf { candidate ->
            val uri = runCatching { URI(candidate) }.getOrNull()
            val scheme = uri?.scheme?.lowercase()
            (scheme == "https" || scheme == "http") && !uri.host.isNullOrBlank()
        }
        if (action == "url" && url == null) {
            action = "none"
        }

        val minVersion = obj.optNonNullString("min_version")
        val maxVersion = obj.optNonNullString("max_version")

        return RemoteNotificationItem(
            id = id,
            category = category,
            title = title,
            body = body,
            publishedAtMs = publishedAtMs,
            expiresAtMs = expiresAtMs,
            action = action,
            url = url,
            minVersion = minVersion,
            maxVersion = maxVersion,
        )
    }

    fun parseIsoTimestampMs(value: String): Long? =
        runCatching { OffsetDateTime.parse(value).toInstant().toEpochMilli() }
            .recoverCatching { Instant.parse(value).toEpochMilli() }
            .getOrNull()
}

fun compareSemanticVersions(a: String, b: String): Int {
    fun parts(v: String): List<Int> {
        val clean = v.substringBefore('+').substringBefore('-').trim()
        return clean.split('.').map { it.toIntOrNull() ?: 0 }
    }

    val left = parts(a)
    val right = parts(b)
    val length = maxOf(left.size, right.size)
    for (index in 0 until length) {
        val l = left.getOrElse(index) { 0 }
        val r = right.getOrElse(index) { 0 }
        if (l != r) return l.compareTo(r)
    }
    return 0
}
