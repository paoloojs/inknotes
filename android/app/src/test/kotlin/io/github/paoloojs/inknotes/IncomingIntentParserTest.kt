// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
package io.github.paoloojs.inknotes

import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import java.io.ByteArrayInputStream
import java.io.File

class IncomingIntentParserTest {
    @Rule
    @JvmField
    val tempFolder = TemporaryFolder()

    private lateinit var appDataDir: File
    private lateinit var filesDir: File
    private lateinit var cacheDir: File
    private lateinit var externalDir: File
    private lateinit var contentResolver: ContentResolver
    private lateinit var copier: IncomingContentCopier
    private lateinit var parser: IncomingIntentParser

    @Before
    fun setUp() {
        appDataDir = tempFolder.newFolder("app_private")
        filesDir = File(appDataDir, "files").apply { mkdirs() }
        cacheDir = File(appDataDir, "cache").apply { mkdirs() }
        externalDir = tempFolder.newFolder("external_docs")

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

        copier =
            IncomingContentCopier(
                context = context,
                maxFileBytes = 512L,
                sdkInt = Build.VERSION_CODES.TIRAMISU,
            )
        parser =
            IncomingIntentParser(
                contentCopier = copier,
                maxFileMb = 100,
                errorFileTooLarge = "file_too_large",
                sdkInt = Build.VERSION_CODES.TIRAMISU,
            )
    }

    private fun mockUri(
        scheme: String?,
        authority: String? = null,
        path: String? = null,
        lastPathSegment: String? = null,
    ): Uri {
        val uri = mock(Uri::class.java)
        `when`(uri.scheme).thenReturn(scheme)
        `when`(uri.authority).thenReturn(authority)
        `when`(uri.path).thenReturn(path)
        `when`(uri.lastPathSegment).thenReturn(lastPathSegment)
        return uri
    }

    private fun mockClipData(vararg uris: Uri): ClipData {
        val clipData = mock(ClipData::class.java)
        `when`(clipData.itemCount).thenReturn(uris.size)
        uris.forEachIndexed { index, uri ->
            val item = mock(ClipData.Item::class.java)
            `when`(item.uri).thenReturn(uri)
            `when`(clipData.getItemAt(index)).thenReturn(item)
        }
        return clipData
    }

    @Test
    fun supportedActionsAndFreshLaunchFiltering() {
        assertTrue(parser.isSupportedAction(Intent.ACTION_VIEW))
        assertTrue(parser.isSupportedAction(Intent.ACTION_SEND))
        assertTrue(parser.isSupportedAction(Intent.ACTION_SEND_MULTIPLE))
        assertFalse(parser.isSupportedAction(Intent.ACTION_MAIN))
        assertFalse(parser.isSupportedAction(null))

        assertFalse(parser.isFreshLaunchIntent(null))

        val freshView = mock(Intent::class.java)
        `when`(freshView.action).thenReturn(Intent.ACTION_VIEW)
        `when`(freshView.flags).thenReturn(0)
        assertTrue(parser.isFreshLaunchIntent(freshView))

        val fromHistory = mock(Intent::class.java)
        `when`(fromHistory.action).thenReturn(Intent.ACTION_VIEW)
        `when`(fromHistory.flags).thenReturn(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)
        assertFalse(parser.isFreshLaunchIntent(fromHistory))

        val launcher = mock(Intent::class.java)
        `when`(launcher.action).thenReturn(Intent.ACTION_MAIN)
        `when`(launcher.flags).thenReturn(0)
        assertFalse(parser.isFreshLaunchIntent(launcher))
    }

    @Test
    fun actionViewWithContentUriResolvesAndStagesPdf() {
        val contentUri =
            mockUri(
                scheme = "content",
                authority = "com.android.providers.downloads.documents",
                path = "/document/42",
                lastPathSegment = "slides.pdf",
            )
        `when`(contentResolver.getType(contentUri)).thenReturn("application/pdf")
        `when`(contentResolver.openInputStream(contentUri)).thenReturn(ByteArrayInputStream("%PDF-1.7".toByteArray()))

        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_VIEW)
        `when`(intent.type).thenReturn("application/pdf")
        `when`(intent.data).thenReturn(contentUri)

