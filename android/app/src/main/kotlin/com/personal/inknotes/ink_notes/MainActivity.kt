package com.personal.inknotes.ink_notes

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.UUID

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "inknotes/android_intents"
        private const val INCOMING_DIR = "incoming_intents"
        private const val MAX_FILENAME_LENGTH = 120
        private val UNSAFE_FILENAME_CHARS = Regex("[^A-Za-z0-9._-]")
        private val CONSECUTIVE_DOTS = Regex("\\.{2,}")
    }

    private var methodChannel: MethodChannel? = null
    private var pendingInitialIntent: Map<String, Any>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val launchIntent = intent
        if (launchIntent != null &&
            (launchIntent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0
        ) {
            pendingInitialIntent = resolveIncomingIntent(launchIntent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = resolveIncomingIntent(intent) ?: return
        val channel = methodChannel
        if (channel != null) {
            runOnUiThread {
                channel.invokeMethod("onNewIntent", payload)
            }
        } else {
            pendingInitialIntent = payload
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also { channel ->
                channel.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getInitialIntent" -> {
                            val payload = pendingInitialIntent
                            pendingInitialIntent = null
                            result.success(payload)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun resolveIncomingIntent(intent: Intent?): Map<String, Any>? {
        if (intent == null) return null
        val actionShortName =
            when (intent.action) {
                Intent.ACTION_VIEW -> "VIEW"
                Intent.ACTION_SEND -> "SEND"
                Intent.ACTION_SEND_MULTIPLE -> "SEND_MULTIPLE"
                else -> return null
            }

        val uris = extractUris(intent)
        if (uris.isEmpty()) return null

        val resolvedFiles =
            uris.mapNotNull { uri ->
                copyUriToCache(uri, intent.type)
            }
        if (resolvedFiles.isEmpty()) return null

        return mapOf(
            "action" to actionShortName,
            "files" to resolvedFiles,
        )
    }

    private fun extractUris(intent: Intent): List<Uri> {
        return when (intent.action) {
            Intent.ACTION_VIEW -> {
                val dataUri = intent.data
                if (dataUri != null) {
                    listOf(dataUri)
                } else {
                    extractClipDataUris(intent)
                }
            }
            Intent.ACTION_SEND -> {
                val streamUri =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                    }
                if (streamUri != null) {
                    listOf(streamUri)
                } else {
                    extractClipDataUris(intent).take(1)
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val streamUris =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                    }
                if (!streamUris.isNullOrEmpty()) {
                    streamUris.filterNotNull()
                } else {
                    extractClipDataUris(intent)
                }
            }
            else -> emptyList()
        }
    }

    private fun extractClipDataUris(intent: Intent): List<Uri> {
        val clipData = intent.clipData ?: return emptyList()
        val uris = ArrayList<Uri>(clipData.itemCount)
        for (i in 0 until clipData.itemCount) {
            clipData.getItemAt(i)?.uri?.let { uris.add(it) }
        }
        return uris
    }

    private fun copyUriToCache(uri: Uri, intentMimeType: String?): Map<String, String>? {
        val rawDisplayName = queryDisplayName(uri)
        val mimeType = resolveMimeType(uri, rawDisplayName, intentMimeType)
        if (!isSupportedMimeType(mimeType)) {
            return null
        }

        val safeName = sanitizeFilename(rawDisplayName, mimeType)
        val targetDir = File(cacheDir, INCOMING_DIR)
        if (!targetDir.exists() && !targetDir.mkdirs()) {
            return null
        }

        val outFile = File(targetDir, "${UUID.randomUUID()}_$safeName")
        return try {
            val inputStream = contentResolver.openInputStream(uri) ?: return null
            inputStream.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            }
            mapOf(
                "path" to outFile.absolutePath,
                "mimeType" to mimeType,
                "displayName" to safeName,
            )
        } catch (_: Exception) {
            runCatching { outFile.delete() }
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIndex >= 0 && cursor.moveToFirst()) {
                    val name = cursor.getString(nameIndex)
                    if (!name.isNullOrBlank()) {
                        return name
                    }
                }
            }
        } catch (_: Exception) {
            // Fall back to URI path segment if provider query fails or is denied.
        }
        return uri.lastPathSegment
    }

    private fun resolveMimeType(uri: Uri, rawDisplayName: String?, intentMimeType: String?): String {
        val resolverType =
            try {
                contentResolver.getType(uri)?.trim()?.lowercase(Locale.ROOT)
            } catch (_: Exception) {
                null
            }
        if (!resolverType.isNullOrBlank() &&
            resolverType != "application/octet-stream" &&
            resolverType != "*/*"
        ) {
            return resolverType
        }

        val extFromName =
            rawDisplayName
                ?.substringAfterLast('/')
                ?.substringAfterLast('\\')
                ?.substringAfterLast('.', "")
                ?.trim()
                ?.lowercase(Locale.ROOT)
        if (!extFromName.isNullOrBlank()) {
            val mappedType =
                MimeTypeMap.getSingleton()
                    .getMimeTypeFromExtension(extFromName)
                    ?.lowercase(Locale.ROOT)
            if (!mappedType.isNullOrBlank()) {
                return mappedType
            }
        }

        val normalizedIntentType = intentMimeType?.trim()?.lowercase(Locale.ROOT)
        if (!normalizedIntentType.isNullOrBlank() && normalizedIntentType != "*/*") {
            return normalizedIntentType
        }

        return resolverType ?: "application/octet-stream"
    }

    private fun isSupportedMimeType(mimeType: String): Boolean {
        val normalized = mimeType.lowercase(Locale.ROOT)
        return normalized == "application/pdf" || normalized.startsWith("image/")
    }

    private fun sanitizeFilename(rawName: String?, mimeType: String): String {
        val mimeExtension =
            MimeTypeMap.getSingleton()
                .getExtensionFromMimeType(mimeType.lowercase(Locale.ROOT))
                ?.lowercase(Locale.ROOT)
                ?.takeIf { it.isNotBlank() }

        val baseSegment =
            rawName
                ?.substringAfterLast('/')
                ?.substringAfterLast('\\')
                ?.trim()
                .orEmpty()

        var sanitized =
            baseSegment
                .replace(UNSAFE_FILENAME_CHARS, "_")
                .replace(CONSECUTIVE_DOTS, ".")
                .trimStart('.')

        if (sanitized.isBlank() || sanitized.all { it == '_' || it == '.' }) {
            sanitized =
                if (mimeExtension != null) {
                    "shared_file.$mimeExtension"
                } else {
                    "shared_file"
                }
        } else if (!sanitized.contains('.') && mimeExtension != null) {
            sanitized = "$sanitized.$mimeExtension"
        }

        if (sanitized.length > MAX_FILENAME_LENGTH) {
            val dotIndex = sanitized.lastIndexOf('.')
            if (dotIndex > 0 && sanitized.length - dotIndex <= 12) {
                val ext = sanitized.substring(dotIndex)
                val stem = sanitized.substring(0, MAX_FILENAME_LENGTH - ext.length)
                sanitized = "$stem$ext"
            } else {
                sanitized = sanitized.substring(0, MAX_FILENAME_LENGTH)
            }
        }

        return sanitized
    }
}
