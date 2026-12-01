// The app's own Android code. The rest of the Android project is generated
// in CI (`flutter create`); this file replaces the generated MainActivity.
package com.personalfinance.personal_finance

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// A FragmentActivity: local_auth (the app lock) needs one.
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "openStore" -> result.success(openStore(call.argument<String>("package") ?: packageName))
                "takeIncoming" -> result.success(takeIncoming())
                "batteryRestricted" -> result.success(batteryRestricted())
                "liftBatteryRestriction" -> result.success(liftBatteryRestriction())
                "openAppSettings" -> result.success(openAppSettings())
                "manufacturer" -> result.success(Build.MANUFACTURER ?: "")
                else -> result.notImplemented()
            }
        }
        channel = ch
    }

    // A backup handed over while the app is running (see ReceiveActivity).
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == ACTION_INCOMING) channel?.invokeMethod("incoming", null)
    }

    /** The backup ReceiveActivity kept for the app, once. */
    private fun takeIncoming(): String? {
        val file = File(filesDir, ReceiveActivity.FILE_NAME)
        if (!file.exists()) return null
        return try {
            file.readText(Charsets.UTF_8)
        } catch (e: Exception) {
            null
        } finally {
            file.delete()
        }
    }

    /** The app's page in the Bazaar app, or else on Bazaar's website. */
    private fun openStore(pkg: String): Boolean = startFirst(
        listOf(
            Intent(Intent.ACTION_VIEW, Uri.parse("bazaar://details?id=$pkg")).setPackage("com.farsitel.bazaar"),
            Intent(Intent.ACTION_VIEW, Uri.parse("https://cafebazaar.ir/app/$pkg")),
        )
    )

    /**
     * Whether Android holds the app back in the background to save battery:
     * its reminders may then come late, or only once it is opened.
     */
    private fun batteryRestricted(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        val power = getSystemService(POWER_SERVICE) as PowerManager
        return !power.isIgnoringBatteryOptimizations(packageName)
    }

    /** Asks Android to let the app run in the background (or opens the list where it can be allowed). */
    @SuppressLint("BatteryLife")
    private fun liftBatteryRestriction(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        return startFirst(
            listOf(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")),
                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
            )
        )
    }

    /** The app's page in Android's settings (notifications, battery, autostart...). */
    private fun openAppSettings(): Boolean =
        startFirst(listOf(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))))

    /** Starts the first of [attempts] that this phone has. */
    private fun startFirst(attempts: List<Intent>): Boolean {
        for (intent in attempts) {
            try {
                startActivity(intent)
                return true
            } catch (e: ActivityNotFoundException) {
                // the next one
            } catch (e: SecurityException) {
                // the next one
            }
        }
        return false
    }

    companion object {
        const val CHANNEL = "personal_finance/app"
        const val ACTION_INCOMING = "com.personalfinance.personal_finance.INCOMING"
    }
}
