package com.example.project

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.ArrayDeque
import java.util.concurrent.Executors

/** Keeps URI grants on the activity and stages incoming PDFs off the UI thread. */
internal class PdfOpenChannel(private val activity: Activity) {
    private val worker = Executors.newSingleThreadExecutor()
    private val pending = ArrayDeque<Uri>()
    private var nextId = 0
    private val claimed = mutableMapOf<Int, Uri>()
    private var channel: MethodChannel? = null
    @Volatile private var closed = false

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "ouli/pdf_open").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> take(result)
                    "stage" -> {
                        val uri = claimed.remove(call.argument<Int>("id"))
                        if (uri == null) result.error("pdf_open", null, null)
                        else work(result) { copyPdf(uri).absolutePath }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun receive(intent: Intent?) {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return
        val type = intent.type
        if (type != null && !type.equals("application/pdf", ignoreCase = true)) return
        val uri = intent.data ?: return
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return
        pending.addLast(uri)
        channel?.invokeMethod("pending", null)
    }

    private fun take(result: MethodChannel.Result) {
        val uri = pending.pollFirst()
        if (uri == null) {
            result.success(null)
            return
        }
        val id = ++nextId
        claimed[id] = uri
        work(result) { mapOf("id" to id, "name" to displayName(uri)) }
    }

    private fun displayName(uri: Uri): String {
        val name = runCatching {
            activity.contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
            )?.use { if (it.moveToFirst()) it.getString(0) else null }
        }.getOrNull()
            ?.substringAfterLast('/')
            ?.substringAfterLast('\\')
            ?.filterNot { it.isISOControl() }
            ?.trim()
            ?.take(160)
            ?.takeIf { it.isNotEmpty() } ?: "PDF"
        return if (name.endsWith(".pdf", ignoreCase = true)) name else "$name.pdf"
    }

    private fun copyPdf(uri: Uri): File {
        val file = File.createTempFile("ouli-incoming-", ".pdf", activity.cacheDir)
        try {
            val source = activity.contentResolver.openInputStream(uri)
                ?: error("PDF provider returned no stream")
            source.buffered().use { input ->
                val header = "%PDF-".toByteArray(Charsets.US_ASCII)
                val prefix = ByteArray(1024)
                var length = 0
                while (length < prefix.size) {
                    val read = input.read(prefix, length, prefix.size - length)
                    if (read <= 0) break
                    length += read
                }
                check((0..(length - header.size)).any { start ->
                    header.indices.all { prefix[start + it] == header[it] }
                }) { "This is not a PDF" }

                file.outputStream().buffered().use { output ->
                    output.write(prefix, 0, length)
                    input.copyTo(output)
                }
            }
            check(!closed) { "PDF import closed" }
            return file
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    private fun work(result: MethodChannel.Result, action: () -> Any) {
        worker.execute {
            val outcome = runCatching(action)
            activity.runOnUiThread {
                outcome.fold(result::success) { result.error("pdf_open", null, null) }
            }
        }
    }

    fun close() {
        closed = true
        channel?.setMethodCallHandler(null)
        channel = null
        pending.clear()
        claimed.clear()
        worker.shutdown()
    }
}
