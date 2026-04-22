package com.example.kioskweb

import android.app.role.RoleManager
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val kioskChannel = "kioskweb/kiosk"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Helps kiosk launches right after boot / from screen-on when the device is still "locked".
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
        if (savedInstanceState == null) {
            window.decorView.post {
                // After reboot, opening the Home role / settings sheet immediately often hides the
                // kiosk and looks like "the app never started"; boot path sets [EXTRA_FROM_BOOT].
                if (!intent.getBooleanExtra(EXTRA_FROM_BOOT, false)) {
                    promptSetAsDefaultHomeIfNeeded()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
    }

    /**
     * Android does not allow apps to silently become the Home launcher. We open the system
     * Home role dialog when the OS exposes it ([RoleManager.ROLE_HOME]), else Home / default-apps
     * settings. **Google TV often has no launcher item in Settings**, so the role dialog (when
     * available) is the main path; see also [tryOpenSystemHomePicker].
     */
    private fun promptSetAsDefaultHomeIfNeeded() {
        if (isThisAppDefaultHome()) return
        tryOpenSystemHomePicker()
    }

    /** Same flows as [promptSetAsDefaultHomeIfNeeded], callable from Flutter (e.g. TV has no menu). */
    private fun requestDefaultHomeFromChannel(): Boolean {
        if (isThisAppDefaultHome()) return false
        tryOpenSystemHomePicker()
        return true
    }

    private fun tryOpenSystemHomePicker() {
        try {
            // ROLE_HOME exists from API 29; many devices only report availability from API 33+.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val rm = getSystemService(RoleManager::class.java) ?: return
                if (rm.isRoleAvailable(RoleManager.ROLE_HOME) && !rm.isRoleHeld(RoleManager.ROLE_HOME)) {
                    startActivity(rm.createRequestRoleIntent(RoleManager.ROLE_HOME))
                    return
                }
            }
        } catch (_: Exception) {
        }
        try {
            startActivity(
                Intent(Settings.ACTION_HOME_SETTINGS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
            )
        } catch (_: Exception) {
            try {
                startActivity(
                    Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    },
                )
            } catch (_: Exception) {
            }
        }
    }

    private fun isThisAppDefaultHome(): Boolean {
        val homeIntent =
            Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
            }
        val resolved =
            packageManager.resolveActivity(
                homeIntent,
                PackageManager.MATCH_DEFAULT_ONLY,
            ) ?: return false
        return resolved.activityInfo.packageName == packageName
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, kioskChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                "startLockTask" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                        try {
                            startLockTask()
                        } catch (_: Exception) {
                            // Screen pinning / lock task may be restricted on the device.
                        }
                    }
                    result.success(null)
                }
                "stopLockTask" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                        try {
                            stopLockTask()
                        } catch (_: Exception) {
                        }
                    }
                    result.success(null)
                }
                "setKioskActive" -> {
                    val active = call.arguments as? Boolean ?: false
                    getSharedPreferences(KioskNativePrefs.NAME, MODE_PRIVATE)
                        .edit()
                        .putBoolean(KioskNativePrefs.KEY_ACTIVE, active)
                        .apply()
                    result.success(null)
                }
                "requestDefaultHome" -> {
                    val opened = requestDefaultHomeFromChannel()
                    result.success(opened)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        val prefs = getSharedPreferences(KioskNativePrefs.NAME, MODE_PRIVATE)
        if (!prefs.getBoolean(KioskNativePrefs.KEY_ACTIVE, false)) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.LOLLIPOP) return
        try {
            startLockTask()
        } catch (_: Exception) {
        }
    }

    companion object {
        /** Set by [BootReceiver] / [BootWakeService] / boot alarms so first-run Home setup is deferred. */
        const val EXTRA_FROM_BOOT = "kioskweb_from_boot"
    }
}
