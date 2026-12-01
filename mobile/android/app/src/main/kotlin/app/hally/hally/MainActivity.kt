package app.hally.hally

import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.os.Build
import android.net.Uri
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
                else -> { result.notImplemented(); return@setMethodCallHandler }
            }
            result.success(null)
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
                    ),
                )
                "openUsageAccess" -> {
                    startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                    result.success(null)
                }
                "openOverlay" -> {
                    startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
                    result.success(null)
                }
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
}
