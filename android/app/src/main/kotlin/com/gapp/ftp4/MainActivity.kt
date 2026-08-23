package com.gapp.ftp4

import android.Manifest
import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Writing into the phone's real Downloads folder needs platform APIs Dart
 * cannot reach: MediaStore on API 29+ (direct writes to /Download are blocked
 * there), the public directory plus a media scan below that.
 *
 * Channel `com.gapp.ftp4/exports`, method `saveToDownloads(fileName,
 * mimeType, bytes)` → the user-facing path, e.g. `Download/FTP4_Ride.fit`.
 * The payload is a ByteArray so the binary FIT survives intact; the Dart
 * side UTF-8-encodes the TCX onto the same path.
 */
class MainActivity : FlutterActivity() {

    private companion object {
        const val CHANNEL = "com.gapp.ftp4/exports"
        const val REQUEST_WRITE_STORAGE = 4001
    }

    /** Set while an API < 29 save waits for the storage permission dialog. */
    private var pendingResult: MethodChannel.Result? = null
    private var pendingSave: Triple<String, String, ByteArray>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "saveToDownloads") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val fileName = call.argument<String>("fileName")
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                val bytes = call.argument<ByteArray>("bytes")
                if (fileName.isNullOrBlank() || bytes == null) {
                    result.error("bad_args", "fileName and bytes are required.", null)
                    return@setMethodCallHandler
                }

                // API < 29 writes to the public directory, which is a runtime
                // permission; ask once and finish the save from
                // onRequestPermissionsResult.
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
                    checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                    PackageManager.PERMISSION_GRANTED
                ) {
                    pendingResult = result
                    pendingSave = Triple(fileName, mimeType, bytes)
                    requestPermissions(
                        arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                        REQUEST_WRITE_STORAGE,
                    )
                    return@setMethodCallHandler
                }

                respondWithSave(result, fileName, mimeType, bytes)
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_WRITE_STORAGE) return

        val result = pendingResult
        val save = pendingSave
        pendingResult = null
        pendingSave = null
        if (result == null || save == null) return

        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            respondWithSave(result, save.first, save.second, save.third)
        } else {
            result.error(
                "permission_denied",
                "Storage permission is needed to save into Downloads.",
                null,
            )
        }
    }

    private fun respondWithSave(
        result: MethodChannel.Result,
        fileName: String,
        mimeType: String,
        bytes: ByteArray,
    ) {
        try {
            result.success(saveToDownloads(fileName, mimeType, bytes))
        } catch (e: Exception) {
            result.error("save_failed", e.message ?: "Could not save to Downloads.", null)
        }
    }

    /** Returns the user-facing path, e.g. `Download/FTP4_Ride.fit`. */
    private fun saveToDownloads(fileName: String, mimeType: String, bytes: ByteArray): String {
        val folder = Environment.DIRECTORY_DOWNLOADS

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.RELATIVE_PATH, folder)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("The Downloads folder is not available.")
            try {
                val stream = resolver.openOutputStream(uri)
                    ?: throw IllegalStateException("Could not open $fileName for writing.")
                stream.use { it.write(bytes) }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }

            // MediaStore de-duplicates display names itself (`file (1).tcx`),
            // so report back whatever it actually stored.
            val storedName = resolver.query(
                uri,
                arrayOf(MediaStore.Downloads.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            } ?: fileName
            return "$folder/$storedName"
        }

        @Suppress("DEPRECATION")
        val dir = Environment.getExternalStoragePublicDirectory(folder)
        if (!dir.exists() && !dir.mkdirs()) {
            throw IllegalStateException("The Downloads folder is not available.")
        }

        // No MediaStore below API 29: de-duplicate the name ourselves.
        val base = fileName.substringBeforeLast('.')
        val extension = fileName.substringAfterLast('.', "")
        var file = File(dir, fileName)
        var counter = 1
        while (file.exists()) {
            val candidate =
                if (extension.isEmpty()) "$base ($counter)" else "$base ($counter).$extension"
            file = File(dir, candidate)
            counter++
        }

        file.writeBytes(bytes)
        // Make it show up in file managers right away.
        MediaScannerConnection.scanFile(this, arrayOf(file.absolutePath), arrayOf(mimeType), null)
        return "$folder/${file.name}"
    }
}
