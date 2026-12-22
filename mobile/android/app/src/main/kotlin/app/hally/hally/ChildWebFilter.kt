package app.hally.hally

import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import org.json.JSONObject
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.URL
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Child mode site filter: a local VPN that only carries name lookups (DNS). The phone's other traffic goes out as
 * usual and is never seen. A lookup for a blocked site gets "no such site"; with the safe filter on, the rest goes to
 * a family DNS resolver that also refuses adult, gambling and malware sites, and Google and YouTube get their safe
 * search addresses. Nothing about the lookups is stored or sent to Hally.
 */
object ChildWebFilter {
    private const val PREFS = "hally_child_web"

    /** The VPN's own address and its DNS server address; only the latter is routed into the VPN. */
    const val ADDRESS = "10.111.222.1"
    const val DNS = "10.111.222.2"

    /** Cloudflare for Families (malware + adult content) and the plain resolver. */
    const val SAFE_UPSTREAM = "1.1.1.3"
    const val PLAIN_UPSTREAM = "1.1.1.1"

    /** What a phone needs even with "only the sites I allow": Hally itself, Google sign-in, push and updates. */
    val ESSENTIAL = listOf(
        "lusnikaapps.com", "googleapis.com", "gstatic.com", "google.com", "googleusercontent.com", "firebaseio.com",
        "firebaseinstallations.googleapis.com", "android.com", "gvt1.com", "gvt2.com", "ggpht.com", "app-measurement.com",
        "googlevideo.com", "time.android.com",
    )

    /**
     * A site's apps and players use more names than the one a parent types: the YouTube app talks to
     * youtubei.googleapis.com and streams from googlevideo.com, never asking for youtube.com. Blocking the key also
     * blocks these.
     */
    val RELATED = mapOf(
        "youtube.com" to listOf(
            "youtu.be", "yt.be", "youtube-nocookie.com", "ytimg.com", "googlevideo.com", "youtubei.googleapis.com",
            "youtube.googleapis.com", "youtubeembeddedplayer.googleapis.com", "yt3.ggpht.com", "youtube.googleusercontent.com",
        ),
        "tiktok.com" to listOf("tiktokv.com", "tiktokcdn.com", "tiktokcdn-us.com", "tiktokv.us", "byteoversea.com", "ibytedtos.com", "musical.ly"),
        "instagram.com" to listOf("cdninstagram.com", "instagr.am", "ig.me"),
        "facebook.com" to listOf("fb.com", "fbcdn.net", "facebook.net", "fb.me", "messenger.com"),
        "twitter.com" to listOf("x.com", "twimg.com", "t.co"),
        "x.com" to listOf("twitter.com", "twimg.com", "t.co"),
        "twitch.tv" to listOf("ttvnw.net", "jtvnw.net", "twitchcdn.net"),
        "roblox.com" to listOf("rbxcdn.com", "roblox.cn"),
        "discord.com" to listOf("discord.gg", "discordapp.com", "discordapp.net", "discord.media"),
    )

    /**
     * Encrypted DNS (DNS over HTTPS) inside a browser would skip this filter. "No such site" for these names makes
     * Chrome, Firefox and Edge fall back to the phone's DNS, which is this filter. use-application-dns.net is
     * Firefox's own signal to turn its automatic encrypted DNS off.
     */
    val ENCRYPTED_DNS = listOf(
        "use-application-dns.net", "dns.google", "dns.google.com", "cloudflare-dns.com", "one.one.one.one",
        "dns.quad9.net", "dns9.quad9.net", "dns10.quad9.net", "dns11.quad9.net", "doh.opendns.com", "doh.familyshield.opendns.com",
        "dns.adguard.com", "dns.adguard-dns.com", "dns-family.adguard.com", "family.adguard-dns.com", "dns.nextdns.io",
        "doh.cleanbrowsing.org", "doh.mullvad.net", "dns.mullvad.net", "doh.dns.sb", "dns.controld.com", "freedns.controld.com",
        "doh.libredns.gr", "dns.alidns.com", "doh.pub", "dns.yandex.ru", "chrome.cloudflare-dns.com", "mozilla.cloudflare-dns.com",
    )

