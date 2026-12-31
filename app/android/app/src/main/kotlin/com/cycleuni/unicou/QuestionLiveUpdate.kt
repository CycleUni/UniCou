package com.cycleuni.unicou

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle

/**
 * Lock-screen "question open" pilot (LOCK_SCREEN_QUESTION, lib/core/lock_screen): an ongoing notification that counts
 * down to the question's end. On Android 16+ it asks to be promoted to a Live Update (status-bar chip, top of the lock
 * screen); older versions show it as a plain ongoing notification. The app removes it when the student answers or
 * the question closes while the app runs; [QuestionLiveEndReceiver] removes it on the server's end push otherwise.
 */
object QuestionLiveUpdate {
    /** Same channel as course pushes (created at start-up by lib/core/notifications/android_channels.dart). */
    private const val CHANNEL_ID = "course_updates"
    private const val TAG = "question_live"
    private const val EXTRA_ACTIVITY_ID = "com.cycleuni.unicou.question_live.activity_id"

    /** Notification.EXTRA_REQUEST_PROMOTED_ONGOING. */
    private const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"

    /** Without a timer it still goes away by itself after this, should every end be lost. */
    private const val UNTIMED_CAP_MS = 3 * 3_600_000L

    /** Notification.Builder(context, channel) and setTimeoutAfter are API 26+. */
    val supported: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O

    /** Shows (or refreshes) the notification for one question. Returns false when notifications are off. */
    fun show(context: Context, args: Map<*, *>): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = context.getSystemService(NotificationManager::class.java) ?: return false
        if (!manager.areNotificationsEnabled()) return false
        val activityId = args["activity_id"] as? String ?: return false
        val title = args["title"] as? String ?: ""
        val courseTitle = args["course_title"] as? String ?: ""
        val endsAt = (args["ends_at"] as? Number)?.toLong()

        val open = context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
            PendingIntent.getActivity(
                context,
                activityId.hashCode(),
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(smallIcon(context))
            .setContentTitle(title.ifEmpty { courseTitle })
            .setContentText(courseTitle)
            .setCategory(Notification.CATEGORY_STATUS)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setAutoCancel(false)
            .setContentIntent(open)
            .addExtras(Bundle().apply { putString(EXTRA_ACTIVITY_ID, activityId) })
        // Shown while the student has the question open, so it must not sound or drop a banner over it. The framework's
        // Notification.Builder has no setSilent: this is what NotificationCompat's does (only the group's summary, which
        // is never posted, would alert).
        builder.setGroup(TAG).setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
        val now = System.currentTimeMillis()
        if (endsAt != null && endsAt > now) {
            builder.setWhen(endsAt).setShowWhen(true).setUsesChronometer(true).setChronometerCountDown(true)
            // Let the system drop it if the end push never arrives (offline, app killed and push off).
            builder.setTimeoutAfter(endsAt - now + 60_000)
        } else {
            builder.setShowWhen(false).setTimeoutAfter(UNTIMED_CAP_MS)
        }
        // The status-bar chip shows the countdown itself, so no setShortCriticalText (and no strings to translate).
        // The extra, as NotificationCompat does, not Builder.setRequestPromotedOngoing: that came with API 36.1, and SDK_INT is
        // 36 on 36.0 too, where calling it crashed the app. Older versions ignore the extra.
        builder.addExtras(Bundle().apply { putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true) })
        manager.notify(TAG, activityId.hashCode(), builder.build())
        return true
    }

    fun end(context: Context, activityId: String) {
        context.getSystemService(NotificationManager::class.java)?.cancel(TAG, activityId.hashCode())
    }

    /** Ends every one of ours except [keep] (leftovers of an earlier run of the app; all on sign-out). */
    fun endAllExcept(context: Context, keep: Collection<String>) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        for (n in manager.activeNotifications) {
            if (n.tag != TAG) continue
            val id = n.notification.extras.getString(EXTRA_ACTIVITY_ID)
            if (id == null || id !in keep) manager.cancel(TAG, n.id)
        }
    }

    /** The monochrome push icon once it exists (res/drawable/ic_stat_notification), else the launcher icon. */
    private fun smallIcon(context: Context): Int {
        val id = context.resources.getIdentifier("ic_stat_notification", "drawable", context.packageName)
        return if (id != 0) id else context.applicationInfo.icon
    }
}

/**
 * The server's end push (`data.type = activity_end`, api/src/services/notify/liveActivities.ts). FCM delivers every
 * message to all of the package's c2dm receivers, so this sits beside firebase_messaging's own receiver and works
 * while the app is not running; Dart never sees a data-only push without a handler, which is fine here.
 */
class QuestionLiveEndReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.getStringExtra("type") != "activity_end") return
        val activityId = intent.getStringExtra("activity_id") ?: return
        QuestionLiveUpdate.end(context, activityId)
    }
}
