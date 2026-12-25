package com.moaymandev.hadithsearcher.notifications

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

object NotificationScheduler {
    private const val WORK_NAME = "hadithsearcher_notifications_poll"
    private const val POLL_INTERVAL_MINUTES = 30L
    private const val POLL_FLEX_MINUTES = 10L
    private const val BACKOFF_MINUTES = 5L
    const val SCHEDULE_VERSION = 2

    fun syncSchedule(
        context: Context,
        enabled: Boolean,
        updateExisting: Boolean = false,
    ) {
        val workManager = WorkManager.getInstance(context.applicationContext)
        if (!enabled) {
            workManager.cancelUniqueWork(WORK_NAME)
            return
        }
        val constraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            .setRequiresBatteryNotLow(true)
            .build()
        val request = PeriodicWorkRequestBuilder<NotificationWorker>(
            POLL_INTERVAL_MINUTES,
            TimeUnit.MINUTES,
            POLL_FLEX_MINUTES,
            TimeUnit.MINUTES,
        )
            .setConstraints(constraints)
            .setBackoffCriteria(
                BackoffPolicy.EXPONENTIAL,
                BACKOFF_MINUTES,
                TimeUnit.MINUTES,
            )
            .build()
        val policy = if (updateExisting) {
            ExistingPeriodicWorkPolicy.UPDATE
        } else {
            ExistingPeriodicWorkPolicy.KEEP
        }
        workManager.enqueueUniquePeriodicWork(
            WORK_NAME,
            policy,
            request,
        )
    }
}
