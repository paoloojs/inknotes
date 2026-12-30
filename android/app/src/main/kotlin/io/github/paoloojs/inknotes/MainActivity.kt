// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
package io.github.paoloojs.inknotes

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "inknotes/android_intents"
        private const val MAX_INTENT_FILE_MB = 100
        private const val MAX_INTENT_FILE_BYTES = 100L * 1024L * 1024L
        private const val ERROR_FILE_TOO_LARGE = "file_too_large"
        private const val STATE_LAUNCH_INTENT_HANDLED =
            "io.github.paoloojs.inknotes.LAUNCH_INTENT_HANDLED"
    }

    private var launchIntentHandled: Boolean = false
    private val intentExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val contentCopier =
        IncomingContentCopier(
            context = this,
            maxFileBytes = MAX_INTENT_FILE_BYTES,
        )
    private val intentParser =
        IncomingIntentParser(
            contentCopier = contentCopier,
            maxFileMb = MAX_INTENT_FILE_MB,
            errorFileTooLarge = ERROR_FILE_TOO_LARGE,
            maxFilesPerIntent = IncomingIntentParser.MAX_FILES_PER_INTENT,
            maxTotalIntentBytes = IncomingIntentParser.MAX_TOTAL_INTENT_BYTES,
        )
    private val intentBridge =
        IntentChannelBridge(
            channelName = CHANNEL,
            intentParser = intentParser,
            executor = intentExecutor,
            runOnUiThread = { action -> runOnUiThread(action) },
        )

    internal val initialIntentInFlight: Boolean
        get() = intentBridge.isInitialIntentInFlight

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        launchIntentHandled =
            savedInstanceState?.getBoolean(STATE_LAUNCH_INTENT_HANDLED, false) == true
        if (savedInstanceState == null && !launchIntentHandled) {
            launchIntentHandled = true
            intentBridge.handleLaunchIntent(intent)
        }
        intentBridge.submitBackgroundTask {
            contentCopier.cleanupIncomingCache()
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(STATE_LAUNCH_INTENT_HANDLED, launchIntentHandled)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intentBridge.handleNewIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        intentBridge.attach(flutterEngine)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        intentBridge.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        intentBridge.shutdown()
        super.onDestroy()
    }
}