    /** Safe search: these names get the addresses of the safe search hosts. */
    val SAFE_SEARCH = mapOf(
        "www.google.com" to "forcesafesearch.google.com",
        "google.com" to "forcesafesearch.google.com",
        "www.google.com.tr" to "forcesafesearch.google.com",
        "google.com.tr" to "forcesafesearch.google.com",
        "www.bing.com" to "strict.bing.com",
        "duckduckgo.com" to "safe.duckduckgo.com",
        "www.youtube.com" to "restrict.youtube.com",
        "m.youtube.com" to "restrict.youtube.com",
        "youtube.com" to "restrict.youtube.com",
        "youtubei.googleapis.com" to "restrict.youtube.com",
        "youtube.googleapis.com" to "restrict.youtube.com",
        "www.youtube-nocookie.com" to "restrict.youtube.com",
    )

    fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Saves the parents' rules (from the server's answer to the apps report). */
    fun save(context: Context, web: JSONObject) {
        fun list(name: String): Set<String> {
            val a = web.optJSONArray(name) ?: return emptySet()
            return (0 until a.length()).map { a.getString(it) }.toSet()
        }
        prefs(context).edit()
            .putBoolean("safe", web.optBoolean("safe", true))
            .putBoolean("allowListOnly", web.optBoolean("allowListOnly", false))
            .putStringSet("blocked", list("blocked"))
            .putStringSet("allowed", list("allowed"))
            .apply()
    }

    fun isEnabled(context: Context) = prefs(context).getBoolean("enabled", false)

    /** Whether the person already said yes to Hally's VPN (else [VpnService.prepare] gives the system dialog). */
    fun isPrepared(context: Context) = VpnService.prepare(context) == null

    fun start(context: Context) {
        prefs(context).edit().putBoolean("enabled", true).apply()
        context.startService(Intent(context, ChildWebFilterService::class.java))
    }

    fun stop(context: Context) {
        prefs(context).edit().putBoolean("enabled", false).apply()
        context.startService(Intent(context, ChildWebFilterService::class.java).setAction(ChildWebFilterService.STOP))
    }

    /** "youtube.com" covers "m.youtube.com" too. */
    fun matches(name: String, domains: Collection<String>) = domains.any { name == it || name.endsWith(".$it") }

    /** The parents' blocked sites plus the names their apps use ([RELATED]). "www.youtube.com" counts as youtube.com. */
    fun withRelated(blocked: Collection<String>): Set<String> {
        val out = HashSet<String>()
        for (raw in blocked) {
            val d = raw.lowercase().trim().trimEnd('.').removePrefix("www.")
            if (d.isEmpty()) continue
            out.add(d)
            RELATED[d]?.let { out.addAll(it) }
        }
        return out
    }

    /** True: the answer is "no such site". */
    fun blocked(context: Context, name: String): Boolean {
        val p = prefs(context)
        val n = name.lowercase().trimEnd('.')
        if (matches(n, ENCRYPTED_DNS)) return true
        if (matches(n, withRelated(p.getStringSet("blocked", emptySet()) ?: emptySet()))) return true
        if (p.getBoolean("allowListOnly", false)) {
            val allowed = (p.getStringSet("allowed", emptySet()) ?: emptySet()) + ESSENTIAL
            return !matches(n, allowed)
        }
        return false
    }

    fun safe(context: Context) = prefs(context).getBoolean("safe", true)

    /** Tells the parents that a protection went off on this device (best effort, own thread). */
    fun reportOff(context: Context, what: String) {
        val lock = ChildLock.prefs(context)
        val token = lock.getString("token", null) ?: return
        val base = lock.getString("baseUrl", null) ?: return
        Executors.newSingleThreadExecutor().execute {
            try {
                val conn = URL("${base.trimEnd('/')}/api/v1/child/protection-off").openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                conn.setRequestProperty("X-Hally-Child", token)
                conn.setRequestProperty("Idempotency-Key", UUID.randomUUID().toString())
                conn.outputStream.use { it.write(JSONObject().put("what", what).toString().toByteArray()) }
                conn.responseCode
                conn.disconnect()
            } catch (_: Exception) {
            }
        }
    }
}

