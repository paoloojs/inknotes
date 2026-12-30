// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
package io.github.paoloojs.inknotes

import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.ArrayDeque
import java.util.concurrent.ExecutorService
import java.util.concurrent.RejectedExecutionException

/**
 * Coordinates the `inknotes/android_intents` [MethodChannel], background
 * intent resolution, FIFO buffering across cold/warm launches before Dart
 * readiness, `getInitialIntent` handoff, and warm-launch `onNewIntent`
 * delivery to Flutter on the UI thread.
 */
internal class IntentChannelBridge(
    private val channelName: String,
    private val intentParser: IncomingIntentParser,
    private val executor: ExecutorService,
    private val runOnUiThread: (() -> Unit) -> Unit,
    private val channelFactory: (FlutterEngine, String) -> MethodChannel = { engine, name ->
        MethodChannel(engine.dartExecutor.binaryMessenger, name)
    },
) {
    private val intentLock = Any()

    private var methodChannel: MethodChannel? = null
    private var dartReady: Boolean = false
    private var initialIntentInFlightState: Boolean = false
    private val pendingIntents: ArrayDeque<Map<String, Any>> = ArrayDeque()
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
                var initialPayloadToDeliver: Map<String, Any>? = null
                var shouldDrainRemaining = false
                synchronized(intentLock) {
                    initialIntentInFlightState = false
                    if (payload != null) {
                        // Cold launch intent takes priority at the head of the FIFO queue.
                        pendingIntents.addFirst(payload)
                    }
                    val awaitingResult = pendingInitialResult
                    if (awaitingResult != null) {
                        pendingInitialResult = null
                        resultToComplete = awaitingResult
                        initialPayloadToDeliver = pendingIntents.pollFirst()
                        shouldDrainRemaining = dartReady && methodChannel != null && pendingIntents.isNotEmpty()
                    } else if (dartReady && methodChannel != null && pendingIntents.isNotEmpty()) {
                        shouldDrainRemaining = true
                    }
                }
                val targetResult = resultToComplete
                if (targetResult != null) {
                    runOnUiThread {
                        val channelAttached = synchronized(intentLock) { methodChannel != null }
                        if (channelAttached) {
                            targetResult.success(initialPayloadToDeliver)
                            if (shouldDrainRemaining) {
                                drainQueuedIntentsOnUiThread()
                            }
                        } else if (initialPayloadToDeliver != null) {
                            synchronized(intentLock) {
                                pendingIntents.addFirst(initialPayloadToDeliver)
                            }
                        }
                    }
                } else if (shouldDrainRemaining) {
                    runOnUiThread { drainQueuedIntentsOnUiThread() }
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
            val shouldDrain =
                synchronized(intentLock) {
                    pendingIntents.addLast(payload)
                    methodChannel != null && dartReady && !initialIntentInFlightState
                }
            if (shouldDrain) {
                runOnUiThread { drainQueuedIntentsOnUiThread() }
            }
        }
    }

    fun attach(flutterEngine: FlutterEngine) {
        val channel =
            channelFactory(flutterEngine, channelName).also { ch ->
                ch.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getInitialIntent" -> {
                            var immediatePayload: Map<String, Any>? = null
                            var shouldReplyImmediately = false
                            var shouldDrainRemaining = false
                            var supersededResult: MethodChannel.Result? = null
                            synchronized(intentLock) {
                                dartReady = true
                                if (initialIntentInFlightState) {
                                    supersededResult = pendingInitialResult
                                    pendingInitialResult = result
                                } else {
                                    immediatePayload = pendingIntents.pollFirst()
                                    shouldReplyImmediately = true
                                    shouldDrainRemaining = pendingIntents.isNotEmpty()
                                }
                            }
                            supersededResult?.success(null)
                            if (shouldReplyImmediately) {
                                result.success(immediatePayload)
                                if (shouldDrainRemaining) {
                                    drainQueuedIntentsOnUiThread()
                                }
                            }
                        }
                        "markReady" -> {
                            val shouldDrain =
                                synchronized(intentLock) {
                                    dartReady = true
                                    !initialIntentInFlightState && pendingIntents.isNotEmpty()
                                }
                            result.success(null)
                            if (shouldDrain) {
                                drainQueuedIntentsOnUiThread()
                            }
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        synchronized(intentLock) {
            methodChannel = channel
            dartReady = false
        }
    }

    fun detach() {
        synchronized(intentLock) {
            methodChannel?.setMethodCallHandler(null)
            methodChannel = null
            dartReady = false
            pendingInitialResult = null
        }
    }

    fun shutdown() {
        synchronized(intentLock) {
            pendingInitialResult = null
            dartReady = false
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

    private fun drainQueuedIntentsOnUiThread() {
        while (true) {
            val (activeChannel, nextPayload) =
                synchronized(intentLock) {
                    val ch = methodChannel
                    if (ch == null || !dartReady || initialIntentInFlightState) {
                        return
                    }
                    val next = pendingIntents.pollFirst() ?: return
                    ch to next
                }
            activeChannel.invokeMethod(
                "onNewIntent",
                nextPayload,
                object : MethodChannel.Result {
                    override fun success(result: Any?) = Unit

                    override fun error(
                        errorCode: String,
                        errorMessage: String?,
                        errorDetails: Any?,
                    ) = Unit

                    override fun notImplemented() {
                        synchronized(intentLock) {
                            dartReady = false
                            pendingIntents.addFirst(nextPayload)
                        }
                    }
                },
            )
        }
    }
}
