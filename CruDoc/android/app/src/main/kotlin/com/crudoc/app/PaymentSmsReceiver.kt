package com.crudoc.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.provider.Telephony
import androidx.core.app.NotificationCompat
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.text.NumberFormat
import java.util.Locale

/**
 * "Confirm from bank SMS" with CruDoc closed or on another screen. Android
 * wakes this for every new SMS. Only when the switch is on and a UPI or bank
 * payment is waiting (lib/features/revenue/data/unconfirmed_payments.dart)
 * is a bank credit for exactly that amount kept, in the app's own storage,
 * for the app to confirm (lib/features/revenue/presentation/bank_sms_watcher.dart):
 * straight away when CruDoc is in front, else after a tap on the
 * notification posted here. Every other message is left alone and nothing
 * is sent anywhere.
 */
class PaymentSmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        // The open collect screen takes it itself (PaymentSms.kt).
        if (PaymentSms.listening) return
        val prefs = context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean("flutter.payment_sms_confirm", false)) return
        val waiting = waiting(prefs)
        if (waiting.isEmpty()) return
        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return
        parts.filterNotNull().groupBy { it.originatingAddress }.forEach { (sender, sms) ->
            val body = sms.joinToString("") { it.messageBody.orEmpty() }
            val time = sms.first().timestampMillis
            val paise = BankCredit.paise(sender.orEmpty(), body) ?: return@forEach
            val matches = waiting.filter {
                it.paise == paise && time >= it.since - MINUTE && time - it.since <= DAY
            }
            if (matches.isEmpty()) return@forEach
            keep(prefs, sender.orEmpty(), body, time)
            val channel = PaymentSms.inbox
            if (PaymentSms.inFront && channel != null) {
                channel.invokeMethod("changed", null)
            } else {
                // Several waiting for the same amount, or a sender that is not
                // a bank header: never named or taken for granted here; the
                // app asks which patient it was.
                val only = matches.singleOrNull()
                notify(
                    context,
                    paise,
                    only,
                    inTime = only != null && BankCredit.trusted(sender.orEmpty()) &&
                        time - only.since <= FIVE_MINUTES,
                )
            }
        }
    }

    private data class Waiting(val name: String, val paise: Long, val since: Long)

    private fun waiting(prefs: SharedPreferences): List<Waiting> = try {
        val arr = JSONArray(prefs.getString("flutter.payments.unconfirmed", null) ?: "[]")
        (0 until arr.length()).map {
            val o = arr.getJSONObject(it)
            Waiting(o.optString("n"), o.getLong("a"), o.getLong("s"))
        }
    } catch (e: Exception) {
        emptyList()
    }

    /** Kept until the app reads it; at most the last 20. */
    private fun keep(prefs: SharedPreferences, sender: String, body: String, time: Long) {
        val arr = try {
            JSONArray(prefs.getString(INBOX, null) ?: "[]")
        } catch (e: Exception) {
            JSONArray()
        }
        arr.put(JSONObject().put("sender", sender).put("body", body).put("time", time))
        val kept = JSONArray()
        for (i in maxOf(0, arr.length() - 20) until arr.length()) kept.put(arr.get(i))
        prefs.edit().putString(INBOX, kept.toString()).apply()
    }

    /**
     * [match]: the one payment it fits, or null when several do.
     * [inTime]: within 5 minutes of the QR, so the app records it unasked.
     */
    private fun notify(ctx: Context, paise: Long, match: Waiting?, inTime: Boolean) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ctx.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) return
        val manager = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            manager.getNotificationChannel(CHANNEL) == null
        ) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Payments received", NotificationManager.IMPORTANCE_HIGH)
                    .apply { description = "A bank SMS shows a payment you asked for." },
            )
        }
        val rupees = NumberFormat.getCurrencyInstance(Locale("en", "IN")).apply {
            maximumFractionDigits = if (paise % 100 == 0L) 0 else 2
        }.format(paise / 100.0)
        val who = match?.name?.ifBlank { "your patient" }
        val open = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)?.let {
            PendingIntent.getActivity(
                ctx, 2, it,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }
        // Shown in full on the lock screen too: only clinic staff hold this phone.
        val n = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(
                when {
                    who == null -> "$rupees received"
                    inTime -> "$rupees received · $who"
                    else -> "$rupees received · $who?"
                },
            )
            .setContentText(
                when {
                    who == null -> "Open CruDoc to match it to a patient."
                    inTime -> "Confirmed by your bank SMS. Tap to record it."
                    else -> "Your bank SMS shows this amount. Tap to confirm."
                },
            )
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        try {
            manager.notify(NOTIFICATION_ID, n)
        } catch (e: SecurityException) {
            // Notifications turned off for the app.
        }
    }

    companion object {
        const val FLUTTER_PREFS = "FlutterSharedPreferences"
        const val INBOX = "flutter.payment_sms.inbox"
        const val CHANNEL = "payments_received"
        const val NOTIFICATION_ID = 7_400_101
        private const val MINUTE = 60_000L
        private const val DAY = 24 * 60 * 60_000L
        private const val FIVE_MINUTES = 5 * 60_000L

        /** Clears the notification once the app has the message. */
        fun clearNotice(ctx: Context) {
            (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .cancel(NOTIFICATION_ID)
        }
    }
}

