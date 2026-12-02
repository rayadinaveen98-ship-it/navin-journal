package com.navinjournal.navin_journal_consumer
import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
/** Default build: no authentication dependencies or config. */
class GoogleAccountBridge(activity: Activity, messenger: BinaryMessenger, available: () -> Boolean) {
    private val channel = MethodChannel(messenger, "navin_journal/google_account_qa_v1")
    init {
        channel.setMethodCallHandler { call, reply ->
            if (call.method == "available") reply.success(false)
            else reply.error("NOT_CONFIGURED", "Google sign-in is not configured", null)
        }
    }
    fun revokeCloudQa() { /* default build has no cloud transport */ }
    fun close() { channel.setMethodCallHandler(null) }
}
