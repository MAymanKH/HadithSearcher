package com.moaymandev.hadithsearcher.notifications

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters

class NotificationWorker(
    appContext: Context,
    workerParams: WorkerParameters,
) : Worker(appContext, workerParams) {

    override fun doWork(): Result {
        val force = inputData.getBoolean(KEY_FORCE, false)
        val outcome = NotificationEngine.sync(
            context = applicationContext,
            isForeground = false,
            force = force,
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
        const val KEY_FORCE = "force"
        private const val MAX_RETRY_ATTEMPTS = 1
    }
}
