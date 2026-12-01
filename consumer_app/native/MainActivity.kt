package com.navinjournal.navin_journal_consumer

import android.app.Activity
import android.content.Intent
import android.net.Uri
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import com.navinjournal.security.spike.AndroidKeystoreKeyProtector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.GeneralSecurityException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/** Consumer QA host: no diagnostic channels, no plaintext key fallback.
 * Native compilation and hardware security gates remain pending. */
class MainActivity : FlutterActivity() {
    private val protector by lazy { AndroidKeystoreKeyProtector() }
    private val executor = Executors.newSingleThreadExecutor()
    private val handler = Handler(Looper.getMainLooper())
    private var keyChannel: MethodChannel? = null
    private var storageChannel: MethodChannel? = null
    private var preferencesChannel: MethodChannel? = null
    private var backupChannel: MethodChannel? = null
    private var pendingDocument: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null
    private var pendingCode: Int = 0
    private val maxArchive = 12 * 1024 * 1024
    private val createDocument = 8301
    private val openDocument = 8302

    private fun startDocument(call: MethodCall, result: MethodChannel.Result) {
        if (pendingDocument != null) {
            result.error("BUSY", "Another document operation is active", null)
            return
        }
        val writing = call.method == "write"
        val payload = if (writing) call.arguments as? ByteArray else null
        if (writing && (payload == null || payload.isEmpty() || payload.size > maxArchive)) {
            result.error("ARCHIVE_INVALID", "Archive size not supported", null)
            return
        }
        pendingDocument = result
        pendingBytes = payload?.copyOf()
        pendingCode = if (writing) createDocument else openDocument
        val intent = Intent(if (writing) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(if (writing) "application/octet-stream" else "*/*")
        if (writing) intent.putExtra(Intent.EXTRA_TITLE, "Navin-Journal.njr")
        try {
            startActivityForResult(intent, pendingCode)
        } catch (_: Exception) {
            pendingBytes?.fill(0)
            pendingBytes = null
            pendingDocument = null
            pendingCode = 0
            result.error("PICKER_UNAVAILABLE", "Document picker unavailable", null)
        }
    }

    private fun readDocument(uri: Uri): ByteArray {
        val out = ByteArrayOutputStream()
        contentResolver.openInputStream(uri)?.use { input ->
            val buffer = ByteArray(32768)
            try {
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    if (n == 0) throw IllegalStateException("Empty read")
                    if (out.size().toLong() + n > maxArchive) throw IllegalArgumentException("Too large")
                    out.write(buffer, 0, n)
                }
            } finally { buffer.fill(0) }
        } ?: throw IllegalStateException("Document unavailable")
        if (out.size() == 0) throw IllegalArgumentException("Empty document")
        return out.toByteArray()
    }

