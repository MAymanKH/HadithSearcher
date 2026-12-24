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

    fun postBatch(
        context: Context,
        items: List<RemoteNotificationItem>,
        language: String,
    ): Boolean {
        if (items.isEmpty()) return false
        if (!hasNotificationPermission(context)) return false

        NotificationChannels.ensureChannels(context, language)
        val manager = NotificationManagerCompat.from(context)
        val systemManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        val isArabic = language != "en"
        val searchActionLabel = if (isArabic) "البحث عن الحديث" else "Search hadith"

        val byChannel = items.groupBy { it.channel }
        for ((channel, channelItems) in byChannel) {
            val activeCount = activeChannelNotificationCount(systemManager, channel)
            val shouldGroup = channelItems.size > 1 || activeCount > 0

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

                if (item.action == "search") {
                    val searchIntent = buildMainIntent(
                        context = context,
                        id = item.id,
                        action = "search",
                        body = item.body,
                        url = null,
                    )
                    val searchPendingIntent = PendingIntent.getActivity(
                        context,
                        notificationId * 2 + 1,
                        searchIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    )
                    builder.addAction(0, searchActionLabel, searchPendingIntent)
                }

                if (shouldGroup) {
                    builder
                        .setGroup(channel.groupKey)
                        .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY)
                }

                try {
                    manager.notify(notificationId, builder.build())
                } catch (_: SecurityException) {
                    return false
                }
            }

            if (shouldGroup) {
                val totalCount = activeCount + channelItems.size
                val channelLabel = NotificationChannels.channelTitle(channel, language)
                val summaryText = if (isArabic) {
                    "$totalCount إشعارات"
                } else {
                    "$totalCount notifications"
                }
                val inboxStyle = NotificationCompat.InboxStyle()
                    .setBigContentTitle(channelLabel)
                    .setSummaryText(summaryText)
                for (item in channelItems.takeLast(5)) {
                    inboxStyle.addLine("${item.title}: ${item.body}")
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
                    return false
                }
            }
        }
        return true
    }

    private fun activeChannelNotificationCount(
        manager: NotificationManager?,
        channel: NotificationChannelType,
    ): Int {
        if (manager == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return 0
        return runCatching {
            manager.activeNotifications.count { active ->
                active.id != channel.summaryNotificationId &&
                    active.notification.group == channel.groupKey
            }
        }.getOrDefault(0)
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
