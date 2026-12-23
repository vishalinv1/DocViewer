package com.docviewer.docviewer

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "com.docviewer.docviewer/document"
        private const val TAG = "DOCVIEWER_DEBUG"
        private const val PICK_PDF = 4101
        private const val SAVE_COPY = 4102
    }

    private var documentChannel: MethodChannel? = null
    private var pickResult: MethodChannel.Result? = null
    private var saveResult: MethodChannel.Result? = null
    private var savePath: String? = null

    // Documents wait here until Flutter is ready.
    private val pendingDocuments = mutableListOf<Map<String, String>>()
    private var flutterReady = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        documentChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        )

        documentChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPendingDocuments" -> {
                    flutterReady = true
                    val documents = pendingDocuments.toList()
                    pendingDocuments.clear()
                    result.success(documents)
                    deliverPendingDocuments()
                }
                "pickPdf" -> pickPdf(result)
                "renameDocument" -> renameDocument(
                    call.argument<String>("uri"),
                    call.argument<String>("newName"),
                    result
                )
                "saveCopy" -> saveCopy(
                    call.argument<String>("path"),
                    call.argument<String>("newName"),
                    result
                )
                "deleteDocument" -> deleteDocument(
                    call.argument<String>("uri"),
                    result
                )
                "readOffice" -> {
                    val path = call.argument<String>("path")!!
                    val password = call.argument<String>("password")
                    Thread {
                        try {
                            val content = OfficeReader.read(path, password)
                            runOnUiThread { result.success(content) }
                        } catch (e: PasswordException) {
                            val code = if (e.wrong) "wrong_password" else "password_required"
                            runOnUiThread { result.error(code, e.message, null) }
                        } catch (e: Throwable) {
                            Log.e(TAG, "Unable to read file", e)
                            runOnUiThread { result.error("read", e.message, null) }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val uri = intent.data ?: return

        try {
            pendingDocuments.add(copyToCache(uri))
            deliverPendingDocuments()
        } catch (e: Exception) {
            Log.e(TAG, "Failed to receive incoming document", e)
        }
    }

    private fun pickPdf(result: MethodChannel.Result) {
        if (pickResult != null) {
            result.error("busy", "The file picker is already open.", null)
            return
        }
        pickResult = result

        val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf(
                    "application/pdf", "text/csv", "text/comma-separated-values",
                    "text/x-csv", "application/csv", "application/vnd.ms-excel",
                    "application/vnd.ms-powerpoint",
                    "application/vnd.openxmlformats-officedocument.presentationml.presentation",
                    "application/msword",
                    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    "application/vnd.ms-excel.sheet.macroEnabled.12",
                    "application/vnd.ms-excel.sheet.macroenabled.12"
                )
            )
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
        }
        startActivityForResult(picker, PICK_PDF)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == SAVE_COPY) {
            finishSaveCopy(if (resultCode == Activity.RESULT_OK) data?.data else null)
            return
        }

        if (requestCode != PICK_PDF) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }

        val result = pickResult ?: return
        pickResult = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }

        // Copy off the main thread so large PDFs don't freeze the app.
        Thread {
            try {
                val document = copyToCache(uri)
                runOnUiThread { result.success(document) }
            } catch (e: Exception) {
                runOnUiThread { result.error("open", e.message, null) }
            }
        }.start()
    }

    private fun renameDocument(
        uriText: String?,
        newName: String?,
        result: MethodChannel.Result
    ) {
        val uri = uriText?.let { Uri.parse(it) }

        if (uri == null || newName == null || !canRename(uri)) {
            result.error("read_only", "This file is read-only.", null)
            return
        }

        try {
            val newUri = DocumentsContract.renameDocument(
                contentResolver,
                uri,
                newName
            ) ?: throw Exception("Rename failed")

            val actualName = runCatching { getFileName(newUri) }
                .getOrDefault(newName)

            result.success(
                mapOf("uri" to newUri.toString(), "fileName" to actualName)
            )
        } catch (e: SecurityException) {
            result.error("read_only", "This file is read-only.", null)
        } catch (e: Exception) {
            Log.e(TAG, "Rename failed", e)
            result.error(
                "rename",
                "Rename failed. A file with that name may already exist.",
                null
            )
        }
    }

    // Only Android "document" links with the rename flag can be renamed.
    private fun canRename(uri: Uri): Boolean = runCatching {
        DocumentsContract.isDocumentUri(this, uri) &&
                contentResolver.query(
                    uri,
                    arrayOf(DocumentsContract.Document.COLUMN_FLAGS),
                    null, null, null
                )?.use {
                    it.moveToFirst() && it.getInt(0) and
                            DocumentsContract.Document.FLAG_SUPPORTS_RENAME != 0
                } == true
    }.getOrDefault(false)

    private fun saveCopy(path: String?, newName: String?, result: MethodChannel.Result) {
        if (path == null || newName == null || saveResult != null) {
            result.error("save", "Unable to save a copy.", null)
            return
        }
        saveResult = result
        savePath = path

        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = android.webkit.MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(newName.substringAfterLast('.').lowercase())
                ?: "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, newName)
        }
        startActivityForResult(intent, SAVE_COPY)
    }

    private fun finishSaveCopy(uri: Uri?) {
        val result = saveResult ?: return
        val path = savePath
        saveResult = null
        savePath = null

        if (uri == null || path == null) {
            result.success(null)
            return
        }

        Thread {
            try {
                val output = contentResolver.openOutputStream(uri)
                    ?: throw Exception("Unable to write file")
                output.use { out -> File(path).inputStream().use { it.copyTo(out) } }

                val saved = mapOf("uri" to uri.toString(), "fileName" to getFileName(uri))
                runOnUiThread { result.success(saved) }
            } catch (e: Exception) {
                Log.e(TAG, "Save copy failed", e)
                runOnUiThread { result.error("save", "Unable to save a copy.", null) }
            }
        }.start()
    }

    private fun deleteDocument(uriText: String?, result: MethodChannel.Result) {
        val uri = uriText?.let { Uri.parse(it) }

        val canDelete = uri != null && runCatching {
            DocumentsContract.isDocumentUri(this, uri) &&
                    contentResolver.query(
                        uri,
                        arrayOf(DocumentsContract.Document.COLUMN_FLAGS),
                        null, null, null
                    )?.use {
                        it.moveToFirst() && it.getInt(0) and
                                DocumentsContract.Document.FLAG_SUPPORTS_DELETE != 0
                    } == true
        }.getOrDefault(false)

        if (uri == null || !canDelete) {
            result.error("read_only", "This file is read-only.", null)
            return
        }

        try {
            if (!DocumentsContract.deleteDocument(contentResolver, uri)) {
                throw Exception("Provider refused to delete")
            }
            result.success(true)
        } catch (e: SecurityException) {
            result.error("read_only", "This file is read-only.", null)
        } catch (e: Exception) {
            Log.e(TAG, "Delete failed", e)
            result.error("delete", "Unable to delete this file.", null)
        }
    }

    private fun copyToCache(uri: Uri): Map<String, String> {
        val fileName = getFileName(uri)

        val directory = File(cacheDir, "incoming_documents")
        if (!directory.exists() && !directory.mkdirs()) {
            throw Exception("Could not create document cache directory")
        }

        val mimeType = contentResolver.getType(uri) ?: ""
        val lowerName = fileName.lowercase()
        val office = Regex("\\.(docx?|xls[xm]?|pptx?)$").find(lowerName)?.value
        val officeType = when {
            mimeType == "application/msword" -> ".doc"
            mimeType.endsWith("wordprocessingml.document") -> ".docx"
            mimeType.endsWith("spreadsheetml.sheet") -> ".xlsx"
            mimeType.lowercase().endsWith("macroenabled.12") -> ".xlsm"
            mimeType == "application/vnd.ms-excel" -> ".xls"
            mimeType == "application/vnd.ms-powerpoint" -> ".ppt"
            mimeType.endsWith("presentationml.presentation") -> ".pptx"
            else -> null
        }
        val extension = when {
            office != null -> office
            lowerName.endsWith(".csv") -> ".csv"
            lowerName.endsWith(".pdf") || mimeType == "application/pdf" -> ".pdf"
            mimeType.contains("csv") || mimeType.contains("comma-separated") -> ".csv"
            officeType != null -> officeType
            else -> throw Exception("This file type is not supported")
        }

        val outputFile = File.createTempFile("incoming_", extension, directory)
        val inputStream = contentResolver.openInputStream(uri)
            ?: throw Exception("Unable to read selected document")

        inputStream.use { input ->
            outputFile.outputStream().buffered().use { input.copyTo(it) }
        }

        return mapOf(
            "path" to outputFile.absolutePath,
            "fileName" to fileName,
            "mimeType" to mimeType,
            "uri" to uri.toString()
        )
    }

    private fun deliverPendingDocuments() {
        if (!flutterReady) return
        val channel = documentChannel ?: return

        val documents = pendingDocuments.toList()
        pendingDocuments.clear()

        for (document in documents) {
            channel.invokeMethod("onDocumentReceived", document)
        }
    }

    private fun getFileName(uri: Uri): String {
        var name = "document.pdf"

        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (cursor.moveToFirst() && nameIndex >= 0) {
                name = cursor.getString(nameIndex) ?: "document.pdf"
            }
        }

        return name
    }
}