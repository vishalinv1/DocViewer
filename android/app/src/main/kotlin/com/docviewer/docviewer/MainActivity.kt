
package com.docviewer.docviewer

import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL =
            "com.docviewer.docviewer/document"

        private const val TAG = "DOCVIEWER_DEBUG"
    }

    private var documentChannel: MethodChannel? = null

    // Documents wait here until Flutter is ready.
    private val pendingDocuments =
        mutableListOf<Map<String, String>>()

    private var flutterReady = false

    override fun configureFlutterEngine(
        flutterEngine: FlutterEngine
    ) {
        super.configureFlutterEngine(flutterEngine)

        documentChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        )

        documentChannel?.setMethodCallHandler { call, result ->

            when (call.method) {

                "getPendingDocuments" -> {

                    Log.d(TAG, "Flutter requested pending documents")

                    // Dart has registered its message handler.
                    flutterReady = true

                    val documents = pendingDocuments.toList()

                    pendingDocuments.clear()

                    result.success(documents)

                    // Deliver anything that arrived during the handshake.
                    deliverPendingDocuments()
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onCreate(
        savedInstanceState: android.os.Bundle?
    ) {
        super.onCreate(savedInstanceState)

        Log.d(TAG, "Activity created")

        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)

        setIntent(intent)

        Log.d(TAG, "New intent received")

        handleIncomingIntent(intent)
    }

    private fun handleIncomingIntent(intent: Intent?) {

        Log.d(TAG, "handleIncomingIntent called")
        Log.d(TAG, "Action: ${intent?.action}")
        Log.d(TAG, "URI: ${intent?.data}")
        Log.d(TAG, "MIME: ${intent?.type}")

        if (intent?.action != Intent.ACTION_VIEW) {
            Log.d(TAG, "Ignoring non-VIEW intent")
            return
        }

        val uri = intent.data

        if (uri == null) {
            Log.e(TAG, "Incoming URI is null")
            return
        }

        try {

            val fileName = getFileName(uri)

            val mimeType = contentResolver.getType(uri)
                ?: intent.type
                ?: "application/octet-stream"

            val rawExtension = fileName
                .substringAfterLast(".", "")
                .lowercase(Locale.ROOT)

            val extension = if (
                rawExtension.matches(Regex("[a-z0-9]{1,10}"))
            ) {
                rawExtension
            } else {
                "pdf"
            }

            val directory = File(
                cacheDir,
                "incoming_documents"
            )

            if (!directory.exists() && !directory.mkdirs()) {
                throw Exception("Could not create document cache directory")
            }

            val outputFile = File.createTempFile(
                "incoming_",
                ".$extension",
                directory
            )

            Log.d(TAG, "Copying document: $fileName")

            val inputStream = contentResolver.openInputStream(uri)
                ?: throw Exception("Unable to read selected document")

            inputStream.use { input ->

                outputFile.outputStream().buffered().use { output ->

                    input.copyTo(output)

                }
            }

            Log.d(
                TAG,
                "PDF copied successfully: ${outputFile.absolutePath}"
            )

            val document = mapOf(
                "path" to outputFile.absolutePath,
                "fileName" to fileName,
                "mimeType" to mimeType
            )

            // Always queue first. Never send before Dart is ready.
            pendingDocuments.add(document)

            deliverPendingDocuments()

        } catch (e: Exception) {

            Log.e(TAG, "Failed to receive incoming document", e)

        }
    }

    private fun deliverPendingDocuments() {

        if (!flutterReady) {
            Log.d(TAG, "Flutter not ready; keeping documents queued")
            return
        }

        val channel = documentChannel ?: return

        if (pendingDocuments.isEmpty()) return

        val documents = pendingDocuments.toList()

        pendingDocuments.clear()

        for (document in documents) {

            Log.d(
                TAG,
                "Sending document to Flutter: ${document["fileName"]}"
            )

            channel.invokeMethod(
                "onDocumentReceived",
                document
            )
        }
    }

    private fun getFileName(uri: Uri): String {

        var name = "document.pdf"

        contentResolver.query(
            uri,
            null,
            null,
            null,
            null
        )?.use { cursor ->

            val nameIndex = cursor.getColumnIndex(
                OpenableColumns.DISPLAY_NAME
            )

            if (cursor.moveToFirst() && nameIndex >= 0) {

                name = cursor.getString(nameIndex)
                    ?: "document.pdf"

            }
        }

        return name
    }
}
