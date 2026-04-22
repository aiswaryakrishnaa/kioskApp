package com.example.kioskweb

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * Short foreground service so [MainActivity] can be started from boot after [BootReceiver].
 * Many devices (including Google TV) block background activity starts; a foreground service is a
 * common exemption path and uses [ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE] on API 34+.
 */
class BootWakeService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannel()
        val notification = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: Exception) {
            // If FGS cannot start (e.g. notification policy), still attempt activity from retries.
        }

        val main = Handler(Looper.getMainLooper())
        val launch = launchMainFromBoot()
        val tryShow = {
            try {
                startActivity(launch)
            } catch (_: Exception) {
            }
        }
        // Immediate + staggered retries while this process stays foreground-capable.
        main.post { tryShow() }
        main.postDelayed({ tryShow() }, 350)
        main.postDelayed({ tryShow() }, 1400)

        main.postDelayed(
            {
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                        stopForeground(STOP_FOREGROUND_REMOVE)
                    } else {
                        @Suppress("DEPRECATION")
                        stopForeground(true)
                    }
                } catch (_: Exception) {
                }
                stopSelf()
            },
            STOP_DELAY_MS,
        )
        return START_NOT_STICKY
    }

    private fun launchMainFromBoot(): Intent =
        Intent(this, MainActivity::class.java).apply {
            putExtra(MainActivity.EXTRA_FROM_BOOT, true)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                    Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED,
            )
        }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java) ?: return
            val ch =
                NotificationChannel(
                    CHANNEL_ID,
                    "Startup",
                    NotificationManager.IMPORTANCE_LOW,
                )
            nm.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(): Notification =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
                .setContentTitle(getString(R.string.boot_wake_notification_title))
                .setSmallIcon(R.mipmap.ic_launcher)
                .build()
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
                .setContentTitle(getString(R.string.boot_wake_notification_title))
                .setSmallIcon(R.mipmap.ic_launcher)
                .build()
        }

    companion object {
        private const val CHANNEL_ID = "kioskweb_boot"
        private const val NOTIFICATION_ID = 77003
        /** Keep FGS alive long enough for activity start exemptions; then tear down quietly. */
        private const val STOP_DELAY_MS = 4000L
    }
}
