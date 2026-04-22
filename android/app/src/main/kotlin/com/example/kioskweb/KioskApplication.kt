package com.example.kioskweb

import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build

/**
 * Keeps a [BroadcastReceiver] for [Intent.ACTION_SCREEN_ON] for the app process lifetime.
 * When the TV/display wakes from standby (without a full Android reboot), [BootReceiver] does not
 * run; bringing [MainActivity] back here restores kiosk after sleep.
 */
class KioskApplication : Application() {
    private val screenOnReceiver =
        object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent?) {
                if (intent?.action != Intent.ACTION_SCREEN_ON) return
                val prefs = context.getSharedPreferences(KioskNativePrefs.NAME, MODE_PRIVATE)
                if (!prefs.getBoolean(KioskNativePrefs.KEY_ACTIVE, false)) return
                val launch =
                    Intent(context, MainActivity::class.java).apply {
                        addFlags(
                            Intent.FLAG_ACTIVITY_NEW_TASK or
                                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                                Intent.FLAG_ACTIVITY_SINGLE_TOP,
                        )
                    }
                try {
                    context.startActivity(launch)
                } catch (_: Exception) {
                }
            }
        }

    override fun onCreate() {
        super.onCreate()
        val filter = IntentFilter(Intent.ACTION_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screenOnReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(screenOnReceiver, filter)
        }
    }
}
