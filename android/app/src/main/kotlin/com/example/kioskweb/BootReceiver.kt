package com.example.kioskweb

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/**
 * Brings the kiosk activity up after a full device boot. TV power cycles often do **not** reboot
 * Android (standby), so [KioskApplication] also handles [Intent.ACTION_SCREEN_ON].
 *
 * Google TV still shows the **default Home app** on power-on unless the user sets this app as Home;
 * this receiver runs after [Intent.ACTION_BOOT_COMPLETED] and retries so background restrictions
 * are less likely to block the activity.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (
            action != Intent.ACTION_BOOT_COMPLETED &&
            action != Intent.ACTION_SCREEN_ON &&
            action != Intent.ACTION_USER_PRESENT &&
            action != "android.intent.action.QUICKBOOT_POWERON"
        ) {
            return
        }
        val appContext = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        val bootWork = Runnable {
            startBootWakeService(appContext)
            tryStartMain(appContext)
            scheduleStart(appContext, REQUEST_CODE_RETRY_A, DELAY_MS_A)
            scheduleStart(appContext, REQUEST_CODE_RETRY_B, DELAY_MS_B)
            scheduleStart(appContext, REQUEST_CODE_RETRY_C, DELAY_MS_C)
            main.postDelayed({ tryStartMain(appContext) }, RETRY_POST_MS)
        }
        // goAsync (API 24+) keeps the broadcast alive until posted work is scheduled; FGS + delayed
        // activity starts improve odds on Android 10+ background-start rules.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val pendingResult = goAsync()
            main.post {
                try {
                    bootWork.run()
                } finally {
                    pendingResult.finish()
                }
            }
        } else {
            main.post(bootWork)
        }
    }

    /** Foreground-service path — often succeeds when direct activity start from the receiver fails. */
    private fun startBootWakeService(context: Context) {
        try {
            val intent = Intent(context, BootWakeService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        } catch (_: Exception) {
        }
    }

    private fun tryStartMain(context: Context) {
        try {
            context.startActivity(mainIntent(context))
        } catch (_: Exception) {
        }
    }

    private fun mainIntent(context: Context): Intent =
        Intent(context, MainActivity::class.java).apply {
            putExtra(MainActivity.EXTRA_FROM_BOOT, true)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                    Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED,
            )
        }

    private fun scheduleStart(context: Context, requestCode: Int, delayMs: Long) {
        val pi =
            PendingIntent.getActivity(
                context,
                requestCode,
                mainIntent(context),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val triggerAt = SystemClock.elapsedRealtime() + delayMs
        try {
            am.cancel(pi)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && am.canScheduleExactAlarms()) {
                    am.setExactAndAllowWhileIdle(
                        AlarmManager.ELAPSED_REALTIME_WAKEUP,
                        triggerAt,
                        pi,
                    )
                } else {
                    am.setAndAllowWhileIdle(
                        AlarmManager.ELAPSED_REALTIME_WAKEUP,
                        triggerAt,
                        pi,
                    )
                }
            } else {
                @Suppress("DEPRECATION")
                am.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
            }
        } catch (_: Exception) {
            tryStartMain(context)
        }
    }

    companion object {
        private const val DELAY_MS_A = 2500L
        private const val DELAY_MS_B = 8000L
        private const val DELAY_MS_C = 15000L
        private const val RETRY_POST_MS = 900L
        private const val REQUEST_CODE_RETRY_A = 77001
        private const val REQUEST_CODE_RETRY_B = 77002
        private const val REQUEST_CODE_RETRY_C = 77004
    }
}
