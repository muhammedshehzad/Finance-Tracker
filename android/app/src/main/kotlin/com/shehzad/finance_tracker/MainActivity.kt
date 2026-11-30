package com.shehzad.finance_tracker

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Hosts Flutter and answers the payment capture and backup folder channels. */
class MainActivity : FlutterFragmentActivity() {

    private val backupFolder = BackupFolder(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance_tracker/backup_folder")
            .setMethodCallHandler(backupFolder::handle)
        val capture = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance_tracker/capture")
        // Tell an open app about a new capture straight away instead of on
        // its next resume.
        PaymentNotificationListener.onCaptured = { capture.invokeMethod("captured", null) }
        capture
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isEnabled" -> result.success(isListenerEnabled())
                    "openSettings" -> {
                        openListenerSettings()
                        result.success(null)
                    }
                    "drain" -> result.success(PaymentNotificationListener.drain(this))
                    "ack" -> {
                        PaymentNotificationListener.ack(this)
                        result.success(null)
                    }
                    "status" -> result.success(status())
                    "rebind" -> {
                        PaymentNotificationListener.requestRebind(this)
                        result.success(null)
                    }
                    "openBatterySettings" -> {
                        openBatterySettings()
                        result.success(null)
                    }
                    "openAppInfo" -> {
                        openAppInfo()
                        result.success(null)
                    }
                    "getPackages" -> result.success(
                        if (PaymentNotificationListener.packagesChosen(this))
                            PaymentNotificationListener.allowedPackages(this).toList()
                        else null
                    )
                    "setPackages" -> {
                        val list = call.argument<List<String>>("packages").orEmpty()
                        PaymentNotificationListener.setAllowedPackages(this, list.toSet())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        PaymentNotificationListener.onCaptured = null
        super.onDestroy()
    }

    @Deprecated("Activity results still arrive here for startActivityForResult")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!backupFolder.onActivityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    private val component get() = ComponentName(this, PaymentNotificationListener::class.java)

    private fun isListenerEnabled(): Boolean {
        val enabled = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: return false
        return enabled.split(":").any { ComponentName.unflattenFromString(it) == component }
    }

    private fun isBatteryUnrestricted(): Boolean =
        (getSystemService(POWER_SERVICE) as PowerManager).isIgnoringBatteryOptimizations(packageName)

    /** What the capture settings screen shows. Asks Android to bind the
     *  listener again when access is on but it is not bound. */
    private fun status(): Map<String, Any> {
        val enabled = isListenerEnabled()
        if (enabled && !PaymentNotificationListener.connected) PaymentNotificationListener.requestRebind(this)
        return mapOf(
            "enabled" to enabled,
            "connected" to PaymentNotificationListener.connected,
            "batteryUnrestricted" to isBatteryUnrestricted(),
            "connectedAt" to PaymentNotificationListener.connectedAt(this),
            "disconnectedAt" to PaymentNotificationListener.disconnectedAt(this),
        )
    }

    /** Asks to run without battery limits, so Android does not stop the
     *  listener. Falls back to the list of apps where the direct ask is
     *  missing. */
    private fun openBatterySettings() {
        try {
            startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
            )
        } catch (e: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            } catch (e2: Exception) {
                openAppInfo()
            }
        }
    }

    /** App info, where some phones keep Autostart and battery switches. */
    private fun openAppInfo() {
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
    }

    /** Opens this app's notification access switch, or the full list where
     *  the direct screen is missing. */
    private fun openListenerSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, component.flattenToString())
        } else {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
        }
        try {
            startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
        }
    }
}
