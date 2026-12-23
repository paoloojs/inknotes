// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
package io.github.paoloojs.inknotes

import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.RejectedExecutionException

/**
 * Coordinates the `inknotes/android_intents` [MethodChannel], background
 * intent resolution, cold-launch `getInitialIntent` handoff, and warm-launch
 * `onNewIntent` delivery to Flutter on the UI thread.
 */
internal class IntentChannelBridge(
    private val channelName: String,
    private val intentParser: IncomingIntentParser,
    private val executor: ExecutorService,
    private val runOnUiThread: (() -> Unit) -> Unit,
) {
    private val intentLock = Any()

    private var methodChannel: MethodChannel? = null
    private var initialIntentInFlightState: Boolean = false
    private var pendingInitialIntent: Map<String, Any>? = null
    private var pendingInitialResult: MethodChannel.Result? = null

    val isInitialIntentInFlight: Boolean
        get() = synchronized(intentLock) { initialIntentInFlightState }

    fun handleLaunchIntent(launchIntent: Intent?) {
        if (!intentParser.isFreshLaunchIntent(launchIntent)) {
            return
        }
        synchronized(intentLock) {
            initialIntentInFlightState = true
        }
        val submitted =
            submitBackgroundTask {
                val payload = runCatching { intentParser.resolveIncomingIntent(launchIntent) }.getOrNull()
                var resultToComplete: MethodChannel.Result? = null
                synchronized(intentLock) {
                    initialIntentInFlightState = false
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
                initialIntentInFlightState = false
            }
        }
    }

    fun handleNewIntent(intent: Intent) {
        if (!intentParser.isSupportedAction(intent.action)) {
            return
        }
        submitBackgroundTask {
            val payload =
                runCatching { intentParser.resolveIncomingIntent(intent) }.getOrNull()
                    ?: return@submitBackgroundTask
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

    fun attach(flutterEngine: FlutterEngine) {
        val channel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).also { ch ->
                ch.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getInitialIntent" -> {
                            var immediatePayload: Map<String, Any>? = null
                            var shouldReplyImmediately = false
                            var supersededResult: MethodChannel.Result? = null
                            synchronized(intentLock) {
                                if (initialIntentInFlightState) {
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

    fun detach() {
        synchronized(intentLock) {
            methodChannel?.setMethodCallHandler(null)
            methodChannel = null
            pendingInitialResult = null
        }
    }

    fun shutdown() {
        synchronized(intentLock) {
            pendingInitialResult = null
        }
        executor.shutdownNow()
    }

    fun submitBackgroundTask(task: () -> Unit): Boolean {
        if (executor.isShutdown) {
            return false
        }
        return try {
            executor.execute(task)
            true
        } catch (_: RejectedExecutionException) {
            false
        }
    }
}