/**
 * The amount of a bank credit SMS, in paise, or null. The same rules as
 * parseBankCredit in lib/features/revenue/data/payment_sms.dart, which has
 * the final say when the app reads the message.
 */
object BankCredit {
    private val header = Regex(
        """^(?:[A-Z]{2}-?)?(?=[A-Z0-9]*[A-Z]{3})[A-Z0-9]{3,11}(?:-[STG])?$""",
        RegexOption.IGNORE_CASE,
    )
    private val notACredit = Regex(
        """\b(debit(ed)?|otp|one[ -]time|request(ed|ing)?|fail(ed|ure)?|declined?|""" +
            """unsuccessful|rejected|revers(ed|al)|refund(ed)?|pending|on hold|""" +
            """beneficiary|payee|credit card|loan|offer|pre-?approved|eligible|apply|""" +
            """click|bill|recharge|wallet|towards|premium|emi|will|shall|would|can be|""" +
            """to be|not (been )?credited|from your|credited to (your )?vpa|""" +
            """sent (rs|inr|₹))""",
        RegexOption.IGNORE_CASE,
    )
    private val accountWord = Regex("""\b(a/?c|acct?|account)\b""", RegexOption.IGNORE_CASE)
    private val accountDigits = Regex(
        """[x*]+\d{3,}|\b(a/?c|acct?|account)\W*(no\W*)?\d{3,}""",
        RegexOption.IGNORE_CASE,
    )
    private const val AMOUNT =
        """(?:\brs\s*[.:]?|\binr|₹)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)(?![0-9]|\.[0-9])(?:\s*/-)?"""
    private val credited = listOf(
        """$AMOUNT\s*(?:has been |have been |is |was )?credited\b""",
        """\bcredited\s*(?:with|by|for)?[\s:\-]*$AMOUNT""",
        """$AMOUNT\s*(?:has been |is |was )?received\s+(?:in|into)\b""",
        """\breceived[\s:\-]*(?:(?:a |an )?(?:payment|amount) of )?$AMOUNT""" +
            """(?:\s+from [\w@.\- ]{1,40}?)?\s+(?:in|into)\b""",
    ).map { Regex(it, RegexOption.IGNORE_CASE) }

    // A bank's DLT header, such as VM-HDFCBK; only these are recorded unasked.
    private val dltHeader = Regex(
        """^[A-Z]{2}-(?=[A-Z0-9]*[A-Z]{3})[A-Z0-9]{6}(?:-[ST])?$""",
        RegexOption.IGNORE_CASE,
    )

    fun trusted(sender: String): Boolean = dltHeader.matches(sender.trim())

    fun paise(sender: String, body: String): Long? {
        if (!header.matches(sender.trim())) return null
        val text = body.replace(Regex("""\s+"""), " ")
        if (notACredit.containsMatchIn(text) ||
            !accountWord.containsMatchIn(text) ||
            !accountDigits.containsMatchIn(text)
        ) return null
        for (pattern in credited) {
            val amount = pattern.find(text)?.groupValues?.get(1) ?: continue
            val parts = amount.replace(",", "").split(".")
            val rupees = parts[0].toLongOrNull() ?: return null
            val paise = rupees * 100 + (if (parts.size > 1) parts[1].padEnd(2, '0').toLong() else 0L)
            return if (paise > 0) paise else null
        }
        return null
    }
}
