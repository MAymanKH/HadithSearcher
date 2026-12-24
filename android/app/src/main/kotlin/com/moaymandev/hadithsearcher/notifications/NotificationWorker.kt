package com.moaymandev.hadithsearcher.notifications

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters

class NotificationWorker(
    appContext: Context,
    workerParams: WorkerParameters,
) : Worker(appContext, workerParams) {

    override fun doWork(): Result {
        val outcome = NotificationEngine.sync(
            context = applicationContext,
            isForeground = false,
            force = true,
            deliverNotifications = true,
        )
        return when (outcome) {
            SyncOutcome.RETRY -> if (runAttemptCount < MAX_RETRY_ATTEMPTS) {
                Result.retry()
            } else {
                Result.success()
            }
            SyncOutcome.SUCCESS, SyncOutcome.SKIPPED, SyncOutcome.FAILURE -> Result.success()
        }
    }

    companion object {
        private const val MAX_RETRY_ATTEMPTS = 3
    }
}
