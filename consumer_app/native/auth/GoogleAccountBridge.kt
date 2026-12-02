package com.navinjournal.navin_journal_consumer
import android.app.Activity
import android.os.CancellationSignal
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.ClearCredentialStateRequest
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.ClearCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.GoogleAuthProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

/** QA identity only. No tokens, journal data or Drive scopes cross the channel. */
class GoogleAccountBridge(private val activity: Activity, messenger: BinaryMessenger,
    private val available: () -> Boolean) {
    private val channel = MethodChannel(messenger, "navin_journal/google_account_qa_v1")
    private val manager = CredentialManager.create(activity)
    private val main = Executor { action -> activity.runOnUiThread(action) }
    private var auth: FirebaseAuth? = null
    private var pending: MethodChannel.Result? = null
    private var cancellation: CancellationSignal? = null
    private var closed = false
    private var cloudBridge: CloudHttpsBridge? = null
    private fun configured(name: String): String {
        val id = activity.resources.getIdentifier(name, "string", activity.packageName)
        require(id != 0)
        return activity.getString(id).also { require(it.isNotBlank()) }
    }
    private fun firebase(): FirebaseAuth {
        auth?.let { return it }
        val options = FirebaseOptions.Builder()
            .setApplicationId(configured("nj_firebase_app_id"))
            .setApiKey(configured("nj_firebase_api_key"))
            .setProjectId(configured("nj_firebase_project")).build()
        val name = "navin-identity-qa"
        val app = FirebaseApp.getApps(activity).firstOrNull { it.name == name }
            ?: FirebaseApp.initializeApp(activity, options, name)
        require(app.options.applicationId == options.applicationId &&
            app.options.projectId == options.projectId)
        return FirebaseAuth.getInstance(app).also { auth = it }
    }
    private fun finish(reply: MethodChannel.Result, value: Any? = null, error: String? = null) {
        if (pending !== reply) return
        pending = null; cancellation = null
        if (error == null) reply.success(value)
        else reply.error(error, "Google account operation not confirmed", null)
    }
    private fun identity(reply: MethodChannel.Result, service: FirebaseAuth, created: Boolean) {
        val user = service.currentUser
        if (user == null) { finish(reply, null); return }
        val uid = user.uid
        user.getIdToken(true).addOnCompleteListener(main) { checked ->
            if (closed || pending !== reply) return@addOnCompleteListener
            val current = service.currentUser
            val google = current?.providerData?.singleOrNull { it.providerId == "google.com" }
            if (!checked.isSuccessful || checked.result?.token.isNullOrEmpty() ||
                current == null || current.uid != uid || google == null || google.uid.isBlank() ||
                current.isAnonymous || !current.isEmailVerified) {
                finish(reply, error = "UNVERIFIED"); return@addOnCompleteListener
            }
            finish(reply, mapOf("project" to configured("nj_firebase_project"), "uid" to uid, "subject" to google.uid,
                "email" to (current.email ?: ""), "name" to (current.displayName ?: ""),
                "created" to created))
        }
    }
    init {
        channel.setMethodCallHandler { call, reply ->
            if (call.method == "available") { reply.success(!closed); return@setMethodCallHandler }
            if (closed || pending != null || !available()) {
                reply.error("BUSY", "Account unavailable", null); return@setMethodCallHandler
            }
            pending = reply
            try {
                val service = firebase()
                when (call.method) {
                    "confirm" -> identity(reply, service, false)
                    "signIn" -> {
                        if (service.currentUser != null) {
                            finish(reply, error = "SIGN_OUT_FIRST"); return@setMethodCallHandler
                        }
                        val option = GetSignInWithGoogleOption.Builder(configured("nj_google_web_client")).build()
                        val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
                        val signal = CancellationSignal()
                        cancellation = signal
                        manager.getCredentialAsync(activity, request, signal, main,
                            object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                                override fun onResult(result: GetCredentialResponse) {
                                    if (closed || pending !== reply) return
                                    try {
                                        val credential = result.credential
                                        require(credential is CustomCredential &&
                                            credential.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL)
                                        val token = GoogleIdTokenCredential.createFrom(credential.data).idToken
                                        service.signInWithCredential(GoogleAuthProvider.getCredential(token, null))
                                            .addOnCompleteListener(main) { signed ->
                                                if (closed || pending !== reply) return@addOnCompleteListener
                                                if (!signed.isSuccessful) finish(reply, error = "SIGN_IN_FAILED")
                                                else identity(reply, service, signed.result?.additionalUserInfo?.isNewUser == true)
                                            }
                                    } catch (_: Exception) { finish(reply, error = "SIGN_IN_FAILED") }
                                }
                                override fun onError(e: GetCredentialException) {
                                    if (e is GetCredentialCancellationException) finish(reply, null)
                                    else finish(reply, error = "SIGN_IN_FAILED")
                                }
                            })
                    }
                    "signOut" -> {
                        cloudBridge?.close(); cloudBridge = null
                        service.signOut()
                        manager.clearCredentialStateAsync(ClearCredentialStateRequest(), null, main,
                            object : CredentialManagerCallback<Void?, ClearCredentialException> {
                                override fun onResult(result: Void?) {
                                    if (service.currentUser == null) finish(reply, true)
                                    else finish(reply, error = "SIGN_OUT_UNVERIFIED")
                                }
                                override fun onError(e: ClearCredentialException) {
                                    finish(reply, error = "SIGN_OUT_UNVERIFIED")
                                }
                            })
                    }
                    else -> { pending = null; reply.notImplemented() }
                }
            } catch (_: Exception) { finish(reply, error = "ACCOUNT_UNAVAILABLE") }
        }
    }
    // Only a future trusted native host may invoke this. There is no Dart
    // method for creating a lease or choosing an endpoint. The host must
    // verify durable account binding, explicit consent and vault unlock.
    internal fun attachCloudQa(messenger: BinaryMessenger, origin: String,
        lease: CloudNativeLease, gate: () -> Boolean): CloudHttpsBridge {
        require(!closed && pending == null && available() && cloudBridge == null)
        require(lease.project == configured("nj_firebase_project") && gate())
        return CloudHttpsBridge(activity, messenger, firebase(), origin, lease, gate)
            .also { cloudBridge = it }
    }
    // Called on privacy, document, recovery and activity transitions.
    fun revokeCloudQa() = detachCloudQa()
    internal fun detachCloudQa() {
        cloudBridge?.close(); cloudBridge = null
    }
    fun close() {
        closed = true
        detachCloudQa()
        cancellation?.cancel()
        pending?.error("ACCOUNT_UNAVAILABLE", "Activity closed during account operation", null)
        pending = null; cancellation = null
        channel.setMethodCallHandler(null)
    }
}
