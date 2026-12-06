package io.github.paoloojs.inknotes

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
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "inknotes/android_intents"
        private const val INCOMING_DIR = "incoming_intents"
        private const val MAX_FILENAME_LENGTH = 120
        private const val MAX_INTENT_FILE_MB = 100
        private const val MAX_INTENT_FILE_BYTES = 100L * 1024L * 1024L
        private const val ERROR_FILE_TOO_LARGE = "file_too_large"
        private const val COPY_BUFFER_SIZE = 8 * 1024
        private const val CACHE_MAX_AGE_MS = 24L * 60L * 60L * 1000L
        private val UNSAFE_FILENAME_CHARS = Regex("[^A-Za-z0-9._-]")
        private val CONSECUTIVE_DOTS = Regex("\\.{2,}")
    }

    private val intentExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val intentLock = Any()

    private var methodChannel: MethodChannel? = null
    private var initialIntentInFlight: Boolean = false
    private var pendingInitialIntent: Map<String, Any>? = null
    private var pendingInitialResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val launchIntent = intent
        if (launchIntent != null &&
            (launchIntent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0 &&
            isSupportedIntentAction(launchIntent.action)
        ) {
            synchronized(intentLock) {
                initialIntentInFlight = true
            }
            val submitted =
                submitIntentTask {
                    val payload = runCatching { resolveIncomingIntent(launchIntent) }.getOrNull()
                    var resultToComplete: MethodChannel.Result? = null
                    synchronized(intentLock) {
                        initialIntentInFlight = false
                        val awaitingResult = pendingInitialResult
                        if (awaitingResult != null) {
                            pendingInitialResult = null
                            resultToComplete = awaitingResult
                        } else if (payload != null && pendingInitialIntent == null) {
                            pendingInitialIntent = payload
                        }
                    }
                    val targetResult = resultToComplete
                    if (targetResult != null) {
                        runOnUiThread {
                            val channelAttached = synchronized(intentLock) { methodChannel != null }
                            if (channelAttached) {
                                targetResult.success(payload)
                            } else if (payload != null) {
                                synchronized(intentLock) {
                                    if (pendingInitialIntent == null) {
                                        pendingInitialIntent = payload
                                    }
                                }
                            }
                        }
                    }
                }
            if (!submitted) {
                synchronized(intentLock) {
                    initialIntentInFlight = false
                }
            }
        }
        submitIntentTask {
            cleanupIncomingCache()
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (!isSupportedIntentAction(intent.action)) {
            return
        }
        submitIntentTask {
            val payload =
                runCatching { resolveIncomingIntent(intent) }.getOrNull()
                    ?: return@submitIntentTask
            val channel =
                synchronized(intentLock) {
                    val currentChannel = methodChannel
                    if (currentChannel == null) {
                        pendingInitialIntent = payload
                    }
                    currentChannel
                }
            if (channel != null) {
                runOnUiThread {
                    val activeChannel = synchronized(intentLock) { methodChannel }
                    if (activeChannel != null) {
                        activeChannel.invokeMethod("onNewIntent", payload)
                    } else {
                        synchronized(intentLock) {
                            pendingInitialIntent = payload
                        }
                    }
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also { ch ->
                ch.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getInitialIntent" -> {
                            var immediatePayload: Map<String, Any>? = null
                            var shouldReplyImmediately = false
                            var supersededResult: MethodChannel.Result? = null
                            synchronized(intentLock) {
                                if (initialIntentInFlight) {
                                    supersededResult = pendingInitialResult
                                    pendingInitialResult = result
                                } else {
                                    immediatePayload = pendingInitialIntent
                                    pendingInitialIntent = null
                                    shouldReplyImmediately = true
                                }
                            }
                            supersededResult?.success(null)
                            if (shouldReplyImmediately) {
                                result.success(immediatePayload)
                            }
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        synchronized(intentLock) {
            methodChannel = channel
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        synchronized(intentLock) {
            methodChannel?.setMethodCallHandler(null)
            methodChannel = null
            pendingInitialResult = null
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        synchronized(intentLock) {
            pendingInitialResult = null
        }
        intentExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun submitIntentTask(task: () -> Unit): Boolean {
        if (intentExecutor.isShutdown) {
            return false
        }
        return try {
            intentExecutor.execute(task)
            true
        } catch (_: RejectedExecutionException) {
            false
        }
    }

    private fun cleanupIncomingCache() {
        runCatching {
            val targetDir = File(cacheDir, INCOMING_DIR)
            if (!targetDir.exists() || !targetDir.isDirectory) return
            val cutoffMillis = System.currentTimeMillis() - CACHE_MAX_AGE_MS
            val children = targetDir.listFiles() ?: return
            for (file in children) {
                if (file.isFile && file.lastModified() < cutoffMillis) {
                    runCatching { file.delete() }
                }
            }
        }
    }

    private fun isSupportedIntentAction(action: String?): Boolean {
        return action == Intent.ACTION_VIEW ||
            action == Intent.ACTION_SEND ||
            action == Intent.ACTION_SEND_MULTIPLE
    }

    private sealed class CopyOutcome {
        data class Copied(val file: Map<String, String>) : CopyOutcome()
        data class TooLarge(val displayName: String) : CopyOutcome()
        data object Ignored : CopyOutcome()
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

        val resolvedFiles = mutableListOf<Map<String, String>>()
        val oversizedFiles = mutableListOf<String>()
        for (uri in uris) {
            when (val outcome = copyUriToCache(uri, intent.type)) {
                is CopyOutcome.Copied -> resolvedFiles.add(outcome.file)
                is CopyOutcome.TooLarge -> oversizedFiles.add(outcome.displayName)
                CopyOutcome.Ignored -> Unit
            }
        }
        if (resolvedFiles.isEmpty() && oversizedFiles.isEmpty()) return null

        val payload = linkedMapOf<String, Any>(
            "action" to actionShortName,
            "files" to resolvedFiles,
        )
        if (oversizedFiles.isNotEmpty()) {
            payload["errorCode"] = ERROR_FILE_TOO_LARGE
            payload["maxSizeMb"] = MAX_INTENT_FILE_MB
            payload["oversizedFiles"] = oversizedFiles
        }
        return payload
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

    private fun copyUriToCache(uri: Uri, intentMimeType: String?): CopyOutcome {
        val rawDisplayName = queryDisplayName(uri)
        val mimeType = resolveMimeType(uri, rawDisplayName, intentMimeType)
        if (!isSupportedMimeType(mimeType)) {
            return CopyOutcome.Ignored
        }

        val safeName = sanitizeFilename(rawDisplayName, mimeType)
        val declaredSize = queryDeclaredSize(uri)
        if (declaredSize != null && declaredSize > MAX_INTENT_FILE_BYTES) {
            return CopyOutcome.TooLarge(safeName)
        }

        val targetDir = File(cacheDir, INCOMING_DIR)
        if (!targetDir.exists() && !targetDir.mkdirs()) {
            return CopyOutcome.Ignored
        }

        val outFile = File(targetDir, "${UUID.randomUUID()}_$safeName")
        var aborted = false
        var exceededLimit = false
        return try {
            val inputStream = contentResolver.openInputStream(uri) ?: return CopyOutcome.Ignored
            inputStream.use { input ->
                FileOutputStream(outFile).use { output ->
                    val buffer = ByteArray(COPY_BUFFER_SIZE)
                    var totalBytes = 0L
                    while (true) {
                        if (Thread.currentThread().isInterrupted) {
                            aborted = true
                            break
                        }
                        val bytesRead = input.read(buffer)
                        if (bytesRead == -1) break
                        totalBytes += bytesRead
                        if (totalBytes > MAX_INTENT_FILE_BYTES) {
                            aborted = true
                            exceededLimit = true
                            break
                        }
                        output.write(buffer, 0, bytesRead)
                    }
                    if (!aborted) {
                        output.flush()
                    }
                }
            }
            if (aborted) {
                runCatching { outFile.delete() }
                return if (exceededLimit) {
                    CopyOutcome.TooLarge(safeName)
                } else {
                    CopyOutcome.Ignored
                }
            }
            CopyOutcome.Copied(
                mapOf(
                    "path" to outFile.absolutePath,
                    "mimeType" to mimeType,
                    "displayName" to safeName,
                ),
            )
        } catch (_: Exception) {
            runCatching { outFile.delete() }
            CopyOutcome.Ignored
        }
    }

    private fun queryDeclaredSize(uri: Uri): Long? {
        return try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { cursor ->
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeIndex >= 0 && cursor.moveToFirst() && !cursor.isNull(sizeIndex)) {
                    cursor.getLong(sizeIndex)
                } else {
                    null
                }
            }
        } catch (_: Exception) {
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
