package com.navinjournal.navin_journal_consumer

import android.app.Activity
import android.app.KeyguardManager
import java.security.KeyStore
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import java.io.BufferedInputStream
import java.util.UUID
import android.graphics.BitmapFactory
import android.graphics.Bitmap
import android.os.HandlerThread
import java.io.InputStream
import java.io.IOException
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import android.media.MediaDataSource
import android.media.MediaPlayer
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import android.os.SystemClock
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
    private var accountBridge: GoogleAccountBridge? = null
    private var keyChannel: MethodChannel? = null
    private var storageChannel: MethodChannel? = null
    private var preferencesChannel: MethodChannel? = null
    private var backupChannel: MethodChannel? = null
    private var archiveFixtureChannel: MethodChannel? = null
    private val archiveFixtureRead = 8308
    private val archiveFixtureWrite = 8309
    private val maxArchiveFixture = 2L * 1024 * 1024 * 1024 + 32L * 1024 * 1024
    private data class ArchiveTransfer(val file: File, val length: Long?, val digest: String?)
    private var archiveTransfer: ArchiveTransfer? = null
    private var mediaChannel: MethodChannel? = null
    private var rangePreviewChannel: MethodChannel? = null
    private var rangePreview: RangePreviewSession? = null
    private var rangePlayerThread: HandlerThread? = null
    private var rangePlayerHandler: Handler? = null
    private var privacyChannel: MethodChannel? = null
    private var pendingPrivacy: MethodChannel.Result? = null
    private var privacyAction: String? = null
    private val privacyRequest = 8305
    // In-process, single-use erase authorization. Never persist approval.
    private var eraseAuthorized = false
    private var eraseDeadline = 0L
    private fun privacyPrefs() = getSharedPreferences("journal_privacy_v1", MODE_PRIVATE)
    private fun beginCredential(action: String, reply: MethodChannel.Result) {
        accountBridge?.revokeCloudQa()
        if (pendingPrivacy != null || pendingDocument != null || streamActive() || rangePreview != null) {
            reply.error("BUSY", "Another operation is active", null); return
        }
        eraseAuthorized = false
        eraseDeadline = 0L
        val manager = getSystemService(KEYGUARD_SERVICE) as KeyguardManager
        if (!manager.isDeviceSecure) {
            reply.error("NO_CREDENTIAL", "Set a device screen lock first", null); return
        }
        val intent = manager.createConfirmDeviceCredentialIntent("Navin Journal", "Confirm your device screen lock")
        if (intent == null) {
            reply.error("AUTH_UNAVAILABLE", "Device authentication unavailable", null); return
        }
        pendingPrivacy = reply; privacyAction = action
        try { startActivityForResult(intent, privacyRequest) }
        catch (_: Exception) {
            pendingPrivacy = null; privacyAction = null
            reply.error("AUTH_UNAVAILABLE", "Device authentication unavailable", null)
        }
    }
    private fun finishCredential(resultCode: Int) {
        val reply = pendingPrivacy ?: return
        val action = privacyAction
        pendingPrivacy = null; privacyAction = null
        if (resultCode != Activity.RESULT_OK) { reply.success(false); return }
        if (action == "enable" || action == "disable") {
            val value = action == "enable"
            if (!privacyPrefs().edit().putBoolean("startupLock", value).commit() ||
                privacyPrefs().getBoolean("startupLock", false) != value) {
                reply.error("PREFS_UNCONFIRMED", "Lock setting not confirmed", null); return
            }
        }
        if (action == "erase") {
            eraseAuthorized = true
            eraseDeadline = SystemClock.elapsedRealtime() + 120000L
        }
        reply.success(true)
    }
    private var audioPlayer: MediaPlayer? = null
    private var audioSource: MemoryAudio? = null
    private var pendingDocument: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null
    private var pendingCode: Int = 0
    private val maxArchive = 12 * 1024 * 1024
    private val createDocument = 8301
    private val openDocument = 8302
    private val photoDocument = 8303
    private val audioDocument = 8304
    private val maxMedia = 2 * 1024 * 1024
    private val streamPhotoDocument = 8306
    private val streamAudioDocument = 8307
    private val maxStreamMedia = 50 * 1024 * 1024
    private val streamChunk = 256 * 1024
    // Main-thread token and busy flags; input and byte count executor-owned.
    private var streamToken: String? = null
    private var streamOpening = false
    private var streamReading = false
    private var streamEpoch = 0L
    private var streamInput: BufferedInputStream? = null
    private var streamLength = 0L
    private var streamCount = 0L
    private fun streamActive() = streamToken != null || streamOpening || streamReading

    private fun startDocument(call: MethodCall, result: MethodChannel.Result) {
        accountBridge?.revokeCloudQa()
        if (pendingDocument != null || pendingPrivacy != null || streamActive() || rangePreview != null) {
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
        pendingCode = when (call.method) { "photo" -> photoDocument; "audio" -> audioDocument; "streamPhoto" -> streamPhotoDocument; "streamAudio" -> streamAudioDocument; "write" -> createDocument; else -> openDocument }
        val intent = Intent(if (writing) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(when (pendingCode) { photoDocument, streamPhotoDocument -> "image/*"; audioDocument, streamAudioDocument -> "audio/*"; createDocument -> "application/octet-stream"; else -> "*/*" })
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

    // Fixture-only encrypted spool transport. No arbitrary paths, no
    // persistent URI permission, no original journal or plaintext access.
    private fun archiveSpool(token: String): File {
        require(Regex("[a-f0-9]{32}").matches(token))
        val root = noBackupFilesDir.canonicalFile
        val file = File(root, "nj-v5-$token.njr")
        require(file.canonicalFile == file.absoluteFile)
        return file
    }
    private fun startArchiveFixture(call: MethodCall, result: MethodChannel.Result) {
        accountBridge?.revokeCloudQa()
        if (pendingDocument != null || pendingPrivacy != null || streamActive() || rangePreview != null) {
            result.error("BUSY", "Another document operation is active", null); return
        }
        val writing = call.method == "export"
        try {
            val token = call.argument<String>("token") ?: throw IllegalArgumentException()
            val file = archiveSpool(token)
            val length = call.argument<Number>("length")?.toLong()
            val digest = call.argument<String>("sha256")
            if (writing) {
                require(file.isFile && length != null && length in 1L..maxArchiveFixture &&
                    file.length() == length && digest != null && Regex("[a-f0-9]{64}").matches(digest))
            } else require(!file.exists())
            archiveTransfer = ArchiveTransfer(file, length, digest)
            pendingDocument = result
            pendingCode = if (writing) archiveFixtureWrite else archiveFixtureRead
            val intent = Intent(if (writing) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType(if (writing) "application/octet-stream" else "*/*")
            if (writing) intent.putExtra(Intent.EXTRA_TITLE, "Navin-Journal.njr")
            startActivityForResult(intent, pendingCode)
        } catch (_: Exception) {
            archiveTransfer = null; pendingDocument = null; pendingCode = 0
            result.error("ARCHIVE_UNAVAILABLE", "Archive document unavailable", null)
        }
    }
    private fun digestHex(bytes: ByteArray): String =
        bytes.joinToString("") { "%02x".format(it.toInt() and 255) }
    private fun boundedArchiveCopy(input: InputStream, output: java.io.OutputStream?,
        limit: Long): Pair<Long, String> {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(256 * 1024)
        var count = 0L
        try {
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                if (n == 0 || count + n > limit || Thread.currentThread().isInterrupted)
                    throw IOException("Archive transfer incomplete")
                count += n
                digest.update(buffer, 0, n)
                output?.write(buffer, 0, n)
            }
            require(count > 0)
            return Pair(count, digestHex(digest.digest()))
        } finally { buffer.fill(0) }
    }
    private fun transferArchiveFixture(uri: Uri, transfer: ArchiveTransfer,
        writing: Boolean, reply: MethodChannel.Result) {
        try {
            executor.execute {
                try {
                    val file = transfer.file
                    require(file.canonicalFile == file.absoluteFile)
                    val receipt: Pair<Long, String>
                    if (writing) {
                        val expected = Pair(transfer.length!!, transfer.digest!!)
                        require(file.isFile && file.length() == expected.first)
                        // Verify source before touching provider destination.
                        require(file.inputStream().use {
                            boundedArchiveCopy(it, null, expected.first)
                        } == expected)
                        val copied = contentResolver.openOutputStream(uri, "wt")?.use { output ->
                            file.inputStream().use { boundedArchiveCopy(it, output, expected.first) }
                                .also { output.flush() }
                        } ?: throw IOException("Document unavailable")
                        require(copied == expected)
                        receipt = contentResolver.openInputStream(uri)?.use {
                            boundedArchiveCopy(it, null, expected.first)
                        } ?: throw IOException("Readback unavailable")
                        require(receipt == expected)
                    } else {
                        require(file.createNewFile())
                        // Unknown provider lengths accepted only with a hard
                        // streaming cap. Partial encrypted spool is NOT ready.
                        receipt = FileOutputStream(file).use { output ->
                            val copied = contentResolver.openInputStream(uri)?.use {
                                boundedArchiveCopy(it, output, maxArchiveFixture)
                            } ?: throw IOException("Document unavailable")
                            output.flush(); output.fd.sync()
                            copied
                        }
                        require(file.length() == receipt.first)
                        require(file.inputStream().use {
                            boundedArchiveCopy(it, null, receipt.first)
                        } == receipt)
                    }
                    handler.post {
                        if (pendingDocument === reply) {
                            pendingDocument = null; pendingCode = 0; archiveTransfer = null
                            reply.success(mapOf("length" to receipt.first, "sha256" to receipt.second))
                        }
                    }
                } catch (_: Exception) {
                    // Do not claim external destination removed; provider
                    // may retain partial bytes. Keep private encrypted spool
                    // for explicit reconciliation, not automatic adoption.
                    handler.post {
                        if (pendingDocument === reply) {
                            pendingDocument = null; pendingCode = 0; archiveTransfer = null
                            reply.error("ARCHIVE_UNVERIFIED", "Archive transfer not confirmed", null)
                        }
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            pendingDocument = null; pendingCode = 0; archiveTransfer = null
            reply.error("ARCHIVE_UNAVAILABLE", "Archive transfer unavailable", null)
        }
    }

    private fun readDocument(uri: Uri, limit: Int = maxArchive): ByteArray {
        val out = ByteArrayOutputStream()
        contentResolver.openInputStream(uri)?.use { input ->
            val buffer = ByteArray(32768)
            try {
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    if (n == 0) throw IllegalStateException("Empty read")
                    if (out.size().toLong() + n > limit) throw IllegalArgumentException("Too large")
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
        if (requestCode == privacyRequest) { finishCredential(resultCode); return }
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
            archiveTransfer = null
            reply.success(if (writing) false else null)
            return
        }
        if (requestCode == archiveFixtureRead || requestCode == archiveFixtureWrite) {
            val transfer = archiveTransfer
            if (transfer == null) {
                pendingDocument = null; pendingCode = 0
                reply.error("ARCHIVE_UNAVAILABLE", "Archive transfer unavailable", null)
            } else transferArchiveFixture(uri, transfer, requestCode == archiveFixtureWrite, reply)
            return
        }
        if (requestCode == streamPhotoDocument || requestCode == streamAudioDocument) {
            openMediaStream(uri, requestCode == streamPhotoDocument, reply)
            return
        }
        try {
            executor.execute {
                try {
                    val output: Any = if (writing) {
                        if (payload == null || !writeVerified(uri, payload)) throw IllegalStateException("Readback mismatch")
                        true
                    } else if (requestCode == photoDocument || requestCode == audioDocument) readMedia(uri, requestCode == photoDocument)
                    else readDocument(uri)
                    handler.post {
                        if (pendingDocument === reply) {
                            pendingDocument = null
                            pendingCode = 0
                            reply.success(output)
                        }
                        if (output is ByteArray) output.fill(0)
                        if (output is Map<*, *>) (output["bytes"] as? ByteArray)?.fill(0)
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

    // QA stream bridge. No plaintext staging, caller path, persistent URI
    // grant or whole-file byte array. Unknown declared lengths are rejected.
    private fun closeStreamInput() {
        try { streamInput?.close() } catch (_: Exception) {}
        streamInput = null; streamLength = 0L; streamCount = 0L
    }
    private fun invalidateMediaStream() {
        streamEpoch++
        streamToken = null
        try { executor.execute { closeStreamInput() } }
        catch (_: RejectedExecutionException) {}
    }
    private fun openMediaStream(uri: Uri, photo: Boolean, reply: MethodChannel.Result) {
        streamOpening = true
        val epoch = streamEpoch
        val token = UUID.randomUUID().toString()
        try {
            executor.execute {
                try {
                    val mime = contentResolver.getType(uri) ?: throw IllegalArgumentException()
                    val ext = when (mime) {
                        "image/jpeg" -> "jpg"; "image/png" -> "png"
                        "audio/mpeg" -> "mp3"; "audio/mp4" -> "m4a"
                        "audio/wav", "audio/x-wav" -> "wav"
                        "audio/ogg" -> "ogg"; "audio/aac" -> "aac"
                        else -> throw IllegalArgumentException()
                    }
                    require(photo == mime.startsWith("image/"))
                    val size = contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                        val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                        if (index < 0 || !cursor.moveToFirst() || cursor.isNull(index)) -1L else cursor.getLong(index)
                    } ?: -1L
                    require(size in 1L..maxStreamMedia.toLong())
                    closeStreamInput()
                    val input = BufferedInputStream(contentResolver.openInputStream(uri)
                        ?: throw IllegalStateException(), 32768)
                    streamInput = input
                    if (photo) {
                        // Same-stream image bounds preflight; mark/reset is
                        // capped at 1 MiB. Reject if the decoder exceeds it.
                        input.mark(1024 * 1024)
                        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                        BitmapFactory.decodeStream(input, null, bounds)
                        input.reset()
                        require(bounds.outMimeType == mime && bounds.outWidth > 0 && bounds.outHeight > 0 &&
                            bounds.outWidth.toLong() * bounds.outHeight <= 16000000L)
                    }
                    streamLength = size; streamCount = 0L
                    handler.post {
                        streamOpening = false
                        if (pendingDocument === reply && streamEpoch == epoch) {
                            pendingDocument = null; pendingCode = 0
                            streamToken = token
                            reply.success(mapOf("token" to token, "length" to size.toInt(),
                                "mime" to mime, "name" to ((if (photo) "Photo." else "Audio.") + ext)))
                        } else {
                            if (pendingDocument === reply) {
                                pendingDocument = null; pendingCode = 0
                                reply.error("STREAM_CANCELLED", "Media selection cancelled", null)
                            }
                            invalidateMediaStream()
                        }
                    }
                } catch (_: Exception) {
                    closeStreamInput()
                    handler.post {
                        streamOpening = false
                        if (pendingDocument === reply) {
                            pendingDocument = null; pendingCode = 0
                            reply.error("STREAM_UNAVAILABLE", "Media size or format not supported", null)
                        }
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            streamOpening = false; pendingDocument = null; pendingCode = 0
            reply.error("STREAM_UNAVAILABLE", "Media stream unavailable", null)
        }
    }
    private fun pullMediaStream(call: MethodCall, result: MethodChannel.Result) {
        val token = call.argument<String>("token")
        val maximum = call.argument<Int>("maximum")
        if (token == null || token != streamToken || maximum == null ||
            maximum !in 1..streamChunk || streamReading) {
            result.error("STREAM_INVALID", "Media stream unavailable", null); return
        }
        streamReading = true
        val epoch = streamEpoch
        try {
            executor.execute {
                val buffer = ByteArray(maximum)
                try {
                    val input = streamInput ?: throw IllegalStateException()
                    val n = input.read(buffer)
                    if (n == 0 || (n < 0 && streamCount != streamLength) ||
                        (n > 0 && streamCount + n > streamLength)) throw IllegalStateException()
                    if (n > 0) streamCount += n
                    val output = if (n < 0) ByteArray(0) else buffer.copyOf(n)
                    if (n < 0) closeStreamInput()
                    handler.post {
                        streamReading = false
                        if (streamEpoch == epoch && streamToken == token) {
                            if (n < 0) streamToken = null
                            result.success(output)
                        } else result.error("STREAM_CANCELLED", "Media stream cancelled", null)
                        output.fill(0)
                    }
                } catch (_: Exception) {
                    closeStreamInput()
                    handler.post {
                        streamReading = false
                        if (streamToken == token) streamToken = null
                        result.error("STREAM_UNVERIFIED", "Media read not confirmed", null)
                    }
                } finally { buffer.fill(0) }
            }
        } catch (_: RejectedExecutionException) {
            streamReading = false; invalidateMediaStream()
            result.error("STREAM_UNAVAILABLE", "Media stream unavailable", null)
        }
    }

    private fun readMedia(uri: Uri, photo: Boolean): Map<String, Any> {
        val mime = contentResolver.getType(uri) ?: throw IllegalArgumentException("Missing media type")
        val ext = when(mime) {
            "image/jpeg" -> "jpg"; "image/png" -> "png"; "audio/mpeg" -> "mp3"
            "audio/mp4" -> "m4a"; "audio/wav", "audio/x-wav" -> "wav"
            "audio/ogg" -> "ogg"; "audio/aac" -> "aac"; else -> throw IllegalArgumentException("Unsupported media")
        }
        require(photo == mime.startsWith("image/"))
        val bytes = readDocument(uri, maxMedia)
        try {
            if (photo) {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                require(bounds.outMimeType == mime && bounds.outWidth > 0 && bounds.outHeight > 0 &&
                    bounds.outWidth.toLong() * bounds.outHeight <= 16000000L)
            }
            // Generated name avoids copying potentially sensitive provider path/name.
            return mapOf("mime" to mime, "name" to ((if(photo) "Photo." else "Audio.") + ext), "bytes" to bytes)
        } catch (e: Exception) { bytes.fill(0); throw e }
    }

    private class MemoryAudio(private val bytes: ByteArray): MediaDataSource() {
        private var closed = false
        @Synchronized override fun getSize(): Long = if(closed) 0 else bytes.size.toLong()
        @Synchronized override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if(closed || position < 0 || position >= bytes.size) return -1
            val count = minOf(size, bytes.size - position.toInt())
            System.arraycopy(bytes, position.toInt(), buffer, offset, count)
            return count
        }
        @Synchronized override fun close() { closed = true; bytes.fill(0) }
    }
    private fun stopAudio() {
        val player = audioPlayer
        audioPlayer = null
        try { player?.release() } catch (_: Exception) {}
        audioSource?.close()
        audioSource = null
    }
    private fun startAudio(call: MethodCall, result: MethodChannel.Result) {
        val raw = call.arguments as? ByteArray
        if (raw == null || raw.isEmpty() || raw.size > maxMedia) {
            result.error("MEDIA_INVALID", "Audio unsupported", null); return
        }
        stopAudio()
        val source = MemoryAudio(raw.copyOf())
        raw.fill(0)
        val player = MediaPlayer()
        audioPlayer = player; audioSource = source
        try {
            player.setDataSource(source)
            player.setOnPreparedListener { ready ->
                if (audioPlayer === ready) {
                    try { ready.start() } catch (_: Exception) { stopAudio() }
                }
            }
            player.setOnCompletionListener { if(audioPlayer === it) stopAudio() }
            player.setOnErrorListener { p, _, _ -> if(audioPlayer === p) stopAudio(); true }
            player.prepareAsync()
            result.success(null) // Request accepted, not a playback success assertion.
        } catch (_: Exception) {
            stopAudio(); result.error("MEDIA_UNAVAILABLE", "Audio could not be opened", null)
        }
    }
    // Fixture-only reverse range bridge. Native decoding must NEVER block
    // the main looper: Flutter's method-channel callback is delivered there.
    private class RangeSource(
        val token: String, val length: Int, private val channel: MethodChannel,
        private val main: Handler
    ): MediaDataSource() {
        private val ended = AtomicBoolean(false)
        val closed: Boolean get() = ended.get()
        override fun getSize(): Long = if (closed) -1L else length.toLong()
        @Synchronized override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (closed || position < 0 || offset < 0 || size < 0 ||
                offset.toLong() + size > buffer.size || Looper.myLooper() == Looper.getMainLooper()) {
                throw IOException("Range unavailable")
            }
            if (size == 0) return 0
            if (position >= length) return -1
            val count = minOf(size, 256 * 1024, length - position.toInt())
            val latch = CountDownLatch(1)
            val guard = Any()
            var finished = false
            var answer: ByteArray? = null
            fun complete(value: ByteArray?) {
                synchronized(guard) {
                    if (finished || closed) value?.fill(0)
                    else { answer = value; finished = true }
                }
                latch.countDown()
            }
            if (!main.post {
                if (closed) complete(null)
                else try {
                    channel.invokeMethod("readAt", mapOf("token" to token,
                        "offset" to position.toInt(), "maximum" to count), object: MethodChannel.Result {
                        override fun success(result: Any?) = complete(result as? ByteArray)
                        override fun error(code: String, message: String?, details: Any?) = complete(null)
                        override fun notImplemented() = complete(null)
                    })
                } catch (_: Exception) { complete(null) }
            }) throw IOException("Range unavailable")
            val ready = try { latch.await(20, TimeUnit.SECONDS) }
                catch (_: InterruptedException) { Thread.currentThread().interrupt(); false }
            synchronized(guard) {
                finished = true
                val bytes = answer
                answer = null
                try {
                    if (!ready || closed || bytes == null || bytes.size != count)
                        throw IOException("Range unverified")
                    System.arraycopy(bytes, 0, buffer, offset, count)
                    return count
                } finally { bytes?.fill(0) }
            }
        }
        override fun close() { ended.set(true) }
    }
    private class RangeInput(private val source: RangeSource): InputStream() {
        private var position = 0L
        override fun read(): Int {
            val b = ByteArray(1)
            val n = read(b, 0, 1)
            return if (n < 0) -1 else b[0].toInt() and 255
        }
        override fun read(b: ByteArray, off: Int, len: Int): Int {
            val n = source.readAt(position, b, off, len)
            if (n > 0) position += n
            return n
        }
        override fun skip(n: Long): Long {
            if (n <= 0) return 0
            val count = minOf(n, source.length.toLong() - position)
            position += count
            return count
        }
        override fun available(): Int = (source.length.toLong() - position).toInt()
        // A decoder pass closes only its cursor, not the shared range session.
        override fun close() {}
    }
    private class RangePreviewSession(val source: RangeSource, val mime: String,
        var pending: MethodChannel.Result?) {
        // Player is accessed exclusively on its own looper.
        var player: MediaPlayer? = null
    }
    private fun playerLooper(): Handler {
        rangePlayerHandler?.let { return it }
        val thread = HandlerThread("navin-fixture-audio").apply { start() }
        rangePlayerThread = thread
        return Handler(thread.looper).also { rangePlayerHandler = it }
    }
    private fun finishRangePreview(session: RangePreviewSession, reason: String, notify: Boolean) {
        if (rangePreview !== session) return
        rangePreview = null
        session.source.close()
        rangePlayerHandler?.post {
            try { session.player?.release() } catch (_: Exception) {}
            session.player = null
        }
        session.pending?.error("PREVIEW_UNAVAILABLE", "Media preview not confirmed", null)
        session.pending = null
        if (notify) rangePreviewChannel?.invokeMethod("ended",
            mapOf("token" to session.source.token, "reason" to reason))
    }
    private fun decodeRangeImage(session: RangePreviewSession): ByteArray {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BufferedInputStream(RangeInput(session.source), 65536).use {
            BitmapFactory.decodeStream(it, null, bounds)
        }
        require(bounds.outMimeType == session.mime && bounds.outWidth > 0 && bounds.outHeight > 0 &&
            bounds.outWidth.toLong() * bounds.outHeight <= 16000000L)
        var sample = 1
        while ((bounds.outWidth.toLong() + sample - 1) / sample > 1080 ||
            (bounds.outHeight.toLong() + sample - 1) / sample > 1080) sample *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        val bitmap = BufferedInputStream(RangeInput(session.source), 65536).use {
            BitmapFactory.decodeStream(it, null, options)
        } ?: throw IOException("Image unavailable")
        try {
            require(bitmap.width in 1..1080 && bitmap.height in 1..1080 && !session.source.closed)
            val output = ByteArrayOutputStream()
            require(bitmap.compress(Bitmap.CompressFormat.PNG, 100, output))
            require(output.size() in 1..(6 * 1024 * 1024))
            return output.toByteArray()
        } finally { bitmap.recycle() }
    }
    private fun startRangePreview(call: MethodCall, reply: MethodChannel.Result) {
        val channel = rangePreviewChannel
        val token = call.argument<String>("token")
        val size = call.argument<Int>("length")
        val mime = call.argument<String>("mime")
        val photo = call.method == "image"
        if (channel == null || token == null || !Regex("[a-f0-9]{32}").matches(token) ||
            size == null || size !in 1..maxStreamMedia ||
            (photo && mime !in setOf("image/jpeg", "image/png")) ||
            (!photo && mime !in setOf("audio/mpeg", "audio/mp4", "audio/wav", "audio/x-wav", "audio/ogg", "audio/aac")) ||
            rangePreview != null || pendingDocument != null || pendingPrivacy != null || streamActive()) {
            reply.error("PREVIEW_INVALID", "Media preview unavailable", null); return
        }
        stopAudio()
        val session = RangePreviewSession(RangeSource(token, size, channel, handler), mime!!, reply)
        rangePreview = session
        if (photo) {
            try {
                executor.execute {
                    try {
                        val bytes = decodeRangeImage(session)
                        handler.post {
                            if (rangePreview === session && !session.source.closed) {
                                session.pending?.success(bytes)
                                session.pending = null
                                finishRangePreview(session, "complete", false)
                            }
                            bytes.fill(0)
                        }
                    } catch (_: Exception) {
                        handler.post { finishRangePreview(session, "error", false) }
                    }
                }
            } catch (_: RejectedExecutionException) { finishRangePreview(session, "error", false) }
        } else {
            val looper = playerLooper()
            if (!looper.post {
                try {
                    if (session.source.closed) throw IOException("Closed")
                    val player = MediaPlayer()
                    session.player = player
                    player.setOnPreparedListener { ready ->
                        try {
                            if (session.source.closed) throw IOException("Closed")
                            ready.start()
                            val duration = ready.duration
                            handler.post {
                                if (rangePreview === session) {
                                    session.pending?.success(mapOf("durationMs" to duration))
                                    session.pending = null
                                }
                            }
                        } catch (_: Exception) {
                            handler.post { finishRangePreview(session, "error", true) }
                        }
                    }
                    player.setOnCompletionListener { handler.post { finishRangePreview(session, "complete", true) } }
                    player.setOnErrorListener { _, _, _ ->
                        handler.post { finishRangePreview(session, "error", true) }; true
                    }
                    player.setDataSource(session.source)
                    player.prepareAsync()
                } catch (_: Exception) {
                    handler.post { finishRangePreview(session, "error", true) }
                }
            }) finishRangePreview(session, "error", true)
        }
    }
    private fun seekRangeAudio(call: MethodCall, reply: MethodChannel.Result) {
        val session = rangePreview
        val ms = call.argument<Int>("positionMs")
        val token = call.argument<String>("token")
        val looper = rangePlayerHandler
        if (session == null || session.source.token != token || !session.mime.startsWith("audio/") ||
            session.pending != null || ms == null || ms < 0 || looper == null) {
            reply.error("SEEK_INVALID", "Audio seek unavailable", null); return
        }
        if (!looper.post {
            try {
                val player = session.player ?: throw IOException("Closed")
                require(!session.source.closed && ms <= player.duration)
                player.seekTo(ms)
                handler.post {
                    if (rangePreview === session) reply.success(null)
                    else reply.error("SEEK_INVALID", "Audio closed", null)
                }
            } catch (_: Exception) { handler.post { reply.error("SEEK_INVALID", "Audio seek unavailable", null) } }
        }) reply.error("SEEK_INVALID", "Audio seek unavailable", null)
    }

    override fun onPause() {
        accountBridge?.revokeCloudQa()
        super.onPause()
    }

    override fun onStop() {
        accountBridge?.revokeCloudQa()
        rangePreview?.let { finishRangePreview(it, "background", true) }
        if (streamActive()) invalidateMediaStream()
        stopAudio()
        super.onStop()
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val messenger = engine.dartExecutor.binaryMessenger
        accountBridge = GoogleAccountBridge(this, messenger) {
            pendingDocument == null && pendingPrivacy == null && !streamActive() && rangePreview == null
        }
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
        archiveFixtureChannel = MethodChannel(messenger, "navin_journal/consumer_archive_fixture_v5")
        archiveFixtureChannel?.setMethodCallHandler { call, result ->
            if (call.method == "export" || call.method == "import") startArchiveFixture(call, result)
            else result.notImplemented()
        }
        mediaChannel = MethodChannel(messenger, "navin_journal/consumer_media_v1")
        mediaChannel?.setMethodCallHandler { call, result ->
            when(call.method) {
                "photo", "audio", "streamPhoto", "streamAudio" -> startDocument(call, result)
                "streamPull" -> pullMediaStream(call, result)
                "streamClose" -> {
                    val token = call.argument<String>("token")
                    if (token != null && token == streamToken) invalidateMediaStream()
                    result.success(null)
                }
                "play" -> startAudio(call, result)
                "stop" -> { stopAudio(); result.success(null) }
                else -> result.notImplemented()
            }
        }
        rangePreviewChannel = MethodChannel(messenger, "navin_journal/consumer_media_preview_fixture_v1")
        rangePreviewChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "image", "play" -> startRangePreview(call, result)
                "seek" -> seekRangeAudio(call, result)
                "close" -> {
                    val session = rangePreview
                    if (session != null && session.source.token == call.argument<String>("token"))
                        finishRangePreview(session, "closed", false)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        privacyChannel = MethodChannel(messenger, "navin_journal/consumer_privacy_v1")
        privacyChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "read" -> result.success(privacyPrefs().getBoolean("startupLock", false))
                "unlock", "enable", "disable", "erase" -> beginCredential(call.method, result)
                "cancelErase" -> { eraseAuthorized = false; eraseDeadline = 0L; result.success(null) }
                "retireVaultKeys" -> {
                    accountBridge?.revokeCloudQa()
                    if (!eraseAuthorized || SystemClock.elapsedRealtime() > eraseDeadline) {
                        eraseAuthorized = false; eraseDeadline = 0L
                        result.error("AUTH_REQUIRED", "Deletion requires confirmation", null)
                    } else {
                        eraseAuthorized = false; eraseDeadline = 0L
                        val aliases = call.arguments as? List<*>
                        try {
                            require(aliases != null && aliases.isNotEmpty() && aliases.size <= 2 &&
                                aliases.all { it is String && Regex("nj-v1-[a-f0-9]{32}-g[1-9][0-9]*").matches(it) })
                            val ids = aliases.map { (it as String).substring(6,38) }.toSet()
                            require(ids.size == 1 && aliases.distinct().size == aliases.size)
                            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                            for (item in aliases) {
                                val alias = item as String
                                if (store.containsAlias(alias)) store.deleteEntry(alias)
                                check(!store.containsAlias(alias))
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.error("ERASE_UNCONFIRMED", "Key retirement not confirmed", null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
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
        accountBridge?.close(); accountBridge = null
        keyChannel?.setMethodCallHandler(null)
        storageChannel?.setMethodCallHandler(null)
        preferencesChannel?.setMethodCallHandler(null)
        backupChannel?.setMethodCallHandler(null)
        archiveFixtureChannel?.setMethodCallHandler(null)
        archiveTransfer = null
        mediaChannel?.setMethodCallHandler(null)
        rangePreview?.let { finishRangePreview(it, "destroyed", true) }
        rangePreviewChannel?.setMethodCallHandler(null)
        rangePlayerThread?.quitSafely()
        rangePlayerThread = null; rangePlayerHandler = null
        privacyChannel?.setMethodCallHandler(null)
        pendingPrivacy?.error("AUTH_UNAVAILABLE", "App closed during authentication", null)
        pendingPrivacy = null; privacyAction = null; eraseAuthorized = false
        stopAudio()
        pendingBytes?.fill(0)
        pendingBytes = null
        pendingDocument?.error("DOCUMENT_UNAVAILABLE", "App closed during document operation", null)
        pendingDocument = null
        pendingCode = 0
        invalidateMediaStream()
        executor.shutdown()
        super.onDestroy()
    }
}
