package com.paperfactory.erp.paper_factory_mobile

import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import com.paperfactory.erp.paper_factory_mobile.apkupdate.ApkUpdateChannel
import com.paperfactory.erp.paper_factory_mobile.devicekey.DeviceKeyChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Storage Access Framework bridge for user-facing `.mfb` backup files.
 *
 * Exports open the system "Save to" picker (ACTION_CREATE_DOCUMENT): the
 * destination is always user-selected, and the system picker itself asks for
 * confirmation before replacing an existing file, so this app never
 * overwrites anything silently. Imports open the system document picker
 * (ACTION_OPEN_DOCUMENT) and return the raw UTF-8 text of the picked file;
 * every further check (format, version, factory identity, integrity,
 * passphrase, restore confirmation) happens in Dart against the validated
 * backup pipeline.
 *
 * Cancellation is signalled by a `null` result, and the caller keeps the
 * existing local backup copy untouched.
 *
 * The channel is purely a file-transfer gate: it never exposes plaintext
 * database files, passwords, private keys, refresh tokens, or sessions — the
 * encrypted backup text is the only payload that flows through it.
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "paperfactory/backup_saf"
        private const val EXPORT_REQUEST = 4741
        private const val IMPORT_REQUEST = 4742
    }

    private var pendingExport: PendingTransfer? = null
    private var pendingImport: PendingTransfer? = null
    private var deviceKeyChannel: DeviceKeyChannel? = null
    private var apkUpdateChannel: ApkUpdateChannel? = null

    private class PendingTransfer(val result: MethodChannel.Result) {
        var payload: String? = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Licensing device identity. This is a separate channel from the SAF
        // backup bridge below and never shares its handler.
        deviceKeyChannel = DeviceKeyChannel().also { it.register(flutterEngine) }
        apkUpdateChannel = ApkUpdateChannel(this).also { it.register(flutterEngine) }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "exportBackup" -> {
                    val pending = pendingExport
                    if (pending != null) {
                        result.error("busy", "A transfer dialog is already open.", null)
                        return@setMethodCallHandler
                    }
                    val fileName = call.argument<String>("fileName")
                    val content = call.argument<String>("content")
                    if (fileName.isNullOrEmpty() || content.isNullOrEmpty()) {
                        result.error("invalidArgs", "fileName and content are required.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent =
                            Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "application/octet-stream"
                                putExtra(Intent.EXTRA_TITLE, fileName)
                            }
                        val holder = PendingTransfer(result)
                        holder.payload = content
                        pendingExport = holder
                        startActivityForResult(intent, EXPORT_REQUEST)
                    } catch (error: Exception) {
                        result.error("pickerUnavailable", error.message, null)
                    }
                }
                "importBackup" -> {
                    if (pendingImport != null) {
                        result.error("busy", "A transfer dialog is already open.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "application/octet-stream",
                                    "application/json",
                                ),
                            )
                        }
                        pendingImport = PendingTransfer(result)
                        startActivityForResult(intent, IMPORT_REQUEST)
                    } catch (error: Exception) {
                        result.error("pickerUnavailable", error.message, null)
                    }
                }
                "isAvailable" -> result.success(true)
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        apkUpdateChannel?.dispose()
        apkUpdateChannel = null
        deviceKeyChannel?.dispose()
        deviceKeyChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val uri = data?.data
        when (requestCode) {
            EXPORT_REQUEST -> {
                val pending = pendingExport
                pendingExport = null
                if (pending == null) return
                if (resultCode != RESULT_OK || uri == null) {
                    // Cancelled: null tells the caller to keep the local copy
                    // and show no success message.
                    pending.result.success(null)
                    return
                }
                try {
                    writeExport(uri, pending.payload ?: "")
                    // The display name comes from the document provider, so the
                    // user sees exactly what was created on disk.
                    pending.result.success(
                        mapOf(
                            "saved" to true,
                            "name" to queryDisplayName(uri),
                        ),
                    )
                } catch (error: Exception) {
                    pending.result.error("exportWriteFailed", error.message, null)
                }
            }
            IMPORT_REQUEST -> {
                val pending = pendingImport
                pendingImport = null
                if (pending == null) return
                if (resultCode != RESULT_OK || uri == null) {
                    pending.result.success(null)
                    return
                }
                try {
                    pending.result.success(
                        mapOf(
                            "content" to readImport(uri),
                            "name" to queryDisplayName(uri),
                        ),
                    )
                } catch (error: Exception) {
                    pending.result.error("importReadFailed", error.message, null)
                }
            }
        }
    }

    private fun writeExport(uri: Uri, content: String) {
        // ACTION_CREATE_DOCUMENT creates its own document when one with the
        // chosen name does not exist; if the user explicitly confirms
        // replacing an existing one, the provider returns that URI. Either
        // way this app only writes the single user-approved location.
        contentResolver.openOutputStream(uri, "wt")?.use { stream ->
            stream.write(content.toByteArray(Charsets.UTF_8))
            stream.flush()
        } ?: throw IllegalStateException("The chosen document could not be opened for writing.")
    }

    private fun readImport(uri: Uri): String {
        val builder = StringBuilder()
        contentResolver.openInputStream(uri)?.use { stream ->
            java.io.BufferedReader(
                java.io.InputStreamReader(stream, Charsets.UTF_8),
            ).use { reader ->
                val buffer = CharArray(8192)
                while (true) {
                    val read = reader.read(buffer)
                    if (read < 0) break
                    builder.append(buffer, 0, read)
                }
            }
        } ?: throw IllegalStateException("The document could not be opened.")
        return builder.toString()
    }

    private fun queryDisplayName(uri: Uri): String {
        return try {
            contentResolver.query(
                uri,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (error: Exception) {
            null
        } ?: "backup.mfb"
    }
}
