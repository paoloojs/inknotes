// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
package io.github.paoloojs.inknotes

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.mockito.ArgumentCaptor
import org.mockito.Mockito.any
import org.mockito.Mockito.doAnswer
import org.mockito.Mockito.eq
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.times
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import java.io.ByteArrayInputStream
import java.io.File
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit

class IntentChannelBridgeTest {
    @Rule
    @JvmField
    val tempFolder = TemporaryFolder()

    private lateinit var contentResolver: ContentResolver
    private lateinit var parser: IncomingIntentParser
    private lateinit var engine: FlutterEngine
    private lateinit var channel: MethodChannel
    private var capturedHandler: MethodChannel.MethodCallHandler? = null

    private class DirectExecutorService : AbstractExecutorService() {
        private var shutdown = false

        override fun shutdown() {
            shutdown = true
        }

        override fun shutdownNow(): MutableList<Runnable> {
            shutdown = true
            return mutableListOf()
        }

        override fun isShutdown(): Boolean = shutdown

        override fun isTerminated(): Boolean = shutdown

        override fun awaitTermination(timeout: Long, unit: TimeUnit): Boolean = true

        override fun execute(command: Runnable) {
            if (!shutdown) command.run()
        }
    }

    @Before
    fun setUp() {
        val appDataDir = tempFolder.newFolder("app_private")
        val filesDir = File(appDataDir, "files").apply { mkdirs() }
        val cacheDir = File(appDataDir, "cache").apply { mkdirs() }

        val context = mock(Context::class.java)
        contentResolver = mock(ContentResolver::class.java)
        val appInfo = ApplicationInfo().apply { dataDir = appDataDir.absolutePath }

        `when`(context.filesDir).thenReturn(filesDir)
        `when`(context.cacheDir).thenReturn(cacheDir)
        `when`(context.dataDir).thenReturn(appDataDir)
        `when`(context.noBackupFilesDir).thenReturn(File(appDataDir, "no_backup").apply { mkdirs() })
        `when`(context.codeCacheDir).thenReturn(File(appDataDir, "code_cache").apply { mkdirs() })
        `when`(context.applicationInfo).thenReturn(appInfo)
        `when`(context.contentResolver).thenReturn(contentResolver)

        val copier =
            IncomingContentCopier(
                context = context,
                maxFileBytes = 1024L,
                sdkInt = Build.VERSION_CODES.TIRAMISU,
            )
        parser =
            IncomingIntentParser(
                contentCopier = copier,
                maxFileMb = 100,
                errorFileTooLarge = "file_too_large",
                sdkInt = Build.VERSION_CODES.TIRAMISU,
            )

        engine = mock(FlutterEngine::class.java)
        channel = mock(MethodChannel::class.java)
        capturedHandler = null
        doAnswer { invocation ->
            capturedHandler = invocation.getArgument(0)
            null
        }.`when`(channel).setMethodCallHandler(any())
    }

