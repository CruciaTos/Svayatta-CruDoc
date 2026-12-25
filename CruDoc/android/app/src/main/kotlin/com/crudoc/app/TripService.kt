package com.crudoc.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * The live card of a drive to a home visit: time left, distance and arrival,
 * kept up to date while another app (Google Maps) is in front.
 *
 * It is a location foreground service because Android otherwise stops telling
 * an app where the phone is once it leaves the screen. It is only started
 * from the open trip screen, and ends on arrival, on a swipe, or with the
 * app. The words come from lib/core/services/trip_notice.dart.
 */
class TripService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_ARRIVED -> tell("arrived")
            ACTION_DISMISSED -> {
                tell("dismissed")
                stop(this)
            }
            else -> {
                val card = card
                if (card == null) {
                    stopSelf()
                } else {
                    try {
                        ServiceCompat.startForeground(
                            this,
                            NOTIFICATION_ID,
                            build(this, card),
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                            } else {
                                0
                            },
                        )
                        running = true
                    } catch (e: Exception) {
                        // Location was refused meanwhile, or the app is no
                        // longer in front: the trip goes on without a card.
                        stopSelf()
                    }
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    data class Card(
        val title: String,
        val text: String,
        val chip: String?,
        /** How much of the way is behind, 0 to 100; null when unknown. */
        val progress: Int?,
        val directions: String?,
    )

    companion object {
        private const val CHANNEL = "trip"
        private const val NOTIFICATION_ID = 7_400_101
        private const val ACTION_ARRIVED = "com.crudoc.app.trip.ARRIVED"
        private const val ACTION_DISMISSED = "com.crudoc.app.trip.DISMISSED"
        const val EXTRA_OPEN = "com.crudoc.app.trip.OPEN"

        private var running = false
        private var card: Card? = null

        /** Hears "arrived", "dismissed" and "open"; null with no app. */
        var listener: ((String) -> Unit)? = null

        fun tell(what: String) {
            listener?.invoke(what)
        }

        fun show(ctx: Context, next: Card) {
            card = next
            if (running) {
                ctx.getSystemService(NotificationManager::class.java)
                    .notify(NOTIFICATION_ID, build(ctx, next))
                return
            }
            try {
                ctx.startService(Intent(ctx, TripService::class.java))
            } catch (e: IllegalStateException) {
                // Not in front: Android allows no new card from here.
            }
        }

        fun stop(ctx: Context) {
            card = null
            running = false
            ctx.stopService(Intent(ctx, TripService::class.java))
        }

        private fun service(ctx: Context, action: String): PendingIntent =
            PendingIntent.getService(
                ctx,
                0,
                Intent(ctx, TripService::class.java).setAction(action),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )

        private fun build(ctx: Context, card: Card): Notification {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                // Silent: it changes every minute.
                ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Home visit trip", NotificationManager.IMPORTANCE_LOW)
                        .apply { setShowBadge(false) },
                )
            }
            val open = PendingIntent.getActivity(
                ctx,
                1,
                Intent(ctx, MainActivity::class.java)
                    .putExtra(EXTRA_OPEN, true)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val b = NotificationCompat.Builder(ctx, CHANNEL)
                .setSmallIcon(R.drawable.ic_trip)
                .setContentTitle(card.title)
                .setContentText(card.text)
                .setContentIntent(open)
                .setDeleteIntent(service(ctx, ACTION_DISMISSED))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setShowWhen(false)
                .setCategory(NotificationCompat.CATEGORY_NAVIGATION)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                // Android 16: a chip with the minutes left in the status bar.
                .setRequestPromotedOngoing(true)
                .addAction(0, "I've arrived", service(ctx, ACTION_ARRIVED))
            card.chip?.let { b.setShortCriticalText(it) }
            card.progress?.let {
                if (Build.VERSION.SDK_INT >= 36) {
                    b.setStyle(NotificationCompat.ProgressStyle().setProgress(it))
                } else {
                    b.setProgress(100, it, false)
                }
            }
            card.directions?.let {
                b.addAction(
                    0,
                    "Google Maps",
                    PendingIntent.getActivity(
                        ctx,
                        2,
                        Intent(Intent.ACTION_VIEW, Uri.parse(it))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                    ),
                )
            }
            return b.build()
        }
    }
}