    private fun writeVerified(uri: Uri, payload: ByteArray): Boolean {
        val digest = MessageDigest.getInstance("SHA-256")
        val expected = digest.digest(payload)
        contentResolver.openOutputStream(uri, "wt")?.use { output ->
            output.write(payload)
            output.flush()
        } ?: return false
        var count = 0L
        contentResolver.openInputStream(uri)?.use { input ->
            val buffer = ByteArray(32768)
            try {
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    if (n == 0) return false
                    count += n
                    if (count > payload.size) return false
                    digest.update(buffer, 0, n)
                }
            } finally { buffer.fill(0) }
        } ?: return false
        return count == payload.size.toLong() && MessageDigest.isEqual(expected, digest.digest())
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != pendingCode) return
        val reply = pendingDocument ?: return
        val payload = pendingBytes
        pendingBytes = null
        val writing = requestCode == createDocument
        val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            pendingDocument = null
            pendingCode = 0
            payload?.fill(0)
            reply.success(if (writing) false else null)
            return
        }
        try {
            executor.execute {
                try {
                    val output: Any = if (writing) {
                        if (payload == null || !writeVerified(uri, payload)) throw IllegalStateException("Readback mismatch")
                        true
                    } else readDocument(uri)
                    handler.post {
                        if (pendingDocument === reply) {
                            pendingDocument = null
                            pendingCode = 0
                            reply.success(output)
                        }
                        if (output is ByteArray) output.fill(0)
                    }
                } catch (_: Exception) {
                    handler.post {
                        if (pendingDocument === reply) {
                            pendingDocument = null
                            pendingCode = 0
                            reply.error("DOCUMENT_UNVERIFIED", "Document operation not confirmed", null)
                        }
                    }
                } finally { payload?.fill(0) }
            }
        } catch (_: RejectedExecutionException) {
            pendingDocument = null
            pendingCode = 0
            payload?.fill(0)
            reply.error("DOCUMENT_UNAVAILABLE", "Document operation unavailable", null)
        }
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val messenger = engine.dartExecutor.binaryMessenger
        storageChannel = MethodChannel(messenger, "navin_journal/consumer_storage_v1")
        storageChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getPrivateRoot") result.success(noBackupFilesDir.absolutePath)
            else result.notImplemented()
        }
        backupChannel = MethodChannel(messenger, "navin_journal/consumer_backup_v1")
        backupChannel?.setMethodCallHandler { call, result ->
            if (call.method in setOf("read", "write")) startDocument(call, result)
            else result.notImplemented()
        }
        preferencesChannel = MethodChannel(messenger, "navin_journal/consumer_preferences_v1")
        preferencesChannel?.setMethodCallHandler { call, result ->
            if (call.method !in setOf("read", "write")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                executor.execute {
                    try {
                        val prefs = getSharedPreferences("journal_display_v1", MODE_PRIVATE)
                        if (call.method == "read") {
                            val values = mapOf(
                                "appearance" to prefs.getString("appearance", "system"),
                                "textSize" to prefs.getInt("textSize", 18),
                                "reduceMotion" to prefs.getBoolean("reduceMotion", false))
                            handler.post { result.success(values) }
                        } else {
                            val appearance = call.argument<String>("appearance")
                            val size = call.argument<Int>("textSize")
                            val motion = call.argument<Boolean>("reduceMotion")
                            require(appearance in setOf("system", "light", "dark") &&
                                size in setOf(16, 18, 20, 22) && motion != null)
                            val committed = prefs.edit().putString("appearance", appearance)
                                .putInt("textSize", size!!).putBoolean("reduceMotion", motion!!).commit()
                            if (!committed) throw IllegalStateException("Preferences not committed")
                            handler.post { result.success(null) }
                        }
                    } catch (_: Exception) {
                        handler.post { result.error("PREFS_UNAVAILABLE", "Display preferences unavailable", null) }
                    }
                }
            } catch (_: RejectedExecutionException) {
                result.error("PREFS_UNAVAILABLE", "Display preferences unavailable", null)
            }
        }
        keyChannel = MethodChannel(messenger, "navin_journal/security_key_wrap_v1")
        keyChannel?.setMethodCallHandler { call, result ->
            if (call.method !in setOf("provision", "wrap", "unwrap")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                executor.execute {
                    try {
                        val output = dispatch(call)
                        handler.post { result.success(output) }
                    } catch (_: IllegalArgumentException) {
                        handler.post { result.error("INVALID_ARGUMENT", "Invalid key operation", null) }
                    } catch (_: IllegalStateException) {
                        handler.post { result.error("KEY_STATE", "Device key unavailable", null) }
                    } catch (_: GeneralSecurityException) {
                        handler.post { result.error("AUTH_FAILED", "Key authentication failed", null) }
                    } catch (_: Exception) {
                        handler.post { result.error("NATIVE_ERROR", "Key operation unavailable", null) }
                    }
                }
            } catch (_: RejectedExecutionException) {
                result.error("NATIVE_ERROR", "Key operation unavailable", null)
            }
        }
    }
    private fun bytes(call: MethodCall, name: String, length: Int? = null): ByteArray {
        val value = call.argument<ByteArray>(name) ?: throw IllegalArgumentException()
        require(value.isNotEmpty() && (length == null || value.size == length))
        return value
    }
    private fun dispatch(call: MethodCall): Any? {
        val alias = call.argument<String>("alias") ?: throw IllegalArgumentException()
        return when (call.method) {
            "provision" -> { protector.provision(alias); null }
            "wrap" -> {
                val key = bytes(call, "dek", 32).copyOf()
                try {
                    val wrapped = protector.wrap(alias, key, bytes(call, "aad"))
                    mapOf("nonce" to wrapped.nonce, "ciphertext" to wrapped.ciphertext,
                          "tag" to wrapped.tag)
                } finally { key.fill(0) }
            }
            "unwrap" -> protector.unwrap(alias, AndroidKeystoreKeyProtector.Wrapped(
                bytes(call, "nonce", 12), bytes(call, "ciphertext", 32),
                bytes(call, "tag", 16)), bytes(call, "aad"))
            else -> throw IllegalArgumentException()
        }
    }
    override fun onDestroy() {
        keyChannel?.setMethodCallHandler(null)
        storageChannel?.setMethodCallHandler(null)
        preferencesChannel?.setMethodCallHandler(null)
        backupChannel?.setMethodCallHandler(null)
        pendingBytes?.fill(0)
        pendingBytes = null
        pendingDocument?.error("DOCUMENT_UNAVAILABLE", "App closed during document operation", null)
        pendingDocument = null
        pendingCode = 0
        executor.shutdown()
        super.onDestroy()
    }
}
