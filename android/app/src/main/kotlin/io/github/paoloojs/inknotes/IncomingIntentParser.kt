// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
package io.github.paoloojs.inknotes

import android.content.Intent
import android.net.Uri
import android.os.Build

/**
 * Parses incoming Android `ACTION_VIEW`, `ACTION_SEND`, and
 * `ACTION_SEND_MULTIPLE` intents into platform-channel payloads consumable by
 * Dart's `AndroidIntentService`, delegating URI staging to
 * [IncomingContentCopier].
 */
internal class IncomingIntentParser(
    private val contentCopier: IncomingContentCopier,
    private val maxFileMb: Int,
    private val errorFileTooLarge: String,
    private val sdkInt: Int = Build.VERSION.SDK_INT,
    private val maxFilesPerIntent: Int = MAX_FILES_PER_INTENT,
    private val maxTotalIntentBytes: Long = MAX_TOTAL_INTENT_BYTES,
) {
    companion object {
        const val MAX_FILES_PER_INTENT = 50
        const val MAX_TOTAL_INTENT_BYTES = 250L * 1024L * 1024L
    }

    fun isSupportedAction(action: String?): Boolean {
        return action == Intent.ACTION_VIEW ||
            action == Intent.ACTION_SEND ||
            action == Intent.ACTION_SEND_MULTIPLE
    }

    fun isFreshLaunchIntent(intent: Intent?): Boolean {
        return intent != null &&
            (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0 &&
            isSupportedAction(intent.action)
    }

    fun resolveIncomingIntent(intent: Intent?): Map<String, Any>? {
        if (intent == null) return null
        val actionShortName =
            when (intent.action) {
                Intent.ACTION_VIEW -> "VIEW"
                Intent.ACTION_SEND -> "SEND"
                Intent.ACTION_SEND_MULTIPLE -> "SEND_MULTIPLE"
                else -> return null
            }

        val rawUris = extractUris(intent)
        if (rawUris.isEmpty()) return null

        val uris =
            if (intent.action == Intent.ACTION_SEND_MULTIPLE && rawUris.size > maxFilesPerIntent) {
                rawUris.take(maxFilesPerIntent)
            } else {
                rawUris
            }

        val resolvedFiles = mutableListOf<Map<String, String>>()
        val oversizedFiles = mutableListOf<String>()
        var remainingBatchBytes = maxTotalIntentBytes
        for (uri in uris) {
            val outcome =
                if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                    contentCopier.copyUriToCache(uri, intent.type, remainingBatchBytes)
                } else {
                    contentCopier.copyUriToCache(uri, intent.type)
                }
            when (outcome) {
                is IncomingContentCopier.CopyOutcome.Copied -> {
                    resolvedFiles.add(outcome.file)
                    remainingBatchBytes = (remainingBatchBytes - outcome.bytesCopied).coerceAtLeast(0L)
                }
                is IncomingContentCopier.CopyOutcome.TooLarge -> oversizedFiles.add(outcome.displayName)
                IncomingContentCopier.CopyOutcome.Ignored -> Unit
            }
        }
        if (resolvedFiles.isEmpty() && oversizedFiles.isEmpty()) return null

        val payload = linkedMapOf<String, Any>(
            "action" to actionShortName,
            "files" to resolvedFiles,
        )
        if (oversizedFiles.isNotEmpty()) {
            payload["errorCode"] = errorFileTooLarge
            payload["maxSizeMb"] = maxFileMb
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
                    runCatching {
                        if (sdkInt >= Build.VERSION_CODES.TIRAMISU) {
                            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                        } else {
                            @Suppress("DEPRECATION")
                            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                        }
                    }.getOrNull()
                if (streamUri != null) {
                    listOf(streamUri)
                } else {
                    extractClipDataUris(intent).take(1)
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val streamUris =
                    runCatching {
                        if (sdkInt >= Build.VERSION_CODES.TIRAMISU) {
                            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                        } else {
                            @Suppress("DEPRECATION")
                            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                        }
                    }.getOrNull()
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
}
