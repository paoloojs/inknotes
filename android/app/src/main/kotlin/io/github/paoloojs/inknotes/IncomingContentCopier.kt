// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
package io.github.paoloojs.inknotes

import android.annotation.TargetApi
import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.UUID

/**
 * Copies incoming `content://` (and defense-in-depth validated `file://`) URIs
 * into the app's private `incoming_intents` cache directory with private-path
 * rejection, MIME filtering, filename sanitization, strict streaming size caps,
 * and stale-cache cleanup.
 *
 * All I/O methods on this class are blocking and must be invoked on a
 * background thread.
 */
internal open class IncomingContentCopier(
    private val context: Context,
    private val maxFileBytes: Long = DEFAULT_MAX_FILE_BYTES,
    private val incomingDirName: String = INCOMING_DIR,
    private val cacheMaxAgeMs: Long = CACHE_MAX_AGE_MS,
    private val sdkInt: Int = Build.VERSION.SDK_INT,
    private val mimeTypeForExtension: (String) -> String? = ::defaultMimeTypeFromExtension,
    private val extensionForMimeType: (String) -> String? = ::defaultExtensionFromMimeType,
) {
    companion object {
        const val INCOMING_DIR = "incoming_intents"
        const val DEFAULT_MAX_FILE_BYTES = 100L * 1024L * 1024L
        private const val MAX_FILENAME_LENGTH = 120
        private const val COPY_BUFFER_SIZE = 8 * 1024
        private const val CACHE_MAX_AGE_MS = 24L * 60L * 60L * 1000L
        private val UNSAFE_FILENAME_CHARS = Regex("[^A-Za-z0-9._-]")
        private val UNSAFE_EXTENSION_CHARS = Regex("[^a-z0-9]")
        private val CONSECUTIVE_DOTS = Regex("\\.{2,}")
        private val RESERVED_BASENAMES =
            Regex("^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$", RegexOption.IGNORE_CASE)
        private val SYSTEM_PSEUDO_DIRS = listOf("/proc", "/sys", "/dev")
        private val FALLBACK_EXT_TO_MIME =
            mapOf(
                "pdf" to "application/pdf",
                "png" to "image/png",
                "jpg" to "image/jpeg",
                "jpeg" to "image/jpeg",
                "webp" to "image/webp",
                "gif" to "image/gif",
                "bmp" to "image/bmp",
                "heic" to "image/heic",
                "heif" to "image/heif",
            )
        private val FALLBACK_MIME_TO_EXT =
            mapOf(
                "application/pdf" to "pdf",
                "image/png" to "png",
                "image/jpeg" to "jpg",
                "image/webp" to "webp",
                "image/gif" to "gif",
                "image/bmp" to "bmp",
                "image/heic" to "heic",
                "image/heif" to "heif",
            )

        private fun defaultMimeTypeFromExtension(extension: String): String? {
            val normalized = extension.lowercase(Locale.ROOT)
            val mapped =
                runCatching {
                    MimeTypeMap.getSingleton()?.getMimeTypeFromExtension(normalized)
                }.getOrNull()
            if (!mapped.isNullOrBlank()) {
                return mapped.lowercase(Locale.ROOT)
            }
            return FALLBACK_EXT_TO_MIME[normalized]
        }

        private fun defaultExtensionFromMimeType(mimeType: String): String? {
            val normalized = mimeType.lowercase(Locale.ROOT)
            val mapped =
                runCatching {
                    MimeTypeMap.getSingleton()?.getExtensionFromMimeType(normalized)
                }.getOrNull()
            if (!mapped.isNullOrBlank()) {
                return mapped.lowercase(Locale.ROOT)
            }
            return FALLBACK_MIME_TO_EXT[normalized]
        }

        internal fun isPathEqualOrInside(
            candidateCanonicalPath: String,
            directoryCanonicalPath: String,
        ): Boolean {
            if (candidateCanonicalPath.isEmpty() || directoryCanonicalPath.isEmpty()) {
                return false
            }
            if (candidateCanonicalPath == directoryCanonicalPath) {
                return true
            }
            val directoryPrefix =
                if (directoryCanonicalPath.endsWith(File.separator)) {
                    directoryCanonicalPath
                } else {
                    directoryCanonicalPath + File.separator
                }
            return candidateCanonicalPath.startsWith(directoryPrefix)
        }

        private fun isSystemPseudoPath(canonicalPath: String): Boolean {
            val normalized = canonicalPath.replace('\\', '/')
            return SYSTEM_PSEUDO_DIRS.any { dir ->
                normalized == dir || normalized.startsWith("$dir/")
            }
        }
    }

    sealed class CopyOutcome {
        data class Copied(
            val file: Map<String, String>,
            val bytesCopied: Long = 0L,
        ) : CopyOutcome()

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

    open fun copyUriToCache(uri: Uri, intentMimeType: String?): CopyOutcome =
        copyUriToCache(uri, intentMimeType, maxFileBytes)

    open fun copyUriToCache(
        uri: Uri,
        intentMimeType: String?,
        maxBytesLimit: Long,
    ): CopyOutcome {
        if (!isAllowedSourceUri(uri)) {
            return CopyOutcome.Ignored
        }

        val rawDisplayName = queryDisplayName(uri)
        val mimeType = resolveMimeType(uri, rawDisplayName, intentMimeType)
        if (!isSupportedMimeType(mimeType)) {
            return CopyOutcome.Ignored
        }

        val safeName = sanitizeFilename(rawDisplayName, mimeType)
        val effectiveLimit = minOf(maxFileBytes, maxBytesLimit.coerceAtLeast(0L))
        if (effectiveLimit <= 0L) {
            return CopyOutcome.TooLarge(safeName)
        }
        val declaredSize = queryDeclaredSize(uri)
        if (declaredSize != null && declaredSize > effectiveLimit) {
            return CopyOutcome.TooLarge(safeName)
        }

        val targetDir = File(context.cacheDir, incomingDirName)
        if (!targetDir.exists() && !targetDir.mkdirs()) {
            return CopyOutcome.Ignored
        }

        val targetDirCanonical =
            try {
                targetDir.canonicalPath
            } catch (_: Exception) {
                return CopyOutcome.Ignored
            }
        val outFile = File(targetDir, "${UUID.randomUUID()}_$safeName")
        val outFileCanonical =
            try {
                outFile.canonicalPath
            } catch (_: Exception) {
                return CopyOutcome.Ignored
            }
        if (outFileCanonical == targetDirCanonical ||
            !isPathEqualOrInside(outFileCanonical, targetDirCanonical)
        ) {
            return CopyOutcome.Ignored
        }

        var aborted = false
        var exceededLimit = false
        var copiedBytes = 0L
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
                        if (totalBytes > effectiveLimit) {
                            aborted = true
                            exceededLimit = true
                            break
                        }
                        output.write(buffer, 0, bytesRead)
                    }
                    if (!aborted) {
                        output.flush()
                        copiedBytes = totalBytes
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
                file =
                    mapOf(
                        "path" to outFile.absolutePath,
                        "mimeType" to mimeType,
                        "displayName" to safeName,
                    ),
                bytesCopied = copiedBytes,
            )
        } catch (_: Exception) {
            runCatching { outFile.delete() }
            CopyOutcome.Ignored
        }
    }

    internal fun isAllowedSourceUri(uri: Uri): Boolean {
        val scheme = uri.scheme?.trim()?.lowercase(Locale.ROOT) ?: return false
        return when (scheme) {
            "content" -> !uri.authority.isNullOrBlank()
            "file" -> {
                if (!uri.authority.isNullOrEmpty()) {
                    return false
                }
                val rawPath = uri.path ?: return false
                if (rawPath.isBlank() || rawPath.indexOf('\u0000') >= 0) {
                    return false
                }
                isAllowedSourceFile(File(rawPath))
            }
            else -> false
        }
    }

    internal fun collectPrivateAppDirectories(): List<File> {
        val dirs = LinkedHashSet<File>()
        fun addSafely(provider: () -> File?) {
            runCatching { provider() }.getOrNull()?.let { dirs.add(it) }
        }
        addSafely { context.filesDir }
        addSafely { context.cacheDir }
        addSafely { context.filesDir?.parentFile }
        addSafely { context.cacheDir?.parentFile }
        addSafely {
            if (sdkInt >= Build.VERSION_CODES.N) {
                context.dataDir
            } else {
                null
            }
        }
        addSafely { context.noBackupFilesDir }
        addSafely { context.codeCacheDir }
        addSafely {
            context.applicationInfo?.dataDir
                ?.takeIf { it.isNotBlank() }
                ?.let(::File)
        }
        return dirs.toList()
    }

    internal fun isAllowedSourceFile(
        sourceFile: File,
        restrictedDirectories: List<File> = collectPrivateAppDirectories(),
    ): Boolean {
        if (restrictedDirectories.isEmpty()) {
            // Fail closed if private app directories cannot be resolved.
            return false
        }
        if (sourceFile.isDirectory) {
            return false
        }
        val sourcePaths = resolveNormalizedPaths(sourceFile) ?: return false
        if (sourcePaths.any { it.isBlank() || isSystemPseudoPath(it) }) {
            return false
        }
        for (restrictedDir in restrictedDirectories) {
            // Fail closed if any private directory cannot be canonicalized.
            val dirPaths = resolveNormalizedPaths(restrictedDir) ?: return false
            for (sourcePath in sourcePaths) {
                for (dirPath in dirPaths) {
                    if (isPathEqualOrInside(sourcePath, dirPath)) {
                        return false
                    }
                }
            }
        }
        return true
    }

    private fun resolveNormalizedPaths(file: File): List<String>? {
        val canonical =
            try {
                file.canonicalPath
            } catch (_: Exception) {
                return null
            }
        if (canonical.isBlank()) {
            return null
        }
        val paths = LinkedHashSet<String>()
        paths.add(canonical)
        if (sdkInt >= Build.VERSION_CODES.O && file.exists()) {
            resolveRealPathApi26(file)?.takeIf { it.isNotBlank() }?.let { paths.add(it) }
        }
        return paths.toList()
    }

    @TargetApi(Build.VERSION_CODES.O)
    private fun resolveRealPathApi26(file: File): String? {
        return runCatching { file.toPath().toRealPath().toString() }.getOrNull()
    }

    private fun queryDeclaredSize(uri: Uri): Long? {
        if (uri.scheme?.equals("file", ignoreCase = true) == true) {
            val file = uri.path?.takeIf { it.isNotBlank() }?.let(::File) ?: return null
            return if (file.isFile) file.length() else null
        }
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
        if (uri.scheme?.equals("file", ignoreCase = true) == true) {
            val pathName = uri.path?.takeIf { it.isNotBlank() }?.let { File(it).name }
            if (!pathName.isNullOrBlank()) {
                return pathName
            }
            return uri.lastPathSegment
        }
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
            if (uri.scheme?.equals("content", ignoreCase = true) == true) {
                try {
                    context.contentResolver.getType(uri)?.trim()?.lowercase(Locale.ROOT)
                } catch (_: Exception) {
                    null
                }
            } else {
                null
            }
        if (!resolverType.isNullOrBlank() &&
            resolverType != "application/octet-stream" &&
            resolverType != "*/*"
        ) {
            return resolverType
        }

        val cleanedName = rawDisplayName?.replace('\u0000', ' ')
        val lastSeparator = cleanedName?.lastIndexOfAny(charArrayOf('/', '\\')) ?: -1
        val leafName =
            if (cleanedName != null && lastSeparator >= 0) {
                cleanedName.substring(lastSeparator + 1)
            } else {
                cleanedName
            }
        val extFromName =
            leafName
                ?.substringAfterLast('.', "")
                ?.trim()
                ?.lowercase(Locale.ROOT)
        if (!extFromName.isNullOrBlank()) {
            val mappedType = mimeTypeForExtension(extFromName)?.lowercase(Locale.ROOT)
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

    internal fun sanitizeFilename(rawName: String?, mimeType: String): String {
        val mimeExtension =
            extensionForMimeType(mimeType.lowercase(Locale.ROOT))
                ?.lowercase(Locale.ROOT)
                ?.replace(UNSAFE_EXTENSION_CHARS, "")
                ?.takeIf { it.isNotBlank() }

        val cleanedRaw = rawName?.replace('\u0000', ' ').orEmpty()
        val lastSeparator = cleanedRaw.lastIndexOfAny(charArrayOf('/', '\\'))
        val baseSegment =
            if (lastSeparator >= 0) {
                cleanedRaw.substring(lastSeparator + 1)
            } else {
                cleanedRaw
            }.trim()

        var sanitized =
            baseSegment
                .replace(UNSAFE_FILENAME_CHARS, "_")
                .replace(CONSECUTIVE_DOTS, ".")
                .trim('.')

        val isDegenerate =
            sanitized.isBlank() ||
                sanitized == "." ||
                sanitized == ".." ||
                sanitized.all { it == '_' || it == '.' || it == '-' }

        if (isDegenerate) {
            sanitized =
                if (mimeExtension != null) {
                    "shared_file.$mimeExtension"
                } else {
                    "shared_file"
                }
        } else {
            val stemBeforeFirstDot = sanitized.substringBefore('.')
            if (RESERVED_BASENAMES.matches(stemBeforeFirstDot)) {
                sanitized = "file_$sanitized"
            }
            if (!sanitized.contains('.') && mimeExtension != null) {
                sanitized = "$sanitized.$mimeExtension"
            }
        }

        if (sanitized.length > MAX_FILENAME_LENGTH) {
            val dotIndex = sanitized.lastIndexOf('.')
            if (dotIndex > 0 && sanitized.length - dotIndex <= 12) {
                val ext = sanitized.substring(dotIndex)
                val maxStemLen = (MAX_FILENAME_LENGTH - ext.length).coerceAtLeast(1)
                val stem = sanitized.substring(0, maxStemLen).trimEnd('.')
                sanitized = "${stem.ifEmpty { "shared_file" }}$ext"
            } else {
                sanitized = sanitized.substring(0, MAX_FILENAME_LENGTH).trimEnd('.')
                if (sanitized.isEmpty()) {
                    sanitized = "shared_file"
                }
            }
        }

        return sanitized
    }
}
