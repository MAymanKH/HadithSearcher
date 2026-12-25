package com.moaymandev.hadithsearcher.notifications

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.work.Data
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager

class DebugNotificationSyncReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != ACTION_DEBUG_POLL) return
        val request = OneTimeWorkRequestBuilder<NotificationWorker>()
            .setInputData(
                Data.Builder()
                    .putBoolean(NotificationWorker.KEY_FORCE, true)
                    .build(),
            )
            .build()
        WorkManager.getInstance(context.applicationContext).enqueue(request)
    }

    companion object {
        const val ACTION_DEBUG_POLL = "com.moaymandev.hadithsearcher.DEBUG_POLL"
    }
}
