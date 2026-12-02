package com.navinjournal.navin_journal_consumer

import android.app.Activity
import android.os.SystemClock
import com.google.android.gms.tasks.Tasks
import com.google.firebase.auth.FirebaseAuth
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.URL
import java.net.URI
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import javax.net.ssl.HttpsURLConnection
import org.json.JSONObject

/** Created exclusively by trusted native host after durable binding, consent
 * and unlock validation. Not a token and not accepted from Dart. */
internal data class CloudNativeLease(
    val id: String, val project: String, val uid: String, val subject: String,
    val vaultId: String, val epoch: Int, val expiresElapsedMs: Long
)

/** Fixture-only bridge. No registration in MainActivity yet.
 * Gate must be thread-safe and fail closed on lock, erase, restore,
 * consent withdrawal, activity lifecycle or identity generation change.
 * Native owner must detach on those transitions. No retries or background
 * scheduler. HTTPS requests use platform TLS and default hostname checks.
 */
internal class CloudHttpsBridge(
    private val activity: Activity, messenger: BinaryMessenger,
    private val auth: FirebaseAuth, origin: String,
    private val lease: CloudNativeLease, private val gate: () -> Boolean
) {
    private val endpoint = URI(origin)
    private val channel = MethodChannel(messenger, "navin_journal/cloud_https_qa_v1")
    private val executor = Executors.newSingleThreadExecutor()
    private val timer = Executors.newSingleThreadScheduledExecutor()
    private val closed = AtomicBoolean(false)
    private val busy = AtomicBoolean(false)
    private val active = AtomicReference<HttpsURLConnection?>(null)
    private val accountListener = FirebaseAuth.AuthStateListener { if (!current()) close() }
    private val routes = setOf("/v1/commit", "/v1/lookup", "/v1/feed")
    private val backupRoutes = setOf("/v1/backup/reserve", "/v1/backup/lookup", "/v1/backup/finalize", "/v1/backup/history")
    private val backupPart = Regex("^/v1/backup/([a-f0-9]{32})/([1-9][0-9]{0,9})/([a-f0-9]{32})/([a-f0-9]{64})/part-0(0[0-9]|1[0-9]|2[0-5])$")
    private val maxPart = 4 * 1024 * 1024
    private val maxJson = 400 * 1024
    private val timeoutMs = 30000L

    init {
        require(endpoint.scheme == "https" && endpoint.host != null &&
            endpoint.userInfo == null && endpoint.port == -1 &&
            endpoint.rawQuery == null && endpoint.rawFragment == null &&
            endpoint.rawPath.isNullOrEmpty())
        require(Regex("[a-f0-9]{32}").matches(lease.id) &&
            lease.uid.isNotBlank() && lease.subject.isNotBlank() &&
            Regex("[a-f0-9]{32}").matches(lease.vaultId) && lease.epoch > 0 &&
            lease.project == auth.app.options.projectId &&
            lease.expiresElapsedMs > SystemClock.elapsedRealtime() &&
            lease.expiresElapsedMs - SystemClock.elapsedRealtime() <= 120000L)
        auth.addAuthStateListener(accountListener)
        channel.setMethodCallHandler { call, reply ->
            val id = try { call.argument<String>("leaseId") } catch (_: Exception) { null }
            if (call.method == "isCurrent") {
                reply.success(id == lease.id && current()); return@setMethodCallHandler
            }
            if (call.method !in setOf("post", "backupPut", "backupGet")) { reply.notImplemented(); return@setMethodCallHandler }
            try {
                val path = call.argument<String>("path") ?: throw IllegalArgumentException()
                val body = call.argument<ByteArray>("body") ?: throw IllegalArgumentException()
                val limit = call.argument<Int>("maxResponseBytes") ?: throw IllegalArgumentException()
                require(id == lease.id && current())
                val method = when (call.method) {
                    "post" -> {
                        require(path in routes || path in backupRoutes)
                        require(body.size in 1..(if (path in backupRoutes) 16384 else maxJson))
                        require(limit in 1..(if (path == "/v1/feed") maxJson else if (path == "/v1/backup/history") 16384 else 4096))
                        require(requestScope(path, body))
                        "POST"
                    }
                    "backupPut" -> {
                        require(partScope(path) && body.size in 1..maxPart && limit in 1..4096)
                        "PUT"
                    }
                    "backupGet" -> {
                        require(partScope(path) && body.isEmpty() && limit in 1..maxPart)
                        "GET"
                    }
                    else -> throw IllegalArgumentException()
                }
                require(busy.compareAndSet(false, true))
                val owned = body.copyOf()
                try {
                    executor.execute { runRequest(method, path, owned, limit, reply) }
                } catch (_: Exception) {
                    owned.fill(0); busy.set(false); reject(reply)
                }
            } catch (_: Exception) { reject(reply) }
        }
    }

    // Native scope fence in addition to server enrollment authorization.
    // Only inspect routing fields; never decode encrypted journal content.
    private fun partScope(path: String): Boolean {
        val match = backupPart.matchEntire(path) ?: return false
        return match.groupValues[1] == lease.vaultId &&
            match.groupValues[2] == lease.epoch.toString()
    }

    private fun requestScope(path: String, body: ByteArray): Boolean = try {
        val input = JSONObject(body.toString(Charsets.UTF_8))
        val header = if (path == "/v1/feed" || path in backupRoutes) input else input.getJSONObject("header")
        val epoch = header.get("epoch")
        header.get("vault") == lease.vaultId &&
            epoch is Number && epoch.toDouble() == lease.epoch.toDouble() &&
            (path == "/v1/feed" || path == "/v1/backup/history" ||
                (path in backupRoutes && header.get("format") == "NJR-BACKUP-POINT-1") ||
                (path in routes && header.get("format") == "NJR-CLOUD-OP-1" &&
                    header.getJSONArray("objects").length() == 0))
    } catch (_: Exception) { false }

    private fun current(): Boolean = try {
        val user = auth.currentUser
        !closed.get() && gate() && SystemClock.elapsedRealtime() < lease.expiresElapsedMs &&
            user != null && user.uid == lease.uid && !user.isAnonymous && user.isEmailVerified &&
            user.providerData.singleOrNull { it.providerId == "google.com" }?.uid == lease.subject
    } catch (_: Exception) { false }

    private fun reject(reply: MethodChannel.Result) {
        reply.error("CLOUD_UNAVAILABLE", "Cloud operation not confirmed", null)
    }

    private fun runRequest(method: String, path: String, body: ByteArray, limit: Int, reply: MethodChannel.Result) {
        val expired = AtomicBoolean(false)
        val deadline = SystemClock.elapsedRealtime() + timeoutMs
        var response: ByteArray? = null
        var connection: HttpsURLConnection? = null
        var alarm: java.util.concurrent.ScheduledFuture<*>? = null
        try {
            alarm = timer.schedule({
                expired.set(true)
                active.get()?.disconnect()
            }, timeoutMs, TimeUnit.MILLISECONDS)
            fun check() {
                require(current() && !expired.get() && SystemClock.elapsedRealtime() < deadline)
            }
            check()
            val user = auth.currentUser ?: throw IllegalStateException()
            val result = Tasks.await(user.getIdToken(true), 10, TimeUnit.SECONDS)
            val token = result.token ?: throw IllegalStateException()
            val claims = result.claims
            val provider = claims["firebase"] as? Map<*, *>
            require(token.length in 1..8185 && Regex("[A-Za-z0-9_.-]+").matches(token) &&
                claims["sub"] == lease.uid && claims["aud"] == lease.project &&
                claims["iss"] == "https://securetoken.google.com/" + lease.project &&
                claims["role"] == "authenticated" && claims["email_verified"] == true &&
                provider?.get("sign_in_provider") == "google.com")
            check()
            val c = URL(endpoint.toString() + path).openConnection() as HttpsURLConnection
            connection = c; active.set(c)
            c.instanceFollowRedirects = false
            c.useCaches = false
            c.connectTimeout = 10000
            c.readTimeout = 10000
            c.requestMethod = method
            val responseType = if (method == "GET") "application/octet-stream" else "application/json"
            c.setRequestProperty("Authorization", "Bearer " + token)
            if (method != "GET") {
                c.doOutput = true
                c.setFixedLengthStreamingMode(body.size)
                c.setRequestProperty("Content-Type", if (method == "PUT") "application/octet-stream" else "application/json")
            }
            c.setRequestProperty("Accept", responseType)
            c.setRequestProperty("Accept-Encoding", "identity")
            c.setRequestProperty("Cache-Control", "no-store")
            check()
            if (method != "GET") c.outputStream.use { it.write(body); it.flush() }
            check()
            require(c.responseCode == 200)
            require(c.contentType?.substringBefore(';')?.trim()?.lowercase() == responseType)
            require(c.contentEncoding == null || c.contentEncoding == "identity")
            val length = c.getHeaderField("Content-Length")
            if (length != null) require(length.toLong() in 1L..limit.toLong())
            val buffer = ByteArray(8192)
            val output = ByteArrayOutputStream()
            try {
                c.inputStream.use { input ->
                    while (true) {
                        check()
                        val n = input.read(buffer)
                        if (n < 0) break
                        require(n > 0 && output.size() + n <= limit)
                        output.write(buffer, 0, n)
                    }
                }
                response = output.toByteArray()
                require(response!!.isNotEmpty() && (length == null || response!!.size.toLong() == length.toLong()))
                if (method == "GET") require(response!!.size == limit)
                check()
            } finally { buffer.fill(0); output.reset() }
        } catch (_: Exception) {
            response?.fill(0); response = null
        } finally {
            alarm?.cancel(false)
            active.compareAndSet(connection, null)
            connection?.disconnect()
            body.fill(0)
        }
        val bytes = response
        activity.runOnUiThread {
            try {
                if (bytes != null && current() && !expired.get() &&
                    SystemClock.elapsedRealtime() < deadline) reply.success(bytes)
                else reject(reply)
            } finally {
                // MethodChannel encodes synchronously before returning.
                bytes?.fill(0); busy.set(false)
            }
        }
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        auth.removeAuthStateListener(accountListener)
        channel.setMethodCallHandler(null)
        active.getAndSet(null)?.disconnect()
        // Do not discard a queued request: it owns a copied body and a
        // pending MethodChannel reply. Let it enter runRequest, fail closed
        // on the closed gate (or stopped timer), wipe and reject exactly once.
        executor.shutdown(); timer.shutdownNow()
    }
}
