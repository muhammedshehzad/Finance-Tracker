package com.shehzad.finance_tracker

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Parcelable
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import org.json.JSONObject
import java.io.File

/**
 * Keeps payment notifications from the apps the user allowed (UPI apps, and
 * bank SMS if switched on) until the Flutter side has stored them.
 *
 * Nothing else is stored: a notification must come from an allowed app and
 * mention an amount, and an OTP message is dropped here, before it is ever
 * written to disk. Parsing and the user's confirmation happen in Dart.
 *
 * Captures wait in [FILE] until Dart drains them, then in [INFLIGHT] until
 * Dart confirms they are in the database, so a crash or a failed insert
 * never loses one.
 */
class PaymentNotificationListener : NotificationListenerService() {

    override fun onListenerConnected() {
        instance = this
        prefs(this).edit().putLong(KEY_CONNECTED_AT, System.currentTimeMillis()).apply()
        // Payments that arrived while Android had the listener unbound are
        // often still in the shade.
        rescanActive()
    }

    override fun onListenerDisconnected() {
        if (instance === this) instance = null
        prefs(this).edit().putLong(KEY_DISCONNECTED_AT, System.currentTimeMillis()).apply()
        // Android unbinds listeners to save memory or after the app is
        // stopped. Ask to be bound again rather than wait for the user to
        // open the app.
        Companion.requestRebind(this)
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    /** Never throws: one odd notification must not stop the listener. */
    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (keep(this, sbn)) notifyCaptured()
    }

