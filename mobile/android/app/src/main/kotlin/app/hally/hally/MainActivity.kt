package app.hally.hally

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A FragmentActivity so Ebeveyn kilidi (local_auth) can show the system biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
}
