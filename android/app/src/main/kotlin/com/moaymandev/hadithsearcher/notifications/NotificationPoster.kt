package com.moaymandev.hadithsearcher.notifications

import android.Manifest
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.moaymandev.hadithsearcher.MainActivity
import com.moaymandev.hadithsearcher.R

object NotificationPoster {
    const val EXTRA_NOTIFICATION_ID = "com.moaymandev.hadithsearcher.EXTRA_NOTIFICATION_ID"
    const val EXTRA_NOTIFICATION_ACTION = "com.moaymandev.hadithsearcher.EXTRA_NOTIFICATION_ACTION"
    const val EXTRA_NOTIFICATION_BODY = "com.moaymandev.hadithsearcher.EXTRA_NOTIFICATION_BODY"
    const val EXTRA_NOTIFICATION_URL = "com.moaymandev.hadithsearcher.EXTRA_NOTIFICATION_URL"

    private const val NOTIFICATION_ID_OFFSET = 10_000

    fun hasNotificationPermission(context: Context): Boolean {
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    fun cancelNotification(context: Context, id: Int) {
        NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID_OFFSET + id)
    }

    fun postBatch(
        context: Context,
        items: List<RemoteNotificationItem>,
        language: String,
    ): List<Int> {
        if (items.isEmpty()) return emptyList()
        if (!hasNotificationPermission(context)) return emptyList()

        NotificationChannels.ensureChannels(context, language)
        val manager = NotificationManagerCompat.from(context)
        val systemManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        val isArabic = language != "en"
        val postedIds = ArrayList<Int>(items.size)

        val byChannel = items.groupBy { it.channel }
        for ((channel, channelItems) in byChannel) {
            val existing = activeChannelNotifications(systemManager, channel)
            val batchNotificationIds = channelItems.map { NOTIFICATION_ID_OFFSET + it.id }.toSet()
            val priorDistinct = existing.filter { it.notificationId !in batchNotificationIds }
            val shouldGroup = channelItems.size > 1 || priorDistinct.isNotEmpty()
            val postedChannelItems = ArrayList<RemoteNotificationItem>(channelItems.size)

            for (item in channelItems) {
                val notificationId = NOTIFICATION_ID_OFFSET + item.id
                val tapIntent = buildMainIntent(
                    context = context,
                    id = item.id,
                    action = item.action,
                    body = item.body,
                    url = item.url,
                )
                val tapPendingIntent = PendingIntent.getActivity(
                    context,
                    notificationId * 2,
                    tapIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )

                val builder = NotificationCompat.Builder(context, channel.id)
                    .setSmallIcon(R.drawable.ic_notification)
                    .setContentTitle(item.title)
                    .setContentText(item.body)
                    .setStyle(NotificationCompat.BigTextStyle().bigText(item.body))
                    .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                    .setDefaults(NotificationCompat.DEFAULT_ALL)
                    .setAutoCancel(true)
                    .setWhen(item.publishedAtMs)
                    .setShowWhen(true)
                    .setContentIntent(tapPendingIntent)
                    .setGroup(channel.groupKey)

                val actionLabel = when (item.action) {
                    "search" -> if (isArabic) "البحث عن الحديث" else "Search hadith"
                    "update" -> if (isArabic) "التحقق من التحديثات" else "Check for updates"
                    "url" -> if (item.url != null) {
                        if (isArabic) "فتح الرابط" else "Open link"
                    } else {
                        null
                    }
                    else -> null
                }
                if (actionLabel != null) {
                    val actionIntent = buildMainIntent(
                        context = context,
                        id = item.id,
                        action = item.action,
                        body = item.body,
                        url = item.url,
                    )
                    val actionPendingIntent = PendingIntent.getActivity(
                        context,
                        notificationId * 2 + 1,
                        actionIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    )
                    builder.addAction(0, actionLabel, actionPendingIntent)
                }

                if (shouldGroup) {
                    builder.setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY)
                }

                try {
                    manager.notify(notificationId, builder.build())
                    postedIds.add(item.id)
                    postedChannelItems.add(item)
                } catch (_: SecurityException) {
                    return postedIds
                }
            }

            if (shouldGroup && postedChannelItems.isNotEmpty()) {
                val totalCount = priorDistinct.size + postedChannelItems.size
                val channelLabel = NotificationChannels.channelTitle(channel, language)
                val summaryText = if (isArabic) {
                    when {
                        totalCount == 1 -> "إشعار واحد"
                        totalCount == 2 -> "إشعاران"
                        totalCount in 3..10 -> "$totalCount إشعارات"
                        else -> "$totalCount إشعارًا"
                    }
                } else {
                    if (totalCount == 1) "1 notification" else "$totalCount notifications"
                }
                val inboxStyle = NotificationCompat.InboxStyle()
                    .setBigContentTitle(channelLabel)
                    .setSummaryText(summaryText)
                val summaryLines = buildList {
                    priorDistinct.mapNotNullTo(this) { it.line }
                    postedChannelItems.mapTo(this) { "${it.title}: ${it.body}" }
                }
                for (line in summaryLines.takeLast(5)) {
                    inboxStyle.addLine(line)
                }
                val summaryIntent = buildMainIntent(
                    context = context,
                    id = null,
                    action = "none",
                    body = "",
                    url = null,
                )
                val summaryPendingIntent = PendingIntent.getActivity(
                    context,
                    channel.summaryNotificationId,
                    summaryIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                val summaryNotification = NotificationCompat.Builder(context, channel.id)
                    .setSmallIcon(R.drawable.ic_notification)
                    .setContentTitle(channelLabel)
                    .setContentText(summaryText)
                    .setStyle(inboxStyle)
                    .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                    .setDefaults(NotificationCompat.DEFAULT_ALL)
                    .setGroup(channel.groupKey)
                    .setGroupSummary(true)
                    .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY)
                    .setAutoCancel(true)
                    .setContentIntent(summaryPendingIntent)
                    .build()

                try {
                    manager.notify(channel.summaryNotificationId, summaryNotification)
                } catch (_: SecurityException) {
                    return postedIds
                }
            }
        }
        return postedIds
    }

    private data class ActiveNotificationSummary(
        val notificationId: Int,
        val line: String?,
    )

    private fun activeChannelNotifications(
        manager: NotificationManager?,
        channel: NotificationChannelType,
    ): List<ActiveNotificationSummary> {
        if (manager == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return emptyList()
        return runCatching {
            manager.activeNotifications
                .filter { active ->
                    active.id != channel.summaryNotificationId &&
                        active.notification.group == channel.groupKey
                }
                .sortedBy { it.postTime }
                .map { active ->
                    val extras = active.notification.extras
                    val title = extras?.getCharSequence(NotificationCompat.EXTRA_TITLE)
                        ?.toString()?.trim().orEmpty()
                    val text = extras?.getCharSequence(NotificationCompat.EXTRA_TEXT)
                        ?.toString()?.trim().orEmpty()
                    val line = when {
                        title.isNotEmpty() && text.isNotEmpty() -> "$title: $text"
                        title.isNotEmpty() -> title
                        text.isNotEmpty() -> text
                        else -> null
                    }
                    ActiveNotificationSummary(active.id, line)
                }
        }.getOrDefault(emptyList())
    }

    private fun buildMainIntent(
        context: Context,
        id: Int?,
        action: String,
        body: String,
        url: String?,
    ): Intent = Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        if (id != null) putExtra(EXTRA_NOTIFICATION_ID, id)
        putExtra(EXTRA_NOTIFICATION_ACTION, action)
        if (body.isNotEmpty()) putExtra(EXTRA_NOTIFICATION_BODY, body)
        if (!url.isNullOrEmpty()) putExtra(EXTRA_NOTIFICATION_URL, url)
    }
}