    /** Keeps [sbn] when it comes from an allowed app and looks like a
     *  payment, and returns whether anything was kept. Never throws. */
    private fun keep(context: Context, sbn: StatusBarNotification): Boolean {
        try {
            if (!allowedPackages(context).contains(sbn.packageName)) return false
            val n = sbn.notification ?: return false
            if ((n.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return false
            var kept = false
            for (c in candidates(sbn, n)) {
                val all = "${c.title} ${c.text}"
                if (!AMOUNT.containsMatchIn(all)) continue
                if (isOtp(all)) continue
                val json = JSONObject()
                    .put("key", c.key)
                    .put("package", sbn.packageName)
                    .put("title", c.title)
                    .put("text", c.text)
                    .put("postedAt", c.postedAt)
                append(context, json.toString())
                kept = true
            }
            return kept
        } catch (e: Exception) {
            Log.w(TAG, "Skipped a notification", e)
            return false
        }
    }

    private class Candidate(val key: String, val title: String, val text: String, val postedAt: Long)

    /**
     * The messages one notification carries. SMS apps show a conversation
     * (MessagingStyle), where the plain text can be just the newest message
     * or "2 new messages", so each message is read on its own. Stacked
     * notifications (InboxStyle) give one line per message. Everything else
     * is the big text, the text, or the ticker.
     *
     * Keys stay the same when Android or the app posts the same message
     * again, so it is stored once. A plain notification posted again with
     * the same text gets a new key; Dart treats it as a repost when it
     * comes within a couple of minutes.
     */
    private fun candidates(sbn: StatusBarNotification, n: Notification): List<Candidate> {
        val extras = n.extras ?: Bundle()
        val title = (extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)
            ?: extras.getCharSequence(Notification.EXTRA_TITLE))?.toString().orEmpty()

        @Suppress("DEPRECATION")
        val messages: Array<Parcelable>? = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        val fromMessages = messages.orEmpty().mapNotNull { p ->
            val b = p as? Bundle ?: return@mapNotNull null
            val text = b.getCharSequence("text")?.toString()?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val time = b.getLong("time").takeIf { it > 0 } ?: sbn.postTime
            val sender = b.getCharSequence("sender")?.toString()?.takeIf { it.isNotBlank() }
            val t = if (title.isNotBlank()) title else sender.orEmpty()
            Candidate("m|${sbn.packageName}|${t.hashCode()}|$time|${text.hashCode()}", t, text, time)
        }
        if (fromMessages.isNotEmpty()) return fromMessages

        val lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
            ?.map { it.toString() }?.filter { it.isNotBlank() }.orEmpty()
        if (lines.isNotEmpty()) {
            return lines.map { line ->
                Candidate("l|${sbn.key}|${line.hashCode()}", title, line, sbn.postTime)
            }
        }

        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT)
            ?: n.tickerText)?.toString().orEmpty()
        if (title.isBlank() && text.isBlank()) return emptyList()
        return listOf(Candidate("n|${sbn.key}|${sbn.postTime}|${"$title $text".hashCode()}", title, text, sbn.postTime))
    }

    companion object {
        private const val TAG = "PaymentCapture"
        private const val PREFS = "payment_capture"
        private const val KEY_PACKAGES = "packages"
        private const val KEY_CONNECTED_AT = "connected_at"
        private const val KEY_DISCONNECTED_AT = "disconnected_at"
        private const val FILE = "captured_notifications.jsonl"
        private const val INFLIGHT = "captured_notifications.inflight.jsonl"
        private const val MAX_LINES = 500
        private val lock = Any()

        private val AMOUNT = Regex("(₹|rs\\.?|inr)\\s*[0-9]|(debited|credited)\\s+(by|with|for)\\s+[0-9]", RegexOption.IGNORE_CASE)

        /** Words that only mean an OTP is involved. Banks put "never share
         *  your OTP" under real debits, so these alone drop nothing. */
        private val OTP_WORDS = Regex("\\botp\\b|one[- ]time password|verification code|passcode", RegexOption.IGNORE_CASE)

        /** The code itself: "482913 is your OTP", "OTP is 482913". */
        private val OTP_CODE = Regex(
            "\\b[0-9]{4,8}\\s+is\\s+(your|the)\\b|\\b(otp|code|password)\\s*(is|:)\\s*[0-9]{4,8}\\b",
            RegexOption.IGNORE_CASE,
        )

        /** Wording of a payment that already happened. */
        private val DONE = Regex(
            "\\b(debited|credited|paid|sent|received|spent|withdrawn|deducted|deposited|refunded|transferred)\\b|\\b(dr|cr)\\b",
            RegexOption.IGNORE_CASE,
        )

        /** Same rule as the Dart parser: an OTP message carries a code, or
         *  talks about a payment that has not happened yet. */
        fun isOtp(s: String): Boolean =
            OTP_WORDS.containsMatchIn(s) && (OTP_CODE.containsMatchIn(s) || !DONE.containsMatchIn(s))

        /** Google Pay, PhonePe, Paytm and BHIM, used until the user picks. */
        val DEFAULT_PACKAGES = setOf(
            "com.google.android.apps.nbu.paisa.user",
            "com.phonepe.app",
            "net.one97.paytm",
            "in.org.npci.upiapp",
        )

        private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        /** Packages the listener reads from. */
        fun allowedPackages(context: Context): Set<String> =
            prefs(context).getStringSet(KEY_PACKAGES, null) ?: DEFAULT_PACKAGES

        /** Whether the user has saved a choice yet. */
        fun packagesChosen(context: Context): Boolean = prefs(context).contains(KEY_PACKAGES)

        /** Saves the user's choice from the capture settings screen. */
        fun setAllowedPackages(context: Context, packages: Set<String>) {
            prefs(context).edit().putStringSet(KEY_PACKAGES, packages).apply()
            // Pick up a payment from a newly allowed app that is still in
            // the shade.
            rescanActive()
        }

        /** Appends one JSON line, keeping only the newest [MAX_LINES]. */
        private fun append(context: Context, line: String): Unit = synchronized(lock) {
            val file = File(context.filesDir, FILE)
            file.appendText(line + "\n")
            val lines = file.readLines()
            if (lines.size > MAX_LINES) file.writeText(lines.takeLast(MAX_LINES).joinToString("\n", postfix = "\n"))
        }

        /** The running listener, while Android has it connected. */
        @Volatile
        private var instance: PaymentNotificationListener? = null

        /** Whether Android has the listener bound right now. */
        val connected: Boolean get() = instance != null

        /** When Android last bound and unbound the listener, or 0. */
        fun connectedAt(context: Context): Long = prefs(context).getLong(KEY_CONNECTED_AT, 0)
        fun disconnectedAt(context: Context): Long = prefs(context).getLong(KEY_DISCONNECTED_AT, 0)

        /** Asks Android to bind the listener again. Does nothing when
         *  notification access is off. */
        fun requestRebind(context: Context) {
            try {
                NotificationListenerService.requestRebind(
                    ComponentName(context, PaymentNotificationListener::class.java)
                )
            } catch (e: Exception) {
                Log.w(TAG, "Could not ask for the listener to be bound", e)
            }
        }

        /** Called on the main thread when a capture is kept, so an open app
         *  can show it at once. */
        @Volatile
        var onCaptured: (() -> Unit)? = null

        private val main = Handler(Looper.getMainLooper())

        private fun notifyCaptured() {
            val callback = onCaptured ?: return
            main.post { callback() }
        }

        /** Looks again at the notifications still in the shade, so a payment
         *  that arrived while the listener was unbound is not lost. Ones
         *  already kept come back with the same key and are skipped on the
         *  Dart side. */
        private fun rescanActive() {
            val listener = instance ?: return
            try {
                listener.activeNotifications?.forEach { listener.keep(listener, it) }
            } catch (e: Exception) {
                Log.w(TAG, "Could not read active notifications", e)
            }
        }

        /**
         * Returns every capture Dart has not yet confirmed. New ones move to
         * [INFLIGHT] and stay there until [ack], so they come back on the
         * next drain if storing them failed.
         */
        fun drain(context: Context): List<String> {
            if (instance == null) requestRebind(context)
            rescanActive()
            synchronized(lock) {
                val file = File(context.filesDir, FILE)
                val inflight = File(context.filesDir, INFLIGHT)
                if (file.exists()) {
                    inflight.appendText(file.readText())
                    file.delete()
                }
                if (!inflight.exists()) return emptyList()
                val lines = inflight.readLines().filter { it.isNotBlank() }
                if (lines.size > MAX_LINES) {
                    val kept = lines.takeLast(MAX_LINES)
                    inflight.writeText(kept.joinToString("\n", postfix = "\n"))
                    return kept
                }
                return lines
            }
        }

        /** Dart has stored everything the last [drain] returned. */
        fun ack(context: Context) {
            synchronized(lock) { File(context.filesDir, INFLIGHT).delete() }
        }
    }
}
