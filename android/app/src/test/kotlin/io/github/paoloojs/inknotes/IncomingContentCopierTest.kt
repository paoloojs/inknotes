// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
package io.github.paoloojs.inknotes

import android.content.ContentResolver
import android.content.Context
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeNoException
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import java.io.ByteArrayInputStream
import java.io.File
import java.nio.file.Files

class IncomingContentCopierTest {
    @Rule
    @JvmField
    val tempFolder = TemporaryFolder()

    private lateinit var appDataDir: File
    private lateinit var filesDir: File
    private lateinit var cacheDir: File
    private lateinit var noBackupDir: File
    private lateinit var codeCacheDir: File
    private lateinit var siblingPrefixDir: File
    private lateinit var externalDir: File

    private lateinit var context: Context
    private lateinit var contentResolver: ContentResolver
    private lateinit var copier: IncomingContentCopier

    @Before
    fun setUp() {
        appDataDir = tempFolder.newFolder("app_private")
        filesDir = File(appDataDir, "files").apply { mkdirs() }
        cacheDir = File(appDataDir, "cache").apply { mkdirs() }
        noBackupDir = File(appDataDir, "no_backup").apply { mkdirs() }
        codeCacheDir = File(appDataDir, "code_cache").apply { mkdirs() }
        siblingPrefixDir = tempFolder.newFolder("app_private_sibling")
        externalDir = tempFolder.newFolder("external_downloads")

        context = mock(Context::class.java)
        contentResolver = mock(ContentResolver::class.java)
        val appInfo = ApplicationInfo().apply { dataDir = appDataDir.absolutePath }

        `when`(context.filesDir).thenReturn(filesDir)
        `when`(context.cacheDir).thenReturn(cacheDir)
        `when`(context.dataDir).thenReturn(appDataDir)
        `when`(context.noBackupFilesDir).thenReturn(noBackupDir)
        `when`(context.codeCacheDir).thenReturn(codeCacheDir)
        `when`(context.applicationInfo).thenReturn(appInfo)
        `when`(context.contentResolver).thenReturn(contentResolver)

        copier =
            IncomingContentCopier(
                context = context,
                maxFileBytes = 1024L,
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

    @Test
    fun rejectsFileUriInsideFilesDir() {
        val secretFile = File(filesDir, "secret.pdf").apply { writeText("secret") }
        val uri = mockUri(scheme = "file", path = secretFile.absolutePath, lastPathSegment = "secret.pdf")

        assertFalse(copier.isAllowedSourceUri(uri))
        assertEquals(IncomingContentCopier.CopyOutcome.Ignored, copier.copyUriToCache(uri, "application/pdf"))
        verify(contentResolver, never()).openInputStream(uri)
    }

    @Test
    fun rejectsFileUriInsideCacheDirAndIncomingCache() {
        val cachedFile = File(File(cacheDir, "incoming_intents").apply { mkdirs() }, "cached.pdf")
        cachedFile.writeText("cached")
        val uri = mockUri(scheme = "file", path = cachedFile.absolutePath, lastPathSegment = "cached.pdf")

        assertFalse(copier.isAllowedSourceUri(uri))
        assertEquals(IncomingContentCopier.CopyOutcome.Ignored, copier.copyUriToCache(uri, "application/pdf"))
        verify(contentResolver, never()).openInputStream(uri)
    }

    @Test
    fun rejectsFileUriInsideAppDataDirSubdirectories() {
        val flutterDb = File(File(appDataDir, "app_flutter").apply { mkdirs() }, "library.sqlite")
        flutterDb.writeBytes(ByteArray(2048) { 1 }) // Larger than maxFileBytes to verify no size oracle.
        val uri = mockUri(scheme = "file", path = flutterDb.absolutePath, lastPathSegment = "library.sqlite")

        // Must be Ignored (not TooLarge) and never opened.
        assertFalse(copier.isAllowedSourceUri(uri))
        assertEquals(IncomingContentCopier.CopyOutcome.Ignored, copier.copyUriToCache(uri, "application/pdf"))
        verify(contentResolver, never()).openInputStream(uri)
    }

    @Test
    fun rejectsFileUriInsideIsolatedNoBackupCodeCacheAndDataDir() {
        val isolatedNoBackup = tempFolder.newFolder("isolated_no_backup")
        val isolatedCodeCache = tempFolder.newFolder("isolated_code_cache")
        val isolatedDataDir = tempFolder.newFolder("isolated_data_dir")

        val customContext = mock(Context::class.java)
        `when`(customContext.filesDir).thenReturn(filesDir)
        `when`(customContext.cacheDir).thenReturn(cacheDir)
        `when`(customContext.noBackupFilesDir).thenReturn(isolatedNoBackup)
        `when`(customContext.codeCacheDir).thenReturn(isolatedCodeCache)
        `when`(customContext.dataDir).thenReturn(isolatedDataDir)
        `when`(customContext.contentResolver).thenReturn(contentResolver)

        val customCopier =
            IncomingContentCopier(
                context = customContext,
                sdkInt = Build.VERSION_CODES.N,
            )

        val noBackupFile = File(isolatedNoBackup, "keys.pdf").apply { writeText("nb") }
        val codeCacheFile = File(isolatedCodeCache, "jit.pdf").apply { writeText("cc") }
        val dataDirFile = File(isolatedDataDir, "prefs.pdf").apply { writeText("dd") }

        assertFalse(customCopier.isAllowedSourceFile(noBackupFile))
        assertFalse(customCopier.isAllowedSourceFile(codeCacheFile))
        assertFalse(customCopier.isAllowedSourceFile(dataDirFile))
    }

    @Test
    fun rejectsExactMatchWithPrivateDirectoryAndDirectories() {
        assertFalse(copier.isAllowedSourceFile(filesDir))
        assertFalse(copier.isAllowedSourceFile(cacheDir))
        assertFalse(copier.isAllowedSourceFile(appDataDir))
        assertTrue(IncomingContentCopier.isPathEqualOrInside(filesDir.canonicalPath, filesDir.canonicalPath))
    }

    @Test
    fun rejectsDotDotTraversalIntoPrivateAppDirectory() {
        val secretFile = File(filesDir, "private.pdf").apply { writeText("secret") }
        val traversalPath =
            File(externalDir, "..${File.separator}app_private${File.separator}files${File.separator}${secretFile.name}").path
        val uri = mockUri(scheme = "file", path = traversalPath, lastPathSegment = "private.pdf")

        assertFalse(copier.isAllowedSourceUri(uri))
        assertEquals(IncomingContentCopier.CopyOutcome.Ignored, copier.copyUriToCache(uri, "application/pdf"))
        verify(contentResolver, never()).openInputStream(uri)
    }

    @Test
    fun rejectsSymlinkPointingIntoPrivateAppDirectory() {
        val secretFile = File(filesDir, "linked_secret.pdf").apply { writeText("secret") }
        val symlinkFile = File(externalDir, "innocent_link.pdf")
        try {
            Files.createSymbolicLink(symlinkFile.toPath(), secretFile.toPath())
        } catch (e: Exception) {
            assumeNoException("OS does not permit unprivileged symlink creation in test environment", e)
        }

        val uri = mockUri(scheme = "file", path = symlinkFile.absolutePath, lastPathSegment = "innocent_link.pdf")
        assertFalse(copier.isAllowedSourceUri(uri))
        assertEquals(IncomingContentCopier.CopyOutcome.Ignored, copier.copyUriToCache(uri, "application/pdf"))
    }

    @Test
    fun allowsSiblingDirectoryWithMatchingPrefixAndCopiesExternalFile() {
        val siblingPdf = File(siblingPrefixDir, "notes.pdf").apply { writeText("%PDF-1.7 sibling") }
        val uri = mockUri(scheme = "file", path = siblingPdf.absolutePath, lastPathSegment = "notes.pdf")
        `when`(contentResolver.openInputStream(uri)).thenReturn(ByteArrayInputStream(siblingPdf.readBytes()))

        assertTrue(copier.isAllowedSourceUri(uri))
        assertFalse(
            IncomingContentCopier.isPathEqualOrInside(
                siblingPdf.canonicalPath,
                appDataDir.canonicalPath,
            ),
        )

        val outcome = copier.copyUriToCache(uri, "application/pdf")
        assertTrue(outcome is IncomingContentCopier.CopyOutcome.Copied)
        val copied = outcome as IncomingContentCopier.CopyOutcome.Copied
        assertEquals("application/pdf", copied.file["mimeType"])
        assertEquals("notes.pdf", copied.file["displayName"])
        val stagedFile = File(copied.file["path"]!!)
        assertTrue(stagedFile.exists())
        assertEquals("%PDF-1.7 sibling", stagedFile.readText())
    }

    @Test
    fun rejectsMalformedFileAndUnsupportedSchemes() {
        val externalPdf = File(externalDir, "ok.pdf").apply { writeText("%PDF-1.4") }

        assertFalse(copier.isAllowedSourceUri(mockUri(scheme = null, path = externalPdf.absolutePath)))
        assertFalse(copier.isAllowedSourceUri(mockUri(scheme = "", path = externalPdf.absolutePath)))
        assertFalse(copier.isAllowedSourceUri(mockUri(scheme = "http", authority = "example.com", path = "/a.pdf")))
        assertFalse(copier.isAllowedSourceUri(mockUri(scheme = "https", authority = "example.com", path = "/a.pdf")))
        assertFalse(
            copier.isAllowedSourceUri(
                mockUri(scheme = "android.resource", authority = "io.github.paoloojs.inknotes", path = "/1"),
            ),
        )
        assertFalse(
            copier.isAllowedSourceUri(
                mockUri(scheme = "file", authority = "remote.host", path = externalPdf.absolutePath),
            ),
        )
        assertFalse(
            copier.isAllowedSourceUri(
                mockUri(scheme = "file", authority = "", path = "${externalPdf.absolutePath}\u0000.pdf"),
            ),
        )
        assertFalse(copier.isAllowedSourceUri(mockUri(scheme = "file", authority = "", path = "   ")))
        assertFalse(copier.isAllowedSourceUri(mockUri(scheme = "content", authority = "", path = "/doc/1")))
        assertFalse(copier.isAllowedSourceUri(mockUri(scheme = "content", authority = null, path = "/doc/1")))
        assertTrue(
            copier.isAllowedSourceUri(
                mockUri(scheme = "content", authority = "com.example.provider", path = "/doc/1"),
            ),
        )
    }

    @Test
    fun failsClosedWhenPrivateDirectoriesCannotBeResolved() {
        val externalPdf = File(externalDir, "ok.pdf").apply { writeText("%PDF-1.4") }
        assertFalse(copier.isAllowedSourceFile(externalPdf, restrictedDirectories = emptyList()))
    }

    @Test
    fun sanitizeFilenameStripsTraversalSeparatorsAndReservedNames() {
        assertEquals("passwd.pdf", copier.sanitizeFilename("../../etc/passwd", "application/pdf"))
        assertEquals("secret.pdf", copier.sanitizeFilename("..\\..\\windows\\secret.pdf", "application/pdf"))
        assertEquals("leaf.png", copier.sanitizeFilename("a/b\\c/../leaf.png", "image/png"))
        assertEquals("shared_file.pdf", copier.sanitizeFilename("dir/subdir/", "application/pdf"))
        assertEquals("shared_file.pdf", copier.sanitizeFilename("..", "application/pdf"))
        assertEquals("shared_file.pdf", copier.sanitizeFilename(".", "application/pdf"))
        assertEquals("shared_file.pdf", copier.sanitizeFilename("...", "application/pdf"))
        assertEquals("shared_file.pdf", copier.sanitizeFilename("   ", "application/pdf"))
        assertEquals("shared_file.pdf", copier.sanitizeFilename(null, "application/pdf"))
        assertEquals("shared_file.pdf", copier.sanitizeFilename("___---...", "application/pdf"))
        assertEquals("report.pdf", copier.sanitizeFilename("report.", "application/pdf"))
        assertEquals("hidden.pdf", copier.sanitizeFilename("..hidden", "application/pdf"))
        assertEquals("a.b.pdf", copier.sanitizeFilename("a..b...pdf", "application/pdf"))
        assertEquals("file_name.pdf", copier.sanitizeFilename("file\u0000name.pdf", "application/pdf"))

        // Windows/cross-platform reserved device names.
        assertEquals("file_CON.pdf", copier.sanitizeFilename("CON", "application/pdf"))
        assertEquals("file_con.pdf", copier.sanitizeFilename("con.pdf", "application/pdf"))
        assertEquals("file_NUL.png", copier.sanitizeFilename("NUL.png", "image/png"))
        assertEquals("file_COM1.pdf", copier.sanitizeFilename("COM1.", "application/pdf"))
        assertEquals("file_LPT9.jpg", copier.sanitizeFilename("LPT9", "image/jpeg"))
    }

    @Test
    fun sanitizeFilenameTruncatesLongNamesSafely() {
        val longStem = "a".repeat(150)
        val sanitized = copier.sanitizeFilename("$longStem.pdf", "application/pdf")
        assertTrue(sanitized.length <= 120)
        assertTrue(sanitized.endsWith(".pdf"))
        assertFalse(sanitized.contains(".."))

        val dottedLong = "${"a".repeat(115)}.....pdf"
        val sanitizedDotted = copier.sanitizeFilename(dottedLong, "application/pdf")
        assertTrue(sanitizedDotted.length <= 120)
        assertFalse(sanitizedDotted.contains(".."))
    }

    @Test
    fun copyUriToCacheCopiesValidContentUriAndEnforcesSizeLimit() {
        val contentUri =
            mockUri(
                scheme = "content",
                authority = "com.example.docs",
                path = "/files/lecture.pdf",
                lastPathSegment = "lecture.pdf",
            )
        val bytes = "%PDF-1.7 hello world".toByteArray()
        `when`(contentResolver.getType(contentUri)).thenReturn("application/pdf")
        `when`(contentResolver.openInputStream(contentUri)).thenReturn(ByteArrayInputStream(bytes))

        val outcome = copier.copyUriToCache(contentUri, "application/pdf")
        assertTrue(outcome is IncomingContentCopier.CopyOutcome.Copied)
        val copied = outcome as IncomingContentCopier.CopyOutcome.Copied
        assertEquals("lecture.pdf", copied.file["displayName"])
        assertEquals("application/pdf", copied.file["mimeType"])
        val stagedFile = File(copied.file["path"]!!)
        assertTrue(stagedFile.exists())
        assertEquals(bytes.size.toLong(), stagedFile.length())
        assertNotNull(stagedFile.parentFile)
        assertEquals(
            File(cacheDir, IncomingContentCopier.INCOMING_DIR).canonicalPath,
            stagedFile.parentFile!!.canonicalPath,
        )

        // Streaming size limit enforcement (maxFileBytes = 1024).
        val hugeUri =
            mockUri(
                scheme = "content",
                authority = "com.example.docs",
                path = "/files/huge.pdf",
                lastPathSegment = "huge.pdf",
            )
        `when`(contentResolver.getType(hugeUri)).thenReturn("application/pdf")
        `when`(contentResolver.openInputStream(hugeUri)).thenReturn(ByteArrayInputStream(ByteArray(2048) { 7 }))

        val oversized = copier.copyUriToCache(hugeUri, "application/pdf")
        assertEquals(IncomingContentCopier.CopyOutcome.TooLarge("huge.pdf"), oversized)
    }

    @Test
    fun copyUriToCacheIgnoresUnsupportedMimeType() {
        val contentUri =
            mockUri(
                scheme = "content",
                authority = "com.example.docs",
                path = "/files/notes.txt",
                lastPathSegment = "notes.txt",
            )
        `when`(contentResolver.getType(contentUri)).thenReturn("text/plain")

        val outcome = copier.copyUriToCache(contentUri, "text/plain")
        assertEquals(IncomingContentCopier.CopyOutcome.Ignored, outcome)
        verify(contentResolver, never()).openInputStream(contentUri)
    }

    @Test
    fun copyUriToCacheRespectsBatchByteLimitAndZeroRemainingBudget() {
        val uri =
            mockUri(
                scheme = "content",
                authority = "com.example.docs",
                path = "/files/batch.pdf",
                lastPathSegment = "batch.pdf",
            )
        `when`(contentResolver.getType(uri)).thenReturn("application/pdf")
        `when`(contentResolver.openInputStream(uri))
            .thenAnswer { ByteArrayInputStream(ByteArray(200) { 5 }) }

        val fit = copier.copyUriToCache(uri, "application/pdf", maxBytesLimit = 250L)
        assertTrue(fit is IncomingContentCopier.CopyOutcome.Copied)
        assertEquals(200L, (fit as IncomingContentCopier.CopyOutcome.Copied).bytesCopied)

        val exceeded = copier.copyUriToCache(uri, "application/pdf", maxBytesLimit = 100L)
        assertEquals(IncomingContentCopier.CopyOutcome.TooLarge("batch.pdf"), exceeded)

        val zeroBudgetUri =
            mockUri(
                scheme = "content",
                authority = "com.example.docs",
                path = "/files/exhausted.pdf",
                lastPathSegment = "exhausted.pdf",
            )
        `when`(contentResolver.getType(zeroBudgetUri)).thenReturn("application/pdf")
        val exhausted = copier.copyUriToCache(zeroBudgetUri, "application/pdf", maxBytesLimit = 0L)
        assertEquals(IncomingContentCopier.CopyOutcome.TooLarge("exhausted.pdf"), exhausted)
        verify(contentResolver, never()).openInputStream(zeroBudgetUri)
    }
}
