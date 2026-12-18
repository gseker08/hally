package app.hally.hally

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps a running call alive while the screen is off or Hally is in the background. Without a foreground service of
 * type microphone (and camera for a video call), Android silences the microphone and closes the camera as soon as
 * the screen turns off, so the other side hears and sees nothing. Shows the ongoing "Görüşme sürüyor" notification
 * Android requires; it goes away when the call ends.
 */
class CallService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val video = intent?.getBooleanExtra(EXTRA_VIDEO, false) == true
        val name = intent?.getStringExtra(EXTRA_NAME).orEmpty()
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                if (video && checkSelfPermission(android.Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                    type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                }
                startForeground(NOTIFICATION_ID, notification(name, video), type)
            } else {
                startForeground(NOTIFICATION_ID, notification(name, video))
            }
        } catch (_: Exception) {
            // Not allowed now (no microphone permission, or Hally is not in front): the call goes on as before.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    // Hally was swiped away from recent apps: the call ends with it, so the notification must not stay.
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }

    private fun notification(name: String, video: Boolean): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.call_ongoing_channel), NotificationManager.IMPORTANCE_LOW))
        }
        val open = PendingIntent.getActivity(
            this, 0, packageManager.getLaunchIntentForPackage(packageName), PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(getString(if (video) R.string.call_ongoing_video else R.string.call_ongoing_voice))
            .setContentText(name)
            .setContentIntent(open)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_CALL)
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return builder.build()
    }

    companion object {
        private const val CHANNEL = "hally_call_ongoing"
        private const val NOTIFICATION_ID = 4721
        private const val EXTRA_VIDEO = "video"
        private const val EXTRA_NAME = "name"

        fun start(context: Context, video: Boolean, name: String) {
            // Without the microphone permission startForeground would fail; the call screen asks for it first.
            if (context.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
            val intent = Intent(context, CallService::class.java).putExtra(EXTRA_VIDEO, video).putExtra(EXTRA_NAME, name)
            try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            } catch (_: Exception) {
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, CallService::class.java))
        }
    }
}
