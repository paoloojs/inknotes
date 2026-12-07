package io.github.paoloojs.inknotes

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.UUID

/**
 * Copies incoming `content://` and `file://` URIs into the app's private
 * `incoming_intents` cache directory with MIME filtering, filename
 * sanitization, strict streaming size caps, and stale-cache cleanup.
 *
 * All I/O methods on this class are blocking and must be invoked on a
 * background thread.
 */
internal class IncomingContentCopier(
    private val context: Context,
    private val maxFileBytes: Long = DEFAULT_MAX_FILE_BYTES,
    private val incomingDirName: String = INCOMING_DIR,
    private val cacheMaxAgeMs: Long = CACHE_MAX_AGE_MS,
) {
    companion object {
        const val INCOMING_DIR = "incoming_intents"
        const val DEFAULT_MAX_FILE_BYTES = 100L * 1024L * 1024L
        private const val MAX_FILENAME_LENGTH = 120
        private const val COPY_BUFFER_SIZE = 8 * 1024
        private const val CACHE_MAX_AGE_MS = 24L * 60L * 60L * 1000L
        private val UNSAFE_FILENAME_CHARS = Regex("[^A-Za-z0-9._-]")
        private val CONSECUTIVE_DOTS = Regex("\\.{2,}")
    }

    sealed class CopyOutcome {
        data class Copied(val file: Map<String, String>) : CopyOutcome()

        data class TooLarge(val displayName: String) : CopyOutcome()

        data object Ignored : CopyOutcome()
    }

    fun cleanupIncomingCache() {
        runCatching {
            val targetDir = File(context.cacheDir, incomingDirName)
            if (!targetDir.exists() || !targetDir.isDirectory) return
            val cutoffMillis = System.currentTimeMillis() - cacheMaxAgeMs
            val children = targetDir.listFiles() ?: return
            for (file in children) {
                if (file.isFile && file.lastModified() < cutoffMillis) {
                    runCatching { file.delete() }
                }
            }
        }
    }

    fun copyUriToCache(uri: Uri, intentMimeType: String?): CopyOutcome {
        val rawDisplayName = queryDisplayName(uri)
        val mimeType = resolveMimeType(uri, rawDisplayName, intentMimeType)
        if (!isSupportedMimeType(mimeType)) {
            return CopyOutcome.Ignored
        }

        val safeName = sanitizeFilename(rawDisplayName, mimeType)
        val declaredSize = queryDeclaredSize(uri)
        if (declaredSize != null && declaredSize > maxFileBytes) {
            return CopyOutcome.TooLarge(safeName)
        }

        val targetDir = File(context.cacheDir, incomingDirName)
        if (!targetDir.exists() && !targetDir.mkdirs()) {
            return CopyOutcome.Ignored
        }

        val outFile = File(targetDir, "${UUID.randomUUID()}_$safeName")
        var aborted = false
        var exceededLimit = false
        return try {
            val inputStream =
                context.contentResolver.openInputStream(uri) ?: return CopyOutcome.Ignored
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
                        if (totalBytes > maxFileBytes) {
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
            context.contentResolver.query(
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
            context.contentResolver.query(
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

    private fun resolveMimeType(
        uri: Uri,
        rawDisplayName: String?,
        intentMimeType: String?,
    ): String {
        val resolverType =
            try {
                context.contentResolver.getType(uri)?.trim()?.lowercase(Locale.ROOT)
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