    private fun mockPdfIntent(action: String, fileName: String): Intent {
        val uri = mock(Uri::class.java)
        `when`(uri.scheme).thenReturn("content")
        `when`(uri.authority).thenReturn("com.example.docs")
        `when`(uri.path).thenReturn("/doc/$fileName")
        `when`(uri.lastPathSegment).thenReturn(fileName)
        `when`(contentResolver.getType(uri)).thenReturn("application/pdf")
        `when`(contentResolver.openInputStream(uri))
            .thenAnswer { ByteArrayInputStream("%PDF-1.7 $fileName".toByteArray()) }

        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(action)
        `when`(intent.type).thenReturn("application/pdf")
        `when`(intent.flags).thenReturn(0)
        if (action == Intent.ACTION_VIEW) {
            `when`(intent.data).thenReturn(uri)
        } else {
            `when`(intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)).thenReturn(uri)
        }
        return intent
    }

    @Test
    fun buffersMultipleIntentsBeforeDartReadyAndDrainsInFifoOrder() {
        val bridge =
            IntentChannelBridge(
                channelName = "inknotes/android_intents",
                intentParser = parser,
                executor = DirectExecutorService(),
                runOnUiThread = { it() },
                channelFactory = { _, _ -> channel },
            )

        bridge.attach(engine)
        assertNotNull(capturedHandler)

        // Launch intent + two early warm intents arrive BEFORE Dart signals readiness.
        bridge.handleLaunchIntent(mockPdfIntent(Intent.ACTION_VIEW, "first.pdf"))
        bridge.handleNewIntent(mockPdfIntent(Intent.ACTION_SEND, "second.pdf"))
        bridge.handleNewIntent(mockPdfIntent(Intent.ACTION_SEND, "third.pdf"))

        // Nothing must be pushed via onNewIntent before Dart calls getInitialIntent / markReady.
        verify(channel, never()).invokeMethod(eq("onNewIntent"), any(), any())

        val initialResult = mock(MethodChannel.Result::class.java)
        val initialCaptor = ArgumentCaptor.forClass(Any::class.java)
        capturedHandler!!.onMethodCall(MethodCall("getInitialIntent", null), initialResult)

        verify(initialResult).success(initialCaptor.capture())
        @Suppress("UNCHECKED_CAST")
        val initialPayload = initialCaptor.value as Map<String, Any>
        @Suppress("UNCHECKED_CAST")
        val initialFiles = initialPayload["files"] as List<Map<String, String>>
        assertEquals("first.pdf", initialFiles.single()["displayName"])

        // Remaining two intents must be drained via onNewIntent in strict FIFO order.
        val payloadCaptor = ArgumentCaptor.forClass(Any::class.java)
        verify(channel, times(2)).invokeMethod(eq("onNewIntent"), payloadCaptor.capture(), any())

        @Suppress("UNCHECKED_CAST")
        val secondFiles = (payloadCaptor.allValues[0] as Map<String, Any>)["files"] as List<Map<String, String>>
        @Suppress("UNCHECKED_CAST")
        val thirdFiles = (payloadCaptor.allValues[1] as Map<String, Any>)["files"] as List<Map<String, String>>
        assertEquals("second.pdf", secondFiles.single()["displayName"])
        assertEquals("third.pdf", thirdFiles.single()["displayName"])
    }

    @Test
    fun requeuesIntentWhenDartReturnsNotImplementedAndRedeliversOnMarkReady() {
        val bridge =
            IntentChannelBridge(
                channelName = "inknotes/android_intents",
                intentParser = parser,
                executor = DirectExecutorService(),
                runOnUiThread = { it() },
                channelFactory = { _, _ -> channel },
            )
        bridge.attach(engine)

        // Complete initial readiness handshake with empty queue.
        val initResult = mock(MethodChannel.Result::class.java)
        capturedHandler!!.onMethodCall(MethodCall("getInitialIntent", null), initResult)
        verify(initResult).success(null)

        // Simulate Dart returning notImplemented() on the first onNewIntent push.
        var firstAttempt = true
        doAnswer { invocation ->
            val callback = invocation.getArgument<MethodChannel.Result>(2)
            if (firstAttempt) {
                firstAttempt = false
                callback.notImplemented()
            } else {
                callback.success(null)
            }
            null
        }.`when`(channel).invokeMethod(eq("onNewIntent"), any(), any())

        bridge.handleNewIntent(mockPdfIntent(Intent.ACTION_SEND, "retry_me.pdf"))

        // Re-signal readiness -> re-queued intent is redelivered.
        val readyResult = mock(MethodChannel.Result::class.java)
        capturedHandler!!.onMethodCall(MethodCall("markReady", null), readyResult)
        verify(readyResult).success(null)

        val payloadCaptor = ArgumentCaptor.forClass(Any::class.java)
        verify(channel, times(2)).invokeMethod(eq("onNewIntent"), payloadCaptor.capture(), any())
        @Suppress("UNCHECKED_CAST")
        val redeliveredFiles =
            (payloadCaptor.allValues[1] as Map<String, Any>)["files"] as List<Map<String, String>>
        assertEquals("retry_me.pdf", redeliveredFiles.single()["displayName"])
    }

    @Test
    fun preservesQueuedIntentsAcrossDetachAndReattach() {
        val bridge =
            IntentChannelBridge(
                channelName = "inknotes/android_intents",
                intentParser = parser,
                executor = DirectExecutorService(),
                runOnUiThread = { it() },
                channelFactory = { _, _ -> channel },
            )

        bridge.attach(engine)
        bridge.handleNewIntent(mockPdfIntent(Intent.ACTION_SEND, "survived_reattach.pdf"))
        bridge.detach()
        bridge.attach(engine)

        val result = mock(MethodChannel.Result::class.java)
        val captor = ArgumentCaptor.forClass(Any::class.java)
        capturedHandler!!.onMethodCall(MethodCall("getInitialIntent", null), result)
        verify(result).success(captor.capture())
        @Suppress("UNCHECKED_CAST")
        val files = (captor.value as Map<String, Any>)["files"] as List<Map<String, String>>
        assertEquals("survived_reattach.pdf", files.single()["displayName"])
    }
}
