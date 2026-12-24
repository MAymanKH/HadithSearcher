package com.moaymandev.hadithsearcher.notifications

import org.json.JSONArray
import org.json.JSONObject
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

    private fun parseItem(obj: JSONObject): RemoteNotificationItem? {
        val id = obj.optInt("id", -1)
        if (id <= 0) return null

        val category = obj.optString("category", "").trim()
        val title = obj.optString("title", "").trim()
        val body = obj.optString("body", "").trim()
        val publishedRaw = obj.optString("published_at", "").trim()
        if (category.isEmpty() || title.isEmpty() || body.isEmpty() || publishedRaw.isEmpty()) {
            return null
        }

        val publishedAtMs = parseIsoTimestampMs(publishedRaw) ?: return null

        val expiresAtMs = if (obj.isNull("expires_at") || !obj.has("expires_at")) {
            null
        } else {
            val expiresRaw = obj.optString("expires_at", "").trim()
            if (expiresRaw.isEmpty()) return null
            parseIsoTimestampMs(expiresRaw) ?: return null
        }

        var action = when (obj.optString("action", "none").trim().lowercase()) {
            "search" -> "search"
            "update" -> "update"
            "url" -> "url"
            else -> "none"
        }

        val url = obj.optString("url", "").trim().takeIf { candidate ->
            candidate.startsWith("https://", ignoreCase = true) ||
                candidate.startsWith("http://", ignoreCase = true)
        }
        if (action == "url" && url == null) {
            action = "none"
        }

        val minVersion = obj.optString("min_version", "").trim().takeIf { it.isNotEmpty() }
        val maxVersion = obj.optString("max_version", "").trim().takeIf { it.isNotEmpty() }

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
