package com.navinjournal.navin_journal_consumer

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

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val messenger = engine.dartExecutor.binaryMessenger
        storageChannel = MethodChannel(messenger, "navin_journal/consumer_storage_v1")
        storageChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getPrivateRoot") result.success(noBackupFilesDir.absolutePath)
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
        executor.shutdown()
        super.onDestroy()
    }
}
