// The app's own Android code. The rest of the Android project is generated
// in CI (`flutter create`); this file replaces the generated MainActivity.
package com.personalfinance.personal_finance

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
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
    private fun openStore(pkg: String): Boolean {
        val attempts = listOf(
            Intent(Intent.ACTION_VIEW, Uri.parse("bazaar://details?id=$pkg")).setPackage("com.farsitel.bazaar"),
            Intent(Intent.ACTION_VIEW, Uri.parse("https://cafebazaar.ir/app/$pkg")),
        )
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
