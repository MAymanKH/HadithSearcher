package com.moaymandev.hadithsearcher.notifications

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build

object NotificationChannels {
    fun ensureChannels(context: Context, language: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        val isArabic = language != "en"

        val channels = listOf(
            NotificationChannel(
                NotificationChannelType.HADITHS.id,
                if (isArabic) "الأحاديث" else "Hadiths",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                enableVibration(true)
            },
            NotificationChannel(
                NotificationChannelType.UPDATES.id,
                if (isArabic) "التحديثات" else "Updates",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                enableVibration(true)
            },
            NotificationChannel(
                NotificationChannelType.OTHERS.id,
                if (isArabic) "أخرى" else "Others",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                enableVibration(true)
            },
        )
        manager.createNotificationChannels(channels)
    }

    fun channelTitle(channel: NotificationChannelType, language: String): String {
        val isArabic = language != "en"
        return when (channel) {
            NotificationChannelType.HADITHS -> if (isArabic) "الأحاديث" else "Hadiths"
            NotificationChannelType.UPDATES -> if (isArabic) "التحديثات" else "Updates"
            NotificationChannelType.OTHERS -> if (isArabic) "أخرى" else "Others"
        }
    }
}
