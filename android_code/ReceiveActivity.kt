package com.personalfinance.personal_finance

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream

/**
 * Takes a backup handed over from another app - the trial version's "move
 * the data to the full version", or a backup file shared or opened from a
 * messenger or a file manager - keeps it for the app and opens the app,
 * which asks before restoring it. Shows nothing itself. (Not in the trial
 * version, which hands its data over instead.)
 */
class ReceiveActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            val text = read(intent)
            if (!text.isNullOrBlank()) {
                File(filesDir, FILE_NAME).writeText(text, Charsets.UTF_8)
                // The app in its own task: the running one gets onNewIntent,
                // otherwise it starts (and takes the backup on its start).
                startActivity(
                    Intent(this, MainActivity::class.java)
                        .setAction(MainActivity.ACTION_INCOMING)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                )
            }
        } catch (e: Exception) {
            // Nothing readable: nothing to do.
        }
        finish()
    }

    private fun read(intent: Intent?): String? {
        if (intent == null) return null
        val uri: Uri? = when (intent.action) {
            Intent.ACTION_SEND -> stream(intent)
            Intent.ACTION_VIEW -> intent.data
            else -> null
        }
        if (uri != null) {
            val bytes = contentResolver.openInputStream(uri)?.use { readLimited(it) } ?: return null
            return String(bytes, Charsets.UTF_8)
        }
        return if (intent.action == Intent.ACTION_SEND) intent.getStringExtra(Intent.EXTRA_TEXT) else null
    }

    @Suppress("DEPRECATION")
    private fun stream(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        }

    /** The whole stream, unless it is far bigger than any backup. */
    private fun readLimited(input: InputStream): ByteArray? {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        var total = 0
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            total += n
            if (total > MAX_BYTES) return null
            out.write(buffer, 0, n)
        }
        return out.toByteArray()
    }

    companion object {
        const val FILE_NAME = "incoming_backup.json"
        private const val MAX_BYTES = 64 * 1024 * 1024
    }
}
