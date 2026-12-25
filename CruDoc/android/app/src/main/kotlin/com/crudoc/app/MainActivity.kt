package com.crudoc.app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import android.telecom.TelecomManager
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A FragmentActivity, as App lock's fingerprint prompt needs one.
class MainActivity : FlutterFragmentActivity() {
    private var appLock: MethodChannel? = null
    private var paymentSms: PaymentSms? = null
    private var widgetTaps: ((String) -> Unit)? = null

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        paymentSms?.dispose()
        appLock = null
        // Nothing is left to keep the trip card right.
        TripService.listener = null
        TripService.stop(applicationContext)
        CruWidgets.detach(widgetTaps)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** The trip card, or a home-screen widget, tapped while the app is running. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(TripService.EXTRA_OPEN, false)) {
            TripService.tell("open")
        } else {
            CruWidgets.onNewIntent(this, intent)
        }
    }

    override fun onResume() {
        super.onResume()
        PaymentSms.inFront = true
    }

    override fun onPause() {
        PaymentSms.inFront = false
        super.onPause()
        // App lock draws its cover while the screen can still be drawn
        // (lib/features/app_lock/app_lock_gate.dart).
        appLock?.invokeMethod("paused", null)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        paymentSms?.onPermissionResult(requestCode)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Settings → Receive money → Confirm from bank SMS.
        paymentSms = PaymentSms(this, flutterEngine.dartExecutor.binaryMessenger)
        // App lock: no picture of the screen in the app switcher (Android
        // 13+). Screenshots stay allowed.
        appLock = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crudoc/app_lock")
        appLock?.setMethodCallHandler { call, result ->
            when (call.method) {
                "hideRecents" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        setRecentsScreenshotEnabled(call.arguments != true)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // Home-screen widgets (CruWidgets.kt).
        widgetTaps = CruWidgets.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        // The screen's rounded-corner radius in pixels, so the phone island
        // never gets cut by the display corners (lib/features/mobile/display_corners.dart).
        // -1 when the phone can't say (Android 11 and older).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crudoc/display")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "cornerRadius" -> result.success(topCornerRadius())
                    "topCutout" -> result.success(topCutoutOutline())
                    "model" -> result.success("${Build.MANUFACTURER} ${Build.MODEL}")
                    // The phone island owns the top strip: hide the status
                    // bar the modern way, so it survives focus changes
                    // (speech recognizer, dialogs) and a swipe only peeks it.
                    "hideStatusBar" -> {
                        wantBarHidden = true
                        watchStatusBar()
                        hideBar()
                        result.success(null)
                    }
                    "showStatusBar" -> {
                        wantBarHidden = false
                        barHandler.removeCallbacks(rehideBar)
                        insetsController().show(androidx.core.view.WindowInsetsCompat.Type.statusBars())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Low-end mode (lib/core/services/low_end_mode.dart): true when this
        // phone has little memory, so heavy animations can be skipped.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crudoc/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isLowEnd" -> result.success(isLowEndDevice())
                    else -> result.notImplemented()
                }
            }
        // Settings → Call forwarding (lib/features/settings/data/call_forwarding_platform.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crudoc/call_forwarding")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "callingSim" -> result.success(callingSim())
                    "dial" -> result.success(dial(call.argument<String>("number") ?: ""))
                    "openCallSettings" -> result.success(openCallSettings())
                    else -> result.notImplemented()
                }
            }
        // The quiet "today at the clinic" notification
        // (lib/core/services/standing_notice.dart, StandingNotice.kt).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crudoc/standing_notice")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setPlan" -> {
                        StandingNotice.setPlan(applicationContext, call.argument<String>("plan") ?: "[]")
                        result.success(null)
                    }
                    "clear" -> {
                        StandingNotice.clear(applicationContext)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // The live card of a drive to a home visit
        // (lib/core/services/trip_notice.dart, TripService.kt).
        val trip = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crudoc/trip")
        TripService.listener = { trip.invokeMethod(it, null) }
        trip.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    TripService.show(
                        applicationContext,
                        TripService.Card(
                            title = call.argument<String>("title") ?: "",
                            text = call.argument<String>("text") ?: "",
                            chip = call.argument<String>("chip"),
                            progress = call.argument<Int>("progress"),
                            directions = call.argument<String>("directions"),
                        ),
                    )
                    result.success(null)
                }
                "hide" -> {
                    TripService.stop(applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // Payment reminder with the UPI QR picture
        // (lib/features/patients/presentation/patient_actions.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crudoc/whatsapp_share")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareImageToChat" -> result.success(
                        WhatsAppShare.shareImageToChat(
                            this,
                            call.argument<String>("path") ?: "",
                            call.argument<String>("phone") ?: "",
                            call.argument<String>("text") ?: "",
                        ),
                    )
                    else -> result.notImplemented()
                }
            }
        // In-app updates (lib/core/update/platform/android_update_installer.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crudoc/update_installer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> installApk(call.argument<String>("path") ?: "", result)
                    // Processor types this phone runs, best first, so the
                    // matching per-ABI APK is downloaded.
                    "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    // Background download through the system DownloadManager.
                    "startApkDownload" -> try {
                        result.success(
                            UpdateDownloads.start(
                                this,
                                call.argument<String>("url") ?: "",
                                call.argument<String>("fileName") ?: "update.apk",
                                call.argument<String>("title") ?: "CruDoc update",
                            ),
                        )
                    } catch (e: Exception) {
                        result.error("DOWNLOAD_FAILED", e.message ?: "The download could not start.", null)
                    }
                    "queryApkDownload" -> result.success(UpdateDownloads.query(this))
                    "cancelApkDownload" -> {
                        UpdateDownloads.cancel(this)
                        result.success(null)
                    }
                    "canInstallPackages" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            packageManager.canRequestPackageInstalls(),
                    )
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Opens the system installer on the downloaded APK. Android makes the
     * person allow "install unknown apps" for CruDoc once: if that is off,
     * its settings page opens and the call fails with a message to try again.
     */
    // The phone island hides the status bar so it owns the top strip. A
    // "transient" swipe-peek would get Android's dark see-through scrim, so
    // the default behaviour is used instead: a swipe shows the bar for real
    // (clear, just the clock and icons, as when it was always on), and it is
    // hidden again a few seconds later.
    private var wantBarHidden = false
    private var barWatcher: android.view.View? = null
    private val barHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private val rehideBar = Runnable { if (wantBarHidden) hideBar() }

    private fun insetsController() =
        androidx.core.view.WindowCompat.getInsetsController(window, window.decorView)

    private fun hideBar() {
        insetsController().apply {
            systemBarsBehavior =
                androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
            hide(androidx.core.view.WindowInsetsCompat.Type.statusBars())
        }
    }

    /** A zero-size view beside Flutter's that hears every insets change. */
    private fun watchStatusBar() {
        if (barWatcher != null) return
        val root = findViewById<android.view.ViewGroup>(android.R.id.content) ?: return
        val v = android.view.View(this)
        androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(v) { _, insets ->
            val visible = insets.isVisible(androidx.core.view.WindowInsetsCompat.Type.statusBars())
            if (visible && wantBarHidden) {
                barHandler.removeCallbacks(rehideBar)
                barHandler.postDelayed(rehideBar, 3000)
            }
            insets
        }
        root.addView(v, android.view.ViewGroup.LayoutParams(0, 0))
        barWatcher = v
    }

    /** Android's own low-RAM flag, or 3.5 GB of memory or less. */
    private fun isLowEndDevice(): Boolean = try {
        val am = getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
        val info = android.app.ActivityManager.MemoryInfo()
        am.getMemoryInfo(info)
        am.isLowRamDevice || info.totalMem <= 3_758_096_384L
    } catch (e: Exception) {
        false
    }

    /** Larger of the two top display-corner radii, px; -1 when unknown. */
    private fun topCornerRadius(): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return -1
        val insets = window?.decorView?.rootWindowInsets ?: return -1
        val left = insets.getRoundedCorner(android.view.RoundedCorner.POSITION_TOP_LEFT)?.radius ?: 0
        val right = insets.getRoundedCorner(android.view.RoundedCorner.POSITION_TOP_RIGHT)?.radius ?: 0
        return maxOf(left, right)
    }

    /**
     * The true outline of the top camera cutout as [left, top, right, bottom]
     * in pixels. Flutter only hears the box running from the screen edge down
     * to the cutout, which looks the same for a notch and a hole. Null when
     * there is none or the phone can't say (Android 11 and older).
     */
    private fun topCutoutOutline(): List<Double>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
        return try {
            val cutout = window?.decorView?.rootWindowInsets?.displayCutout ?: return null
            val box = cutout.boundingRectTop
            val path = cutout.cutoutPath ?: return null
            if (box.isEmpty) return null
            val top = android.graphics.Path(path)
            val clip = android.graphics.Path()
            clip.addRect(android.graphics.RectF(box), android.graphics.Path.Direction.CW)
            if (!top.op(clip, android.graphics.Path.Op.INTERSECT)) return null
            val r = android.graphics.RectF()
            top.computeBounds(r, true)
            if (r.isEmpty) null
            else listOf(r.left.toDouble(), r.top.toDouble(), r.right.toDouble(), r.bottom.toDouble())
        } catch (e: Exception) {
            null
        }
    }

    private fun installApk(path: String, result: MethodChannel.Result) {
        try {
            val file = File(path)
            if (!file.exists()) {
                result.error("NO_FILE", "The downloaded update could not be found.", null)
                return
            }
            UpdateDownloads.cancelReadyNotification(this)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !packageManager.canRequestPackageInstalls()
            ) {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                result.error(
                    "NEEDS_PERMISSION",
                    "Allow CruDoc to install updates, then come back — the update continues by itself.",
                    null,
                )
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
            startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            result.success(null)
        } catch (e: Exception) {
            result.error("INSTALL_FAILED", e.message ?: "The installer could not be opened.", null)
        }
    }

    /**
     * The carrier of the SIM that makes calls, so the app can tell Jio apart.
     * Needs no permission. `sure` is false on a dual-SIM phone set to "ask
     * every time", where the answer may be the other SIM.
     */
    private fun callingSim(): Map<String, Any?>? = try {
        val base = getSystemService(TELEPHONY_SERVICE) as? TelephonyManager
        var tm = base
        var sure = false
        if (base != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val id = SubscriptionManager.getDefaultVoiceSubscriptionId()
            if (id != SubscriptionManager.INVALID_SUBSCRIPTION_ID) {
                tm = base.createForSubscriptionId(id)
                sure = true
            }
        }
        val name = tm?.simOperatorName.orEmpty()
        val mccMnc = tm?.simOperator.orEmpty()
        if (name.isBlank() && mccMnc.isBlank()) null
        else mapOf("name" to name, "mccMnc" to mccMnc, "sure" to sure)
    } catch (e: Exception) {
        null
    }

    /**
     * Opens the dialler with [number] filled in (a forwarding code such as
     * **21*+91…#). The doctor presses call themselves. Uri.fromParts encodes
     * '#' so the dialler receives the whole code.
     */
    private fun dial(number: String): Boolean = try {
        val uri = if (number.isEmpty()) Uri.parse("tel:") else Uri.fromParts("tel", number, null)
        startActivity(Intent(Intent.ACTION_DIAL, uri))
        true
    } catch (e: Exception) {
        false
    }

    /** The phone's call settings, where Call forwarding lives. */
    private fun openCallSettings(): Boolean = try {
        startActivity(Intent(TelecomManager.ACTION_SHOW_CALL_SETTINGS))
        true
    } catch (e: Exception) {
        dial("")
    }
}