/** The DNS-only VPN (see [ChildWebFilter]). */
class ChildWebFilterService : VpnService() {
    private var tun: ParcelFileDescriptor? = null
    private var thread: Thread? = null
    private val lookups = Executors.newFixedThreadPool(4)
    @Volatile private var running = false

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP || !ChildWebFilter.isEnabled(this)) {
            shutdown()
            stopSelf()
            return START_NOT_STICKY
        }
        if (tun == null) establish()
        return START_STICKY
    }

    private fun establish() {
        val builder = Builder()
            .setSession(getString(R.string.child_web_session))
            .addAddress(ChildWebFilter.ADDRESS, 32)
            .addDnsServer(ChildWebFilter.DNS)
            // Only the DNS server's address goes through the VPN: everything else uses the normal network.
            .addRoute(ChildWebFilter.DNS, 32)
            .setBlocking(true)
        if (Build.VERSION.SDK_INT >= 29) builder.setMetered(false)
        tun = try { builder.establish() } catch (_: Exception) { null }
        val fd = tun ?: return
        running = true
        thread = Thread({ loop(fd) }, "hally-dns").apply { start() }
    }

    private fun loop(fd: ParcelFileDescriptor) {
        val input = FileInputStream(fd.fileDescriptor)
        val output = FileOutputStream(fd.fileDescriptor)
        val buffer = ByteArray(32767)
        while (running) {
            val length = try { input.read(buffer) } catch (_: Exception) { break }
            if (length <= 0) continue
            val packet = buffer.copyOf(length)
            lookups.execute {
                val reply = try { answer(packet) } catch (_: Exception) { null }
                if (reply != null) synchronized(output) { try { output.write(reply) } catch (_: Exception) {} }
            }
        }
    }

    /** IPv4 + UDP to port 53 in, the reply packet out (null: drop). */
    private fun answer(packet: ByteArray): ByteArray? {
        val ip = Dns.Ipv4Udp.parse(packet) ?: return null
        if (ip.dstPort != 53) return null
        val query = ip.payload
        val name = Dns.questionName(query) ?: return null
        val response = when {
            ChildWebFilter.blocked(this, name) -> Dns.nxdomain(query)
            ChildWebFilter.safe(this) && ChildWebFilter.SAFE_SEARCH.containsKey(name.lowercase()) ->
                safeSearch(query, ChildWebFilter.SAFE_SEARCH.getValue(name.lowercase())) ?: forward(query)
            else -> forward(query)
        } ?: return null
        return ip.reply(response)
    }

    private fun forward(query: ByteArray): ByteArray? {
        val upstream = if (ChildWebFilter.safe(this)) ChildWebFilter.SAFE_UPSTREAM else ChildWebFilter.PLAIN_UPSTREAM
        DatagramSocket().use { socket ->
            // The lookup itself must leave through the normal network, not back into this VPN.
            protect(socket)
            socket.soTimeout = 5_000
            socket.send(DatagramPacket(query, query.size, InetAddress.getByName(upstream), 53))
            val buf = ByteArray(4096)
            val p = DatagramPacket(buf, buf.size)
            socket.receive(p)
            return buf.copyOf(p.length)
        }
    }

    /** Answers an A lookup for [query]'s name with the addresses of [host] (safe search). */
    private fun safeSearch(query: ByteArray, host: String): ByteArray? {
        if (Dns.questionType(query) != 1) return Dns.empty(query) // Only IPv4: AAAA gets no answer, so IPv4 is used.
        val addresses = try {
            protectedLookup(host)
        } catch (_: Exception) {
            return null
        }
        if (addresses.isEmpty()) return null
        return Dns.aAnswer(query, addresses)
    }

    private fun protectedLookup(host: String): List<ByteArray> {
        val reply = forward(Dns.aQuery(host)) ?: return emptyList()
        return Dns.aRecords(reply)
    }

    override fun onRevoke() {
        // The person turned the VPN off in Settings (or another VPN took over): tell the parents.
        if (ChildWebFilter.isEnabled(this)) ChildWebFilter.reportOff(this, "web")
        shutdown()
        super.onRevoke()
    }

    override fun onDestroy() {
        shutdown()
        lookups.shutdownNow()
        super.onDestroy()
    }

    private fun shutdown() {
        running = false
        try { tun?.close() } catch (_: Exception) {}
        tun = null
        thread?.interrupt()
        thread = null
    }

    companion object {
        const val STOP = "app.hally.hally.STOP_WEB_FILTER"
    }
}

