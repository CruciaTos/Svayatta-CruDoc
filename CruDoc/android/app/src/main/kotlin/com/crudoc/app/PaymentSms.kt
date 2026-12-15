package com.crudoc.app

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import android.provider.Telephony
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * New SMS for "Confirm from bank SMS" (lib/features/revenue/data/payment_sms.dart),
 * only while the app is listening. Nothing is stored or sent anywhere.
 */
class PaymentSms(private val activity: Activity, messenger: BinaryMessenger) :
    EventChannel.StreamHandler {
    private var receiver: BroadcastReceiver? = null
    private var asking: MethodChannel.Result? = null

    init {
        EventChannel(messenger, "crudoc/payment_sms").setStreamHandler(this)
        // PaymentSmsReceiver.kt tells the app here when CruDoc is in front.
        inbox = MethodChannel(messenger, "crudoc/payment_sms_inbox").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "clearNotice" -> {
                        PaymentSmsReceiver.clearNotice(activity)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(messenger, "crudoc/payment_sms_permission")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "granted" -> result.success(granted())
                    "request" -> request(result)
                    "openAppInfo" -> {
                        // Installed outside the Play Store, Android 13+ blocks
                        // SMS until "Allow restricted settings" is tapped here.
                        activity.startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", activity.packageName, null),
                            ),
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun granted() =
        ContextCompat.checkSelfPermission(activity, Manifest.permission.RECEIVE_SMS) ==
            PackageManager.PERMISSION_GRANTED

    private fun request(result: MethodChannel.Result) {
        if (granted()) return result.success(true)
        if (asking != null) return result.success(false)
        asking = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.RECEIVE_SMS),
            REQUEST,
        )
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != REQUEST) return
        asking?.success(granted())
        asking = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        if (!granted()) return events.error("NO_PERMISSION", "SMS is not allowed.", null)
        val listener = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
                val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return
                // A long message arrives in parts: joined per sender.
                parts.filterNotNull().groupBy { it.originatingAddress }.forEach { (sender, sms) ->
                    events.success(
                        mapOf(
                            "sender" to sender.orEmpty(),
                            "body" to sms.joinToString("") { it.messageBody.orEmpty() },
                            "time" to sms.first().timestampMillis,
                        ),
                    )
                }
            }
        }
        // Exported so the phone's own SMS service reaches it; the permission
        // means no other app can post a made-up message to it.
        ContextCompat.registerReceiver(
            activity,
            listener,
            IntentFilter(Telephony.Sms.Intents.SMS_RECEIVED_ACTION),
            Manifest.permission.BROADCAST_SMS,
            null,
            ContextCompat.RECEIVER_EXPORTED,
        )
        receiver = listener
        listening = true
    }

    override fun onCancel(arguments: Any?) {
        receiver?.let { activity.unregisterReceiver(it) }
        receiver = null
        listening = false
    }

    /** The engine is going: nothing left to tell in the app. */
    fun dispose() {
        onCancel(null)
        inbox = null
    }

    companion object {
        private const val REQUEST = 7431

        /** The collect screen is listening, so it takes new SMS itself. */
        @Volatile var listening = false

        /** CruDoc is on screen, so a match goes to the app, not a notification. */
        @Volatile var inFront = false

        /** To the app's bank SMS watcher while its engine runs. */
        @Volatile var inbox: MethodChannel? = null
    }
}
