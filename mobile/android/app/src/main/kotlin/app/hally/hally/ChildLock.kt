package app.hally.hally

import android.animation.ValueAnimator
import android.app.AppOpsManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process
import android.provider.Settings
import android.telecom.TelecomManager
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.animation.OvershootInterpolator
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.Calendar
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.math.PI
import kotlin.math.sin

/**
 * Child mode on Android: a paired child's phone measures its own screen time (Usage access) and, once the parents'
 * daily limit is used up, covers every app with a lock page (Display over other apps). The phone app, emergency
 * calls and Hally itself stay usable. The limit, extra minutes and "locked" come from the Hally server, which the
 * service asks every minute with the child's device token; between answers it keeps enforcing the last known limit.
 */
object ChildLock {
    private const val PREFS = "hally_child_lock"

    fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun hasUsageAccess(context: Context): Boolean {
        val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        @Suppress("DEPRECATION")
        val mode = if (Build.VERSION.SDK_INT >= 29) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        } else {
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun canDrawOverlays(context: Context) = Settings.canDrawOverlays(context)

    fun start(context: Context, token: String, baseUrl: String) {
        prefs(context).edit().putString("token", token).putString("baseUrl", baseUrl).putBoolean("enabled", true).apply()
        val intent = Intent(context, ChildLockService::class.java)
        if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
    }

    fun stop(context: Context) {
        prefs(context).edit().clear().apply()
        context.stopService(Intent(context, ChildLockService::class.java))
        // Leaving child mode: the site filter and the uninstall protection go too.
        ChildWebFilter.stop(context)
        ChildAdminReceiver.remove(context)
    }

    fun isEnabled(context: Context) = prefs(context).getBoolean("enabled", false)

    /** Today's screen time as the lock service last counted it (every 15 seconds); null when it doesn't run or hasn't
     * counted since midnight. */
    fun usedToday(context: Context): Int? {
        val prefs = prefs(context)
        if (!isEnabled(context) || !hasUsageAccess(context)) return null
        val at = prefs.getLong("usedAt", 0L)
        val midnight = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        if (at < midnight) return null
        return prefs.getInt("usedSeconds", 0)
    }

    private fun today() = Calendar.getInstance().run { "${get(Calendar.YEAR)}-${get(Calendar.DAY_OF_YEAR)}" }

    /** The limit that counts now: the server's plus the time given with codes it hasn't heard of yet; -1 = no limit. */
    fun limitMinutes(context: Context): Int {
        val prefs = prefs(context)
        val limit = prefs.getInt("limitMinutes", -1)
        return if (limit >= 0 && prefs.getString("codeDay", null) == today()) limit + prefs.getInt("codeMinutes", 0) else limit
    }

    /** The app checked a parent's code without internet (offline_code.dart): the child gets [minutes] from now on. The
     * next report that reaches the server carries the code, and the server's limit then includes the time. False
     * without a limit or at night. */
    @Synchronized
    fun addCode(context: Context, code: String, minutes: Int): Boolean {
        val prefs = prefs(context)
        val server = prefs.getInt("limitMinutes", -1)
        if (!isEnabled(context) || server < 0 || minutes <= 0 || (prefs.getBoolean("locked", false) && prefs.getBoolean("bedtime", false))) return false
        val used = usedToday(context) ?: 0
        val codes = JSONArray(prefs.getString("codes", "[]")).put(JSONObject().put("code", code).put("usedSeconds", used))
        prefs.edit().putString("codeDay", today())
            .putInt("codeMinutes", maxOf(limitMinutes(context), (used + 59) / 60) + minutes - server)
            .putString("codes", codes.toString()).putBoolean("locked", false).apply()
        return true
    }

    /** The server answered a report that carried [sentCodes]. A code typed meanwhile is not in the answer yet, so that
     * answer is dropped; the next report brings it. */
    @Synchronized
    fun saveScreen(context: Context, body: JSONObject, sentCodes: String) {
        val prefs = prefs(context)
        if (prefs.getString("codes", "[]") != sentCodes) return
        prefs.edit().putInt("limitMinutes", if (body.isNull("limitMinutes")) -1 else body.getInt("limitMinutes"))
            .putBoolean("locked", body.optBoolean("locked")).putBoolean("bedtime", body.optBoolean("bedtime"))
            .putBoolean("lockPaused", body.optBoolean("lockPaused")).remove("codes").remove("codeMinutes").apply()
    }

    /** What the lock does right now, in the words the iPad uses (ChildControls.state). */
    fun state(context: Context): String {
        val prefs = prefs(context)
        val limit = limitMinutes(context)
        val locked = prefs.getBoolean("locked", false)
        return when {
            locked && prefs.getBoolean("bedtime", false) -> "bedtime"
            locked -> "up"
            limit < 0 -> "noLimit"
            prefs.getBoolean("lockPaused", false) -> "paused"
            (usedToday(context) ?: 0) >= limit * 60 -> "up"
            else -> "open"
        }
    }

    /** The phone's Settings and the app installer: in child mode they open only with the parents' PIN, so the lock,
     * the site filter and the uninstall protection can't simply be turned off. */
    val GUARDED = setOf(
        "com.android.settings", "com.google.android.packageinstaller", "com.android.packageinstaller",
        "com.samsung.android.packageinstaller", "com.miui.securitycenter",
    )

    /** Opens Settings without the PIN for a few minutes: after the right PIN, or while a parent sets up child mode from
     * Hally (usage access, device admin). */
    fun openSettings(context: Context, minutes: Int) {
        prefs(context).edit().putLong("settingsOpenUntil", System.currentTimeMillis() + minutes * 60_000L).apply()
    }

    fun settingsOpen(context: Context) = prefs(context).getLong("settingsOpenUntil", 0) > System.currentTimeMillis()

    /** System dialogs that hide every app's overlay while they are up (Android 12+ permission requests), so the lock
     * page can't cover them: another app's permission question would keep the phone usable after the time is up. */
    val HIDES_OVERLAYS = setOf("com.google.android.permissioncontroller", "com.android.permissioncontroller")

    /** Today's use: [total] counts every app except Hally, the system bars, the home screen and the parents' "free"
     * apps; [perApp] has each app's seconds (for the parents' app list). */
    class Usage(val total: Int, val front: String?, val perApp: Map<String, Int>)

    fun blocked(context: Context): Set<String> = prefs(context).getStringSet("blockedApps", emptySet()) ?: emptySet()

    fun free(context: Context): Set<String> = prefs(context).getStringSet("freeApps", emptySet()) ?: emptySet()

    /** The app that came to the front between [since] and [now]: a package, "" when the screen went off or the front
     * app left, null when nothing happened. Cheap enough to ask every two seconds. */
    fun recentFront(context: Context, since: Long, now: Long, current: String?): String? {
        val usage = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val events = usage.queryEvents(since - 1_000, now)
        val event = UsageEvents.Event()
        var result: String? = null
        var front = current
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> { front = event.packageName; result = front }
                UsageEvents.Event.ACTIVITY_PAUSED -> if (event.packageName == front) { front = null; result = "" }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE -> { front = null; result = "" }
            }
        }
        return result
    }

    /** Launcher apps on this device (package to label), without Hally itself. */
    fun launcherApps(context: Context): Map<String, String> {
        val pm = context.packageManager
        val list = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
        val result = LinkedHashMap<String, String>()
        for (info in list) {
            val pkg = info.activityInfo?.packageName ?: continue
            if (pkg == context.packageName || result.containsKey(pkg)) continue
            result[pkg] = info.loadLabel(pm)?.toString()?.take(80) ?: pkg
        }
        return result
    }

    /** The lock page covers the screen from now on. The app under it stays "resumed" for Android, so without this its
     * locked minutes would count as use and extra minutes from a parent would never open the lock again. */
    fun coverStarted(context: Context, now: Long) {
        val prefs = prefs(context)
        if (prefs.getLong("coverSince", 0L) == 0L) prefs.edit().putLong("coverSince", now).apply()
    }

    /** The lock page is gone: keep the covered stretch (today's only) so [measure] leaves it out. */
    fun coverEnded(context: Context, now: Long) {
        val prefs = prefs(context)
        val since = prefs.getLong("coverSince", 0L)
        if (since == 0L) return
        val kept = storedSpans(prefs, startOfToday()).toMutableList()
        if (now > since) kept.add(since to now)
        prefs.edit().remove("coverSince")
            .putString("covered", kept.takeLast(200).joinToString(";") { "${it.first}-${it.second}" }).apply()
    }

    /** Stretches since [midnight] when the lock page covered the screen, the open one included. */
    fun coveredSpans(context: Context, midnight: Long, now: Long = System.currentTimeMillis()): List<Pair<Long, Long>> {
        val prefs = prefs(context)
        val spans = storedSpans(prefs, midnight).toMutableList()
        val since = prefs.getLong("coverSince", 0L)
        if (since != 0L && now > since) spans.add(maxOf(since, midnight) to now)
        // Merged, so no stretch is taken off twice.
        val merged = ArrayList<Pair<Long, Long>>()
        for (s in spans.sortedBy { it.first }) {
            val last = merged.lastOrNull()
            if (last != null && s.first <= last.second) merged[merged.size - 1] = last.first to maxOf(last.second, s.second)
            else merged.add(s)
        }
        return merged
    }

    private fun storedSpans(prefs: SharedPreferences, midnight: Long) =
        (prefs.getString("covered", "") ?: "").split(';').mapNotNull { s ->
            val parts = s.split('-')
            val a = parts.getOrNull(0)?.toLongOrNull() ?: return@mapNotNull null
            val b = parts.getOrNull(1)?.toLongOrNull() ?: return@mapNotNull null
            if (b <= midnight || b <= a) null else maxOf(a, midnight) to b
        }

    private fun startOfToday() = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    fun measure(context: Context): Usage {
        val usage = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val now = System.currentTimeMillis()
        val midnight = startOfToday()
        val covered = coveredSpans(context, midnight, now)
        val home = context.packageManager.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)
            ?.activityInfo?.packageName
        // Hally itself, the system bars and the home screen don't count as screen time (the parents chose this on
        // 2026-12-07). Free apps (homework, a dictionary) don't count either.
        val ignored = setOfNotNull(context.packageName, "com.android.systemui", home) + free(context)
        val events = usage.queryEvents(midnight, now)
        val event = UsageEvents.Event()
        val openSince = HashMap<String, Long>()
        val perApp = HashMap<String, Long>()
        var total = 0L
        var front: String? = null
        // Time an app spent under the lock page is not use.
        fun add(p: String, from: Long, to: Long) {
            var ms = to - from
            for ((a, b) in covered) ms -= maxOf(0L, minOf(b, to) - maxOf(a, from))
            if (ms <= 0) return
            perApp[p] = (perApp[p] ?: 0L) + ms
            if (p !in ignored) total += ms
        }
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val pkg = event.packageName ?: continue
            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> {
                    openSince[pkg] = event.timeStamp
                    front = pkg
                }
                UsageEvents.Event.ACTIVITY_PAUSED, UsageEvents.Event.ACTIVITY_STOPPED -> {
                    val since = openSince.remove(pkg)
                    if (since != null) add(pkg, since, event.timeStamp)
                    if (front == pkg) front = null
                }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE -> {
                    // Screen off: whatever was open stops counting.
                    for ((p, since) in openSince) add(p, since, event.timeStamp)
                    openSince.clear()
                    front = null
                }
            }
        }
        for ((p, since) in openSince) add(p, since, now)
        return Usage((total / 1000).toInt(), front, perApp.mapValues { (it.value / 1000).toInt() })
    }
}