/** Just enough DNS and IPv4/UDP to read a question and write an answer. */
object Dns {
    class Ipv4Udp(private val packet: ByteArray, private val headerLength: Int, val dstPort: Int, val payload: ByteArray) {
        /** The same addresses and ports, reversed, around [dns]. */
        fun reply(dns: ByteArray): ByteArray {
            val total = 20 + 8 + dns.size
            val out = ByteArray(total)
            out[0] = 0x45
            out[2] = (total shr 8).toByte(); out[3] = total.toByte()
            out[6] = 0x40 // don't fragment
            out[8] = 64 // TTL
            out[9] = 17 // UDP
            System.arraycopy(packet, 16, out, 12, 4) // source = the query's destination
            System.arraycopy(packet, 12, out, 16, 4)
            val sum = checksum(out, 0, 20)
            out[10] = (sum shr 8).toByte(); out[11] = sum.toByte()
            // UDP: ports swapped, length, checksum 0 (allowed for IPv4).
            out[20] = packet[headerLength + 2]; out[21] = packet[headerLength + 3]
            out[22] = packet[headerLength]; out[23] = packet[headerLength + 1]
            val udpLength = 8 + dns.size
            out[24] = (udpLength shr 8).toByte(); out[25] = udpLength.toByte()
            System.arraycopy(dns, 0, out, 28, dns.size)
            return out
        }

        companion object {
            fun parse(p: ByteArray): Ipv4Udp? {
                if (p.size < 28 || (p[0].toInt() shr 4) != 4 || p[9].toInt() != 17) return null
                val ihl = (p[0].toInt() and 0x0f) * 4
                if (p.size < ihl + 8) return null
                val dst = ((p[ihl + 2].toInt() and 0xff) shl 8) or (p[ihl + 3].toInt() and 0xff)
                val udpLength = ((p[ihl + 4].toInt() and 0xff) shl 8) or (p[ihl + 5].toInt() and 0xff)
                val end = minOf(p.size, ihl + udpLength)
                if (end <= ihl + 8) return null
                return Ipv4Udp(p, ihl, dst, p.copyOfRange(ihl + 8, end))
            }
        }
    }

    fun checksum(b: ByteArray, offset: Int, length: Int): Int {
        var sum = 0
        var i = offset
        while (i < offset + length - 1) {
            sum += ((b[i].toInt() and 0xff) shl 8) or (b[i + 1].toInt() and 0xff)
            i += 2
        }
        while (sum shr 16 != 0) sum = (sum and 0xffff) + (sum shr 16)
        return sum.inv() and 0xffff
    }

    /** The end of the question's name (index after the zero byte), or -1. */
    private fun nameEnd(q: ByteArray, start: Int = 12): Int {
        var i = start
        while (i < q.size) {
            val len = q[i].toInt() and 0xff
            if (len == 0) return i + 1
            if (len and 0xc0 == 0xc0) return i + 2
            i += len + 1
        }
        return -1
    }

    fun questionName(q: ByteArray): String? {
        if (q.size < 17) return null
        val parts = ArrayList<String>()
        var i = 12
        while (i < q.size) {
            val len = q[i].toInt() and 0xff
            if (len == 0) break
            if (len and 0xc0 != 0 || i + 1 + len > q.size) return null
            parts.add(String(q, i + 1, len, Charsets.US_ASCII))
            i += len + 1
        }
        return parts.joinToString(".")
    }