        val payload = parser.resolveIncomingIntent(intent)
        assertNotNull(payload)
        assertEquals("VIEW", payload!!["action"])
        @Suppress("UNCHECKED_CAST")
        val files = payload["files"] as List<Map<String, String>>
        assertEquals(1, files.size)
        assertEquals("slides.pdf", files[0]["displayName"])
        assertEquals("application/pdf", files[0]["mimeType"])
        assertTrue(File(files[0]["path"]!!).exists())
    }

    @Test
    fun actionViewWithPrivateFileUriIsRejected() {
        val privateDb = File(File(appDataDir, "databases").apply { mkdirs() }, "library.sqlite")
        privateDb.writeText("sqlite-secret")
        val privateUri = mockUri(scheme = "file", path = privateDb.absolutePath, lastPathSegment = "library.sqlite")

        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_VIEW)
        `when`(intent.type).thenReturn("application/pdf")
        `when`(intent.data).thenReturn(privateUri)

        assertNull(parser.resolveIncomingIntent(intent))
    }

    @Test
    fun actionViewWithExternalFileUriStillWorksSafely() {
        val externalPdf = File(externalDir, "handout.pdf").apply { writeText("%PDF-1.5 external") }
        val fileUri = mockUri(scheme = "file", path = externalPdf.absolutePath, lastPathSegment = "handout.pdf")
        `when`(contentResolver.openInputStream(fileUri)).thenReturn(ByteArrayInputStream(externalPdf.readBytes()))

        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_VIEW)
        `when`(intent.type).thenReturn("application/pdf")
        `when`(intent.data).thenReturn(fileUri)

        val payload = parser.resolveIncomingIntent(intent)
        assertNotNull(payload)
        assertEquals("VIEW", payload!!["action"])
        @Suppress("UNCHECKED_CAST")
        val files = payload["files"] as List<Map<String, String>>
        assertEquals(1, files.size)
        assertEquals("handout.pdf", files[0]["displayName"])
    }

    @Test
    fun actionSendExtractsExtraStreamOnTiramisuAndLegacyApis() {
        val imageUri =
            mockUri(
                scheme = "content",
                authority = "com.example.gallery",
                path = "/img/1",
                lastPathSegment = "photo.png",
            )
        `when`(contentResolver.getType(imageUri)).thenReturn("image/png")
        `when`(contentResolver.openInputStream(imageUri))
            .thenAnswer { ByteArrayInputStream(byteArrayOf(1, 2, 3, 4)) }

        // Tiramisu+ path (typed getParcelableExtra).
        val tiramisuIntent = mock(Intent::class.java)
        `when`(tiramisuIntent.action).thenReturn(Intent.ACTION_SEND)
        `when`(tiramisuIntent.type).thenReturn("image/png")
        `when`(tiramisuIntent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)).thenReturn(imageUri)

        val tiramisuPayload = parser.resolveIncomingIntent(tiramisuIntent)
        assertNotNull(tiramisuPayload)
        assertEquals("SEND", tiramisuPayload!!["action"])

        // Legacy (< API 33) path.
        val legacyParser =
            IncomingIntentParser(
                contentCopier = copier,
                maxFileMb = 100,
                errorFileTooLarge = "file_too_large",
                sdkInt = Build.VERSION_CODES.S_V2,
            )
        val legacyIntent = mock(Intent::class.java)
        `when`(legacyIntent.action).thenReturn(Intent.ACTION_SEND)
        `when`(legacyIntent.type).thenReturn("image/png")
        @Suppress("DEPRECATION")
        `when`(legacyIntent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)).thenReturn(imageUri)

        val legacyPayload = legacyParser.resolveIncomingIntent(legacyIntent)
        assertNotNull(legacyPayload)
        assertEquals("SEND", legacyPayload!!["action"])
    }

    @Test
    fun actionSendFallsBackToClipDataWhenExtraStreamThrows() {
        val fallbackUri =
            mockUri(
                scheme = "content",
                authority = "com.example.share",
                path = "/doc/9",
                lastPathSegment = "diagram.jpg",
            )
        `when`(contentResolver.getType(fallbackUri)).thenReturn("image/jpeg")
        `when`(contentResolver.openInputStream(fallbackUri))
            .thenReturn(ByteArrayInputStream(byteArrayOf(9, 8, 7)))

        val clipData = mockClipData(fallbackUri)
        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_SEND)
        `when`(intent.type).thenReturn("image/jpeg")
        `when`(intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java))
            .thenThrow(RuntimeException("BadParcelableException simulation"))
        `when`(intent.clipData).thenReturn(clipData)

        val payload = parser.resolveIncomingIntent(intent)
        assertNotNull(payload)
        assertEquals("SEND", payload!!["action"])
        @Suppress("UNCHECKED_CAST")
        val files = payload["files"] as List<Map<String, String>>
        assertEquals(1, files.size)
        assertEquals("diagram.jpg", files[0]["displayName"])
    }

    @Test
    fun actionSendMultipleFiltersPrivateFilesAndReportsOversized() {
        val validUri =
            mockUri(
                scheme = "content",
                authority = "com.example.share",
                path = "/doc/1",
                lastPathSegment = "valid.pdf",
            )
        `when`(contentResolver.getType(validUri)).thenReturn("application/pdf")
        `when`(contentResolver.openInputStream(validUri)).thenReturn(ByteArrayInputStream("%PDF-1.7".toByteArray()))

        val oversizedUri =
            mockUri(
                scheme = "content",
                authority = "com.example.share",
                path = "/doc/2",
                lastPathSegment = "too_big.pdf",
            )
        `when`(contentResolver.getType(oversizedUri)).thenReturn("application/pdf")
        `when`(contentResolver.openInputStream(oversizedUri)).thenReturn(ByteArrayInputStream(ByteArray(1024) { 2 }))

        val privateSecret = File(filesDir, "internal.pdf").apply { writeText("secret") }
        val privateUri = mockUri(scheme = "file", path = privateSecret.absolutePath, lastPathSegment = "internal.pdf")

        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_SEND_MULTIPLE)
        `when`(intent.type).thenReturn("application/pdf")
        `when`(intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java))
            .thenReturn(arrayListOf(validUri, oversizedUri, privateUri))

        val payload = parser.resolveIncomingIntent(intent)
        assertNotNull(payload)
        assertEquals("SEND_MULTIPLE", payload!!["action"])
        @Suppress("UNCHECKED_CAST")
        val files = payload["files"] as List<Map<String, String>>
        assertEquals(1, files.size)
        assertEquals("valid.pdf", files[0]["displayName"])
        assertEquals("file_too_large", payload["errorCode"])
        assertEquals(100, payload["maxSizeMb"])
        assertEquals(listOf("too_big.pdf"), payload["oversizedFiles"])
    }

    @Test
    fun actionViewFallsBackToClipDataWhenDataIsNull() {
        val contentUri =
            mockUri(
                scheme = "content",
                authority = "com.example.docs",
                path = "/doc/7",
                lastPathSegment = "clipped.pdf",
            )
        `when`(contentResolver.getType(contentUri)).thenReturn("application/pdf")
        `when`(contentResolver.openInputStream(contentUri))
            .thenReturn(ByteArrayInputStream("%PDF-1.7 clip".toByteArray()))

        val clipData = mockClipData(contentUri)
        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_VIEW)
        `when`(intent.type).thenReturn("application/pdf")
        `when`(intent.data).thenReturn(null)
        `when`(intent.clipData).thenReturn(clipData)

        val payload = parser.resolveIncomingIntent(intent)
        assertNotNull(payload)
        assertEquals("VIEW", payload!!["action"])
        @Suppress("UNCHECKED_CAST")
        val files = payload["files"] as List<Map<String, String>>
        assertEquals(1, files.size)
        assertEquals("clipped.pdf", files[0]["displayName"])
    }

    @Test
    fun actionSendMultipleReturnsNullWhenAllUrisAreRejected() {
        val privateSecret = File(filesDir, "only_secret.pdf").apply { writeText("secret") }
        val privateUri = mockUri(scheme = "file", path = privateSecret.absolutePath, lastPathSegment = "only_secret.pdf")
        val unsupportedUri =
            mockUri(
                scheme = "content",
                authority = "com.example.docs",
                path = "/doc/3",
                lastPathSegment = "readme.txt",
            )
        `when`(contentResolver.getType(unsupportedUri)).thenReturn("text/plain")

        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_SEND_MULTIPLE)
        `when`(intent.type).thenReturn("*/*")
        `when`(intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java))
            .thenReturn(arrayListOf(privateUri, unsupportedUri))

        assertNull(parser.resolveIncomingIntent(intent))
    }

    @Test
    fun defaultSendMultipleResourceCapsMatchHardeningLimits() {
        assertEquals(50, IncomingIntentParser.MAX_FILES_PER_INTENT)
        assertEquals(250L * 1024L * 1024L, IncomingIntentParser.MAX_TOTAL_INTENT_BYTES)
    }

    @Test
    fun actionSendMultipleCapsUriCountAtMaxFilesPerIntent() {
        val uris = ArrayList<Uri>()
        for (i in 1..60) {
            val uri =
                mockUri(
                    scheme = "content",
                    authority = "com.example.share",
                    path = "/img/$i",
                    lastPathSegment = "photo_$i.png",
                )
            `when`(contentResolver.getType(uri)).thenReturn("image/png")
            `when`(contentResolver.openInputStream(uri))
                .thenAnswer { ByteArrayInputStream(byteArrayOf(1, 2, 3, 4)) }
            uris.add(uri)
        }

        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_SEND_MULTIPLE)
        `when`(intent.type).thenReturn("image/png")
        `when`(intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java))
            .thenReturn(uris)

        val payload = parser.resolveIncomingIntent(intent)
        assertNotNull(payload)
        assertEquals("SEND_MULTIPLE", payload!!["action"])
        @Suppress("UNCHECKED_CAST")
        val files = payload["files"] as List<Map<String, String>>
        assertEquals(IncomingIntentParser.MAX_FILES_PER_INTENT, files.size)
        assertEquals("photo_1.png", files.first()["displayName"])
        assertEquals("photo_50.png", files.last()["displayName"])
    }

    @Test
    fun actionSendMultipleEnforcesCumulativeTotalIntentByteCap() {
        val batchParser =
            IncomingIntentParser(
                contentCopier = copier,
                maxFileMb = 100,
                errorFileTooLarge = "file_too_large",
                sdkInt = Build.VERSION_CODES.TIRAMISU,
                maxFilesPerIntent = 50,
                maxTotalIntentBytes = 250L,
            )

        val uris = ArrayList<Uri>()
        for (i in 1..4) {
            val uri =
                mockUri(
                    scheme = "content",
                    authority = "com.example.share",
                    path = "/doc/$i",
                    lastPathSegment = "chunk_$i.pdf",
                )
            `when`(contentResolver.getType(uri)).thenReturn("application/pdf")
            `when`(contentResolver.openInputStream(uri))
                .thenAnswer { ByteArrayInputStream(ByteArray(100) { i.toByte() }) }
            uris.add(uri)
        }

        val intent = mock(Intent::class.java)
        `when`(intent.action).thenReturn(Intent.ACTION_SEND_MULTIPLE)
        `when`(intent.type).thenReturn("application/pdf")
        `when`(intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java))
            .thenReturn(uris)

        val payload = batchParser.resolveIncomingIntent(intent)
        assertNotNull(payload)
        assertEquals("SEND_MULTIPLE", payload!!["action"])
        @Suppress("UNCHECKED_CAST")
        val files = payload["files"] as List<Map<String, String>>
        // First two files (200 bytes) fit under 250 B; 3rd (100 B > 50 B remaining) and 4th fail.
        assertEquals(2, files.size)
        assertEquals("chunk_1.pdf", files[0]["displayName"])
        assertEquals("chunk_2.pdf", files[1]["displayName"])
        assertEquals("file_too_large", payload["errorCode"])
        assertEquals(listOf("chunk_3.pdf", "chunk_4.pdf"), payload["oversizedFiles"])
    }
}