class ChildLockService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    // Reading today's usage events and asking the package and telecom services are binder calls that can take
    // seconds on a slow phone, so they run here and only the lock page is touched on the main thread.
    private val worker = Executors.newSingleThreadExecutor()
    private var overlay: View? = null
    private var lastReport = 0L
    private var lastReported = -1
    @Volatile private var lastApps = 0L

    // Every 2 seconds: which app is in front (a cheap look at the last seconds' events), so a blocked app or an app
    // opened over the lock page is covered at once. Today's full count every 15 seconds. Worker thread only.
    private val tick = object : Runnable {
        override fun run() {
            check()
            handler.postDelayed(this, 2_000)
        }
    }
    private var front: String? = null
    private var beneath: String? = null
    private var lastHome = 0L
    private var used = 0
    private var perApp: Map<String, Int> = emptyMap()
    private var lastFull = 0L
    private var lastLook = 0L
    // The launcher apps, read again every 5 minutes (io thread).
    private var apps: Map<String, String> = emptyMap()
    private var appsRead = 0L
    private var overlayMode: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!ChildLock.isEnabled(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        val notification = notification()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(tick)
        hideOverlay()
        ChildLock.coverEnded(this, System.currentTimeMillis())
        io.shutdownNow()
        worker.shutdownNow()
        super.onDestroy()
    }

    private fun check() {
        try {
            worker.execute {
                if (!ChildLock.hasUsageAccess(this)) return@execute
                val now = System.currentTimeMillis()
                if (now - lastFull >= 15_000) {
                    val usage = ChildLock.measure(this)
                    used = usage.total
                    front = usage.front
                    perApp = usage.perApp
                    lastFull = now
                } else {
                    ChildLock.recentFront(this, lastLook, now, front)?.let { front = it.ifEmpty { null } }
                }
                lastLook = now
                val inFront = front
                // The app a permission dialog belongs to: the last one in front before the dialog came up.
                if (inFront != null && inFront !in ChildLock.HIDES_OVERLAYS) beneath = inFront
                val prefs = ChildLock.prefs(this)
                val limit = ChildLock.limitMinutes(this)
                // The server also says "locked" when the parents' timer counted more than this device saw, and at
                // bedtime. It answers every 30 seconds, so extra minutes from a parent open the lock quickly.
                val serverLocked = prefs.getBoolean("locked", false)
                // Free plan: after its lock days this week the server says "lockPaused" and the device must not close
                // on its own count either (bedtime still locks through "locked").
                val paused = prefs.getBoolean("lockPaused", false)
                val locked = (!paused && limit >= 0 && used >= limit * 60) || serverLocked
                // A blocked app is covered at any time; when the time is up, everything but Hally, the phone and the
                // parents' free apps.
                val blockedApp = inFront?.takeIf { it in ChildLock.blocked(this) && !allowed(it) }
                val isFree = inFront != null && inFront in ChildLock.free(this)
                val guarded = inFront != null && inFront in ChildLock.GUARDED && !ChildLock.settingsOpen(this)
                val cover = when {
                    guarded -> "pin"
                    blockedApp != null -> "app:$blockedApp"
                    locked && !allowed(inFront) && !isFree -> "time"
                    else -> null
                }
                // A permission dialog hides the lock page. When it asks for an app that is locked or blocked right now
                // (not for Hally or a free app), leave it for the home screen; the dialog goes with its app and the
                // lock page shows again.
                val under = beneath
                val leave = inFront in ChildLock.HIDES_OVERLAYS && under != null &&
                    ((locked && !allowed(under) && under !in ChildLock.free(this)) || (under in ChildLock.blocked(this) && !allowed(under)))
                if (leave) goHome()
                val total = used
                val left = if (limit >= 0) limit * 60 - total else Int.MAX_VALUE
                val counts = perApp
                handler.post { enforce(total, locked, cover, left, limit, counts) }
            }
        } catch (_: RejectedExecutionException) {
            // The service is being destroyed.
        }
    }

    /** Main thread: show or hide the lock page, and report to the server when something changed. */
    private fun enforce(used: Int, locked: Boolean, cover: String?, left: Int, limit: Int, perApp: Map<String, Int>) {
        if (!ChildLock.isEnabled(this)) return
        val prefs = ChildLock.prefs(this)
        // Hally's own child screen reads this to count down live (MainActivity "used").
        prefs.edit().putInt("usedSeconds", used).putLong("usedAt", System.currentTimeMillis()).apply()
        if (cover != overlayMode) hideOverlay()
        when {
            cover == null -> {}
            cover.startsWith("app:") -> showAppOverlay(cover.removePrefix("app:"))
            cover == "pin" -> showPinOverlay()
            else -> showOverlay(used, prefs.getBoolean("bedtime", false))
        }
        val at = System.currentTimeMillis()
        if (cover != null && overlay != null) ChildLock.coverStarted(this, at) else ChildLock.coverEnded(this, at)
        if (!locked && left in 1..WARN_SECONDS) warnOnce(left, limit)

        val now = System.currentTimeMillis()
        if (now - lastReport >= (if (locked) 5_000 else 30_000) || (locked != prefs.getBoolean("locked", false)) || used - lastReported >= 300) {
            lastReport = now
            lastReported = used
            report(used, perApp)
        }
    }

    /** Sends the phone to the home screen (at most every 3 seconds). Hally may start this from the background because
     * it can draw over other apps. */
    private fun goHome() {
        val now = System.currentTimeMillis()
        if (now - lastHome < 3_000) return
        lastHome = now
        handler.post {
            try {
                startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (_: Exception) {
            }
        }
    }

    /** The phone app, emergency calls and Hally itself stay usable while locked. */
    private fun allowed(front: String?): Boolean {
        if (front == null) return false
        if (front == packageName) return true
        val dialer = (getSystemService(Context.TELECOM_SERVICE) as? TelecomManager)?.defaultDialerPackage
        return front == dialer || front.contains("emergency") || front == "com.android.phone" || front == "com.android.server.telecom"
    }

    private fun report(used: Int, perApp: Map<String, Int>) {
        val prefs = ChildLock.prefs(this)
        val token = prefs.getString("token", null) ?: return
        val base = prefs.getString("baseUrl", null) ?: return
        io.execute {
            // The app list every 30 seconds; the screen count more often while locked, so extra time opens quickly.
            val t = System.currentTimeMillis()
            if (t - lastApps >= 30_000) { lastApps = t; reportApps(base, token, perApp) }
            try {
                val conn = URL("${base.trimEnd('/')}/api/v1/child/screen").openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                conn.setRequestProperty("X-Hally-Child", token)
                conn.setRequestProperty("Idempotency-Key", UUID.randomUUID().toString())
                val codes = prefs.getString("codes", "[]") ?: "[]"
                conn.outputStream.use { it.write("{\"usedSeconds\":$used,\"codes\":$codes}".toByteArray()) }
                when (conn.responseCode) {
                    200 -> {
                        val body = JSONObject(conn.inputStream.bufferedReader().use { it.readText() })
                        ChildLock.saveScreen(this, body, codes)
                    }
                    // A parent unpaired this phone: stop locking it.
                    401 -> handler.post { ChildLock.stop(this) }
                }
                conn.disconnect()
            } catch (_: Exception) {
                // Offline: keep enforcing the last known limit.
            }
        }
    }

    /** "5 minutes left": once a day per limit, so new extra minutes can warn again. Shown by the device itself, so it
     * works offline too. */
    private fun warnOnce(left: Int, limit: Int) {
        val prefs = ChildLock.prefs(this)
        val key = "${Calendar.getInstance().get(Calendar.DAY_OF_YEAR)}:$limit"
        if (prefs.getString("warned", null) == key) return
        prefs.edit().putString("warned", key).apply()
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(ALERT_CHANNEL, getString(R.string.child_warn_channel), NotificationManager.IMPORTANCE_HIGH))
        }
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, ALERT_CHANNEL) else Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH)
        val minutes = ((left + 59) / 60).coerceAtLeast(1)
        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setColor(Color.parseColor("#B8743E"))
            .setContentTitle(resources.getQuantityString(R.plurals.child_warn_title, minutes, minutes))
            .setContentText(getString(R.string.child_warn_body))
            .setStyle(Notification.BigTextStyle().bigText(getString(R.string.child_warn_body)))
            .setAutoCancel(true)
            .build()
        try {
            manager.notify(WARN_NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // No notification permission: the lock still works.
        }
    }

    /** The launcher apps with today's seconds; the answer is the apps to block and the free ones (io thread). */
    private fun reportApps(base: String, token: String, perApp: Map<String, Int>) {
        try {
            val now = System.currentTimeMillis()
            if (apps.isEmpty() || now - appsRead >= 5 * 60_000) {
                apps = ChildLock.launcherApps(this)
                appsRead = now
            }
            val list = JSONArray()
            for ((pkg, label) in apps) {
                list.put(JSONObject().put("package", pkg).put("label", label).put("seconds", perApp[pkg] ?: 0))
            }
            val conn = URL("${base.trimEnd('/')}/api/v1/child/apps").openConnection() as HttpURLConnection
            conn.requestMethod = "POST"
            conn.connectTimeout = 10_000
            conn.readTimeout = 10_000
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setRequestProperty("X-Hally-Child", token)
            conn.setRequestProperty("Idempotency-Key", UUID.randomUUID().toString())
            conn.outputStream.use { it.write(JSONObject().put("apps", list).toString().toByteArray()) }
            if (conn.responseCode == 200) {
                val answer = JSONObject(conn.inputStream.bufferedReader().use { it.readText() })
                val rules = answer.getJSONArray("rules")
                val blocked = HashSet<String>()
                val free = HashSet<String>()
                for (i in 0 until rules.length()) {
                    val r = rules.getJSONObject(i)
                    when (r.optString("rule")) {
                        "Blocked" -> blocked.add(r.getString("package"))
                        "Free" -> free.add(r.getString("package"))
                    }
                }
                ChildLock.prefs(this).edit().putStringSet("blockedApps", blocked).putStringSet("freeApps", free).apply()
                answer.optJSONObject("web")?.let { ChildWebFilter.save(this, it) }
            }
            conn.disconnect()
        } catch (_: Exception) {
            // Offline: keep the last rules.
        }
    }

    /** Settings and the app installer ask for the parents' four-digit PIN (the same as "Ebeveyn çıkışı"). */
    private fun showPinOverlay() {
        if (overlay != null || !ChildLock.canDrawOverlays(this)) return
        val cherry = Color.parseColor("#AD5268")
        val typed = StringBuilder()
        val dots = lockText("○ ○ ○ ○", 28f, bold = true, color = cherry)
        val message = lockText(getString(R.string.child_pin_body), 15f)
        fun refresh() {
            dots.text = (0 until 4).joinToString(" ") { if (it < typed.length) "●" else "○" }
        }
        fun submit() {
            val pin = typed.toString()
            typed.clear()
            refresh()
            checkPin(pin) { ok, text ->
                if (ok) {
                    ChildLock.openSettings(this, 5)
                    hideOverlay()
                } else {
                    message.text = text
                }
            }
        }
        val grid = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        for (row in listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("", "0", "⌫"))) {
            val line = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
            for (key in row) {
                line.addView(Button(this).apply {
                    text = key
                    textSize = 22f
                    isEnabled = key.isNotEmpty()
                    background = GradientDrawable().apply { cornerRadius = dp(18).toFloat(); setColor(if (key.isEmpty()) Color.TRANSPARENT else Color.WHITE) }
                    setTextColor(Color.parseColor("#374B45"))
                    layoutParams = LinearLayout.LayoutParams(dp(84), dp(60)).apply { setMargins(dp(6), dp(6), dp(6), dp(6)) }
                    setOnClickListener {
                        when {
                            key == "⌫" -> if (typed.isNotEmpty()) typed.deleteCharAt(typed.length - 1)
                            typed.length < 4 -> typed.append(key)
                        }
                        refresh()
                        if (typed.length == 4) submit()
                    }
                })
            }
            grid.addView(line)
        }
        val view = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#F3E4E7"))
            setPadding(dp(28), dp(40), dp(28), dp(28))
            addView(lockText("🔒", 48f))
            addView(lockText(getString(R.string.child_pin_title), 26f, bold = true, color = cherry))
            addView(message)
            addView(dots)
            addView(grid)
            addView(lockButton(getString(R.string.child_app_back), false) {
                startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                hideOverlay()
            })
        }
        addOverlay(view, "pin")
    }

    /** Asks the server whether [pin] is the family's parent PIN; [done] runs on the main thread. */
    private fun checkPin(pin: String, done: (Boolean, String) -> Unit) {
        val prefs = ChildLock.prefs(this)
        val token = prefs.getString("token", null) ?: return
        val base = prefs.getString("baseUrl", null) ?: return
        io.execute {
            var ok = false
            var text = getString(R.string.child_pin_wrong)
            try {
                val conn = URL("${base.trimEnd('/')}/api/v1/child/pin-check").openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                conn.setRequestProperty("X-Hally-Child", token)
                conn.setRequestProperty("Idempotency-Key", UUID.randomUUID().toString())
                conn.outputStream.use { it.write(JSONObject().put("pin", pin).toString().toByteArray()) }
                val code = conn.responseCode
                ok = code == 204
                if (code == 422) {
                    val body = conn.errorStream?.bufferedReader()?.use { it.readText() } ?: ""
                    text = when {
                        body.contains("exit_blocked") -> getString(R.string.child_pin_blocked)
                        body.contains("exit_no_pin") -> getString(R.string.child_pin_none)
                        else -> getString(R.string.child_pin_wrong)
                    }
                }
                conn.disconnect()
            } catch (_: Exception) {
                text = getString(R.string.child_pin_offline)
            }
            handler.post { done(ok, text) }
        }
    }

    /** "Açılmasını iste": the parents get a yes/no request (io thread). */
    private fun askForApp(pkg: String) {
        val prefs = ChildLock.prefs(this)
        val token = prefs.getString("token", null) ?: return
        val base = prefs.getString("baseUrl", null) ?: return
        io.execute {
            try {
                val conn = URL("${base.trimEnd('/')}/api/v1/child/apps/ask").openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                conn.setRequestProperty("X-Hally-Child", token)
                conn.setRequestProperty("Idempotency-Key", UUID.randomUUID().toString())
                conn.outputStream.use { it.write(JSONObject().put("package", pkg).toString().toByteArray()) }
                conn.responseCode
                conn.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    private fun dp(v: Int) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    private fun lockText(value: String, size: Float, bold: Boolean = false, color: Int = Color.parseColor("#374B45")) = TextView(this).apply {
        this.text = value
        textSize = size
        gravity = Gravity.CENTER
        setTextColor(color)
        if (bold) setTypeface(typeface, Typeface.BOLD)
        setPadding(0, dp(6), 0, dp(6))
    }

    private fun lockButton(label: String, filled: Boolean, onClick: () -> Unit) = Button(this).apply {
        text = label
        isAllCaps = false
        textSize = 16f
        setTextColor(if (filled) Color.WHITE else Color.parseColor("#AD5268"))
        background = GradientDrawable().apply {
            cornerRadius = dp(28).toFloat()
            setColor(if (filled) Color.parseColor("#914057") else Color.WHITE)
        }
        setOnClickListener { onClick() }
        layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(56)).apply { topMargin = dp(10) }
    }

    /** "Bu uygulama kapalı" over an app the parents blocked. */
    private fun showAppOverlay(pkg: String) {
        if (overlay != null || !ChildLock.canDrawOverlays(this)) return
        val label = apps[pkg] ?: try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
        } catch (_: Exception) {
            pkg
        }
        val cherry = Color.parseColor("#AD5268")
        var asked: Button? = null
        val view = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#F3E4E7"))
            setPadding(dp(28), dp(48), dp(28), dp(36))
            try {
                addView(ImageView(this@ChildLockService).apply {
                    setImageDrawable(packageManager.getApplicationIcon(pkg))
                    layoutParams = LinearLayout.LayoutParams(dp(96), dp(96)).apply { bottomMargin = dp(16) }
                })
            } catch (_: Exception) {
            }
            addView(lockText(getString(R.string.child_app_blocked_title), 30f, bold = true, color = cherry))
            addView(lockText(getString(R.string.child_app_blocked_body, label), 17f))
            asked = lockButton(getString(R.string.child_app_ask), true) {
                askForApp(pkg)
                asked?.isEnabled = false
                asked?.text = getString(R.string.child_app_asked)
            }
            addView(asked)
            addView(lockButton(getString(R.string.child_app_back), false) {
                startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                hideOverlay()
            })
        }
        addOverlay(view, "app:$pkg")
    }

    private fun addOverlay(view: View, mode: String) {
        // Hide the status and navigation bars while the lock page is up (they come back for a moment on a swipe).
        @Suppress("DEPRECATION")
        view.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        @Suppress("DEPRECATION")
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_FULLSCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.OPAQUE,
        )
        try {
            (getSystemService(Context.WINDOW_SERVICE) as WindowManager).addView(view, params)
            overlay = view
            overlayMode = mode
        } catch (_: Exception) {
        }
    }

    private fun showOverlay(usedSeconds: Int, bedtime: Boolean) {
        if (overlay != null || !ChildLock.canDrawOverlays(this)) return
        val cherry = Color.parseColor("#AD5268")
        val minutes = usedSeconds / 60
        val used = if (minutes >= 60) {
            getString(R.string.child_lock_hours_minutes, minutes / 60, minutes % 60)
        } else {
            getString(R.string.child_lock_minutes, minutes)
        }
        val view = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#F3E4E7"))
            setPadding(dp(28), dp(48), dp(28), dp(36))
            addView(sleepingCherry())
            if (bedtime) {
                addView(lockText(getString(R.string.child_lock_bedtime_title), 34f, bold = true, color = cherry))
                addView(lockText(getString(R.string.child_lock_bedtime_body), 17f))
            } else {
                addView(lockText(getString(R.string.child_lock_title), 34f, bold = true, color = cherry))
                addView(lockText(getString(R.string.child_lock_used, used), 17f))
            }
            addView(lockText(getString(R.string.child_lock_hint), 14f, color = Color.parseColor("#5E6F63")))
            addView(lockButton(getString(R.string.child_lock_open), true) {
                // Hally's own lock page asks for time, buys it with cherries and calls the family. A fresh activity:
                // one that waited in the background could come back under a stuck start window, a blank screen.
                packageManager.getLaunchIntentForPackage(packageName)?.let {
                    it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                    startActivity(it)
                }
                hideOverlay()
            })
            addView(lockButton(getString(R.string.child_lock_emergency), false) {
                startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:112")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                hideOverlay()
            })
        }
        addOverlay(view, "time")
    }

    /** The same calm stop as Hally's own lock page: the cherry settles in on a white circle and dozes off, a "z"
     * floating up from it again and again. Still when the phone has animations turned off. */
    private fun sleepingCherry(): View {
        val circle = TextView(this).apply {
            text = "🍒"
            textSize = 44f
            gravity = Gravity.CENTER
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Color.WHITE) }
            layoutParams = FrameLayout.LayoutParams(dp(96), dp(96), Gravity.CENTER)
        }
        val z = TextView(this).apply {
            text = "z"
            textSize = 24f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(Color.parseColor("#7C6BA8"))
            alpha = 0f
            layoutParams = FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.END)
                .apply { topMargin = dp(14); marginEnd = dp(18) }
        }
        val box = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(140), dp(120)).apply { gravity = Gravity.CENTER_HORIZONTAL }
            addView(circle)
            addView(z)
        }
        if (Build.VERSION.SDK_INT < 26 || ValueAnimator.areAnimatorsEnabled()) {
            circle.scaleX = 0f
            circle.scaleY = 0f
            circle.animate().scaleX(1f).scaleY(1f).setDuration(720).setInterpolator(OvershootInterpolator()).start()
            ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 2_400
                startDelay = 640
                repeatCount = ValueAnimator.INFINITE
                addUpdateListener {
                    val t = it.animatedValue as Float
                    z.translationX = -dp(6) * t
                    z.translationY = -dp(22) * t
                    z.alpha = sin(PI * t).toFloat()
                }
                box.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
                    override fun onViewAttachedToWindow(v: View) {}
                    override fun onViewDetachedFromWindow(v: View) = cancel()
                })
                start()
            }
        } else {
            z.alpha = 1f
        }
        return box
    }

    private fun hideOverlay() {
        val view = overlay ?: return
        overlay = null
        overlayMode = null
        try {
            (getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(view)
        } catch (_: Exception) {
        }
    }

    private fun notification(): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.child_lock_channel), NotificationManager.IMPORTANCE_MIN))
        }
        val open = PendingIntent.getActivity(
            this, 0, packageManager.getLaunchIntentForPackage(packageName), PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        return builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(getString(R.string.child_lock_notice_title))
            .setContentText(getString(R.string.child_lock_notice_body))
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val CHANNEL = "hally_child_lock"
        private const val NOTIFICATION_ID = 4711
        private const val ALERT_CHANNEL = "hally_child_alerts"
        private const val WARN_NOTIFICATION_ID = 4712
        private const val WARN_SECONDS = 5 * 60
    }
}

/** Starts the lock again after a restart or an app update. */
class ChildLockBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!ChildLock.isEnabled(context)) return
        val service = Intent(context, ChildLockService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(service) else context.startService(service)
        } catch (_: Exception) {
        }
        try {
            if (ChildWebFilter.isEnabled(context) && ChildWebFilter.isPrepared(context)) ChildWebFilter.start(context)
        } catch (_: Exception) {
        }
    }
}