    fun questionType(q: ByteArray): Int {
        val end = nameEnd(q)
        if (end < 0 || end + 2 > q.size) return -1
        return ((q[end].toInt() and 0xff) shl 8) or (q[end + 1].toInt() and 0xff)
    }

    /** Header + question only, with the response flags and [rcode]. */
    private fun header(q: ByteArray, rcode: Int, answers: Int): ByteArray {
        val end = nameEnd(q) + 4
        val out = q.copyOf(end)
        out[2] = (0x80 or (q[2].toInt() and 0x01)).toByte() // QR + keep RD
        out[3] = (0x80 or rcode).toByte() // RA + rcode
        out[4] = 0; out[5] = 1 // one question
        out[6] = (answers shr 8).toByte(); out[7] = answers.toByte()
        out[8] = 0; out[9] = 0; out[10] = 0; out[11] = 0
        return out
    }

    fun nxdomain(q: ByteArray) = header(q, 3, 0)

    fun empty(q: ByteArray) = header(q, 0, 0)

    fun aAnswer(q: ByteArray, addresses: List<ByteArray>): ByteArray {
        val head = header(q, 0, addresses.size)
        val out = java.io.ByteArrayOutputStream()
        out.write(head)
        for (a in addresses) {
            out.write(byteArrayOf(0xc0.toByte(), 12, 0, 1, 0, 1, 0, 0, 0x01, 0x2c, 0, 4)) // name ptr, A, IN, TTL 300, len 4
            out.write(a)
        }
        return out.toByteArray()
    }

    fun aQuery(host: String): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val id = (Math.random() * 65535).toInt()
        out.write(byteArrayOf((id shr 8).toByte(), id.toByte(), 1, 0, 0, 1, 0, 0, 0, 0, 0, 0))
        for (part in host.split('.')) {
            out.write(part.length)
            out.write(part.toByteArray(Charsets.US_ASCII))
        }
        out.write(byteArrayOf(0, 0, 1, 0, 1))
        return out.toByteArray()
    }

    /** The IPv4 addresses in a response's answers (CNAMEs skipped). */
    fun aRecords(r: ByteArray): List<ByteArray> {
        if (r.size < 12) return emptyList()
        val answers = ((r[6].toInt() and 0xff) shl 8) or (r[7].toInt() and 0xff)
        var i = nameEnd(r) + 4
        val result = ArrayList<ByteArray>()
        repeat(answers) {
            if (i < 0 || i >= r.size) return result
            i = nameEnd(r, i)
            if (i < 0 || i + 10 > r.size) return result
            val type = ((r[i].toInt() and 0xff) shl 8) or (r[i + 1].toInt() and 0xff)
            val len = ((r[i + 8].toInt() and 0xff) shl 8) or (r[i + 9].toInt() and 0xff)
            if (type == 1 && len == 4 && i + 14 <= r.size) result.add(r.copyOfRange(i + 10, i + 14))
            i += 10 + len
        }
        return result
    }
}

/**
 * Uninstall protection: while Hally is an active device admin it can't be uninstalled; turning that off is in the
 * phone's Settings, which child mode covers with the parents' PIN. If it is turned off anyway, the parents hear it.
 */
class ChildAdminReceiver : DeviceAdminReceiver() {
    override fun onDisableRequested(context: Context, intent: Intent): CharSequence =
        context.getString(R.string.child_admin_disable_warning)

    override fun onDisabled(context: Context, intent: Intent) {
        if (ChildLock.isEnabled(context)) ChildWebFilter.reportOff(context, "admin")
    }

    companion object {
        fun component(context: Context) = ComponentName(context, ChildAdminReceiver::class.java)

        fun isActive(context: Context) =
            (context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager).isAdminActive(component(context))

        fun requestIntent(context: Context) = Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
            .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, component(context))
            .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION, context.getString(R.string.child_admin_explanation))

        /** Leaving child mode removes the protection, so Hally can be uninstalled again. */
        fun remove(context: Context) {
            try {
                if (isActive(context)) {
                    (context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager).removeActiveAdmin(component(context))
                }
            } catch (_: Exception) {
            }
        }
    }
}
