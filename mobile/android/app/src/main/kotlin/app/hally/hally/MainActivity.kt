package app.hally.hally

import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.os.Build
import android.net.Uri
import android.net.VpnService
import android.os.Bundle
import android.view.WindowManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A FragmentActivity so Ebeveyn kilidi (local_auth) can show the system biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    private var ringtone: Ringtone? = null
    private var ringback: ToneGenerator? = null
    private val ringbackLoop = android.os.Handler(android.os.Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Call sounds (call_sounds.dart): the phone's ringtone for an incoming call, a ring-back tone while calling.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hally/call_sounds").setMethodCallHandler { call, result ->
            when (call.method) {
                "ringtone" -> { stopCallSounds(); startRingtone() }
                "ringback" -> { stopCallSounds(); startRingback() }
                "stop" -> stopCallSounds()
                // While a call rings or runs, Hally shows over the lock screen like the phone app does; off again after.
                "overLock" -> showOverLock(call.arguments == true)
                // A call this phone is in: CallService keeps the microphone (and camera) when the screen turns off; a
                // video call also keeps the screen on, like the phone's own video calls.
                "callService" -> {
                    val on = call.argument<Boolean>("on") == true
                    val video = call.argument<Boolean>("video") == true
                    if (on) CallService.start(this, video, call.argument<String>("name").orEmpty()) else CallService.stop(this)
                    if (on && video) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                else -> { result.notImplemented(); return@setMethodCallHandler }
            }
            result.success(null)
        }
        // Document vault (screen_guards.dart): no screenshots, screen recording or recent-apps preview while open.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hally/secure").setMethodCallHandler { call, result ->
            if (call.method == "set") {
                if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                result.success(null)
            } else if (call.method == "forgetPushes") {
                // Sign-out: the Firebase plugin keeps the texts of the last notifications (medicine names, plans) here.
                getSharedPreferences("io.flutter.plugins.firebase.messaging", MODE_PRIVATE).edit().clear().apply()
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        // Vaccine card and test results: text read on the phone (TextReader.kt), the photo stays here.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hally/text_reader").setMethodCallHandler { call, result ->
            if (call.method == "read") TextReader.read(this, call.argument<String>("path") ?: "", result) else result.notImplemented()
        }
        // The family map needs a Google Maps key; without one the native map crashes the app, so Flutter asks first.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hally/maps").setMethodCallHandler { call, result ->
            if (call.method == "hasKey") result.success(hasMapsKey()) else result.notImplemented()
        }
        // Child mode screen lock (ChildLock.kt).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hally/child_lock").setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(
                    mapOf(
                        "usageAccess" to ChildLock.hasUsageAccess(this),
                        "overlay" to ChildLock.canDrawOverlays(this),
                        "running" to ChildLock.isEnabled(this),
                        "web" to (ChildWebFilter.isEnabled(this) && ChildWebFilter.isPrepared(this)),
                        "admin" to ChildAdminReceiver.isActive(this),
                        "state" to ChildLock.state(this),
                        "used" to (ChildLock.usedToday(this) ?: 0) / 60,
                        "limit" to ChildLock.limitMinutes(this),
                    ),
                )
                // Today's count from the lock service, so the child's ring counts down while Hally is open.
                "used" -> result.success(ChildLock.usedToday(this))
                // Settings are guarded by the parents' PIN in child mode; opening them from Hally's setup card is fine.
                "openUsageAccess" -> {
                    ChildLock.openSettings(this, 3)
                    startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                    result.success(null)
                }
                "openOverlay" -> {
                    ChildLock.openSettings(this, 3)
                    startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
                    result.success(null)
                }
                // Site filter: the system asks once whether Hally may set up a VPN.
                "startWeb" -> {
                    val consent = VpnService.prepare(this)
                    if (consent == null) {
                        ChildWebFilter.start(this)
                    } else {
                        startActivityForResult(consent, VPN_REQUEST)
                    }
                    result.success(null)
                }
                "requestAdmin" -> {
                    ChildLock.openSettings(this, 3)
                    startActivity(ChildAdminReceiver.requestIntent(this))
                    result.success(null)
                }
                // Extra time from a parent's code the app checked without internet.
                "code" -> result.success(ChildLock.addCode(this, call.argument<String>("code")!!, call.argument<Int>("minutes")!!))
                "start" -> {
                    ChildLock.start(this, call.argument<String>("token")!!, call.argument<String>("baseUrl")!!)
                    result.success(null)
                }
                "stop" -> {
                    ChildLock.stop(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Opened by the ringing call's (or task alarm's) full-screen notification on a locked phone: show it over the lock
        // screen straight away, before Flutter has started. Flutter turns it off again once it is over.
        if (isCallNotification(intent)) showOverLock(true)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        if (isCallNotification(intent)) showOverLock(true)
        super.onNewIntent(intent)
    }

    // flutter_local_notifications puts the notification's payload (NotificationTarget JSON) in the "payload" extra.
    // A ringing call and a ringing task alarm ("Alarm çalsın") both show over the lock screen; the alarm page
    // (task_alarm_screen.dart) turns it off again once it is answered.
    private fun isCallNotification(intent: Intent?): Boolean {
        val payload = intent?.getStringExtra("payload") ?: return false
        return payload.contains("\"type\":\"call\"") || payload.contains("\"type\":\"alarm\"")
    }

    private fun showOverLock(on: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(on)
            setTurnScreenOn(on)
        } else {
            @Suppress("DEPRECATION")
            val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (on) window.addFlags(flags) else window.clearFlags(flags)
        }
        // Keeps the screen awake while the call is on; the keyguard itself stays until the call ends (no unlock needed).
        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    @Deprecated("Deprecated in Android, still the way to get the VPN consent result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_REQUEST && resultCode == RESULT_OK) ChildWebFilter.start(this)
    }

    private fun hasMapsKey(): Boolean = try {
        val info = packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
        !info.metaData?.getString("com.google.android.geo.API_KEY").isNullOrBlank()
    } catch (e: Exception) {
        false
    }

    private fun startRingtone() {
        val uri = RingtoneManager.getActualDefaultRingtoneUri(this, RingtoneManager.TYPE_RINGTONE)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        ringtone = RingtoneManager.getRingtone(this, uri)?.apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) isLooping = true
            play()
        }
    }

    // The usual "tuut… tuut…": one tone, then a pause, until the other side answers.
    private val ringbackTick = object : Runnable {
        override fun run() {
            ringback?.startTone(ToneGenerator.TONE_SUP_RINGTONE, 1000)
            ringbackLoop.postDelayed(this, 4000)
        }
    }

    private fun startRingback() {
        ringback = try { ToneGenerator(AudioManager.STREAM_VOICE_CALL, 70) } catch (e: RuntimeException) { null }
        ringbackLoop.post(ringbackTick)
    }

    private fun stopCallSounds() {
        ringtone?.stop()
        ringtone = null
        ringbackLoop.removeCallbacks(ringbackTick)
        ringback?.release()
        ringback = null
    }

    override fun onDestroy() {
        stopCallSounds()
        super.onDestroy()
    }

    companion object {
        private const val VPN_REQUEST = 4721
    }
}
