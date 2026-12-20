package com.example.fm1_mobile

import java.io.File
import java.io.InputStream
import java.io.InterruptedIOException
import java.io.OutputStream
import java.security.MessageDigest
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

internal enum class DeliveryFormat(val filename: String, val mime: String) {
    MIDI("cancion.mid", "audio/midi"),
    WAV("cancion.wav", "audio/wav"),
    PROJECT("proyecto.json", "application/json"),
    BACKUP("copia-privada.zip", "application/zip"),
    IMAGE("copia-privada.bin", "application/octet-stream");

    companion object {
        fun select(file: File, backup: Boolean, share: Boolean): DeliveryFormat {
            val format = entries.single { it.filename.substringAfterLast('.') == file.extension.lowercase() }
            require((format == BACKUP || format == IMAGE) == backup && !(backup && share))
            return format
        }
    }
}

// Never queue behind a stuck provider or spawn unlimited replacement threads.
internal fun deliveryWorkers() = ThreadPoolExecutor(
    0, 2, 30, TimeUnit.SECONDS, SynchronousQueue(),
)

internal fun emptyDocument(size: Long?, rows: Int) = rows == 1 && size == 0L

// Keep recent URI grants usable even at capacity. Only the serialized local
// worker manages this dedicated cache; it never evicts to admit a new share.
internal class DeliveryCache(
    private val root: File,
    private val quota: Long = 4L shl 30,
    private val slots: Int = 32,
) {
    fun available(bytes: Long, now: Long = System.currentTimeMillis()): Boolean {
        if (!root.isDirectory && !root.mkdirs()) return false
        val cutoff = now - TimeUnit.DAYS.toMillis(1)
        var remaining = quota
        var count = 0
        for (dir in root.listFiles() ?: return false) {
            if (!dir.isDirectory || dir.canonicalFile != dir.absoluteFile) return false
            for (file in dir.listFiles() ?: return false) {
                if (!file.isFile || file.canonicalFile != file.absoluteFile) return false
                if (file.lastModified() in 1 until cutoff && file.delete()) continue
                remaining -= file.length()
            }
            if (!dir.delete()) count++
        }
        return count < slots && bytes in 1..remaining
    }
}

internal enum class DeliveryCheck { VERIFIED, UNREADABLE, DIFFERENT }

// A successful close matters: providers may report write errors only then.
internal fun deliverStreams(
    source: File,
    output: () -> OutputStream,
    reopen: () -> InputStream,
    progress: () -> Unit = {},
    cancelled: () -> Boolean,
): DeliveryCheck {
    val size = source.length()
    require(size > 0)
    val buffer = ByteArray(64 * 1024)
    fun digest(input: InputStream, sink: OutputStream?): ByteArray? {
        val hash = MessageDigest.getInstance("SHA-256")
        var count = 0L
        while (true) {
            if (cancelled()) throw InterruptedIOException()
            val n = input.read(buffer)
            if (cancelled()) throw InterruptedIOException()
            if (n < 0) break
            count += n
            if (count > size) return null
            sink?.write(buffer, 0, n)
            hash.update(buffer, 0, n)
            progress()
        }
        return if (count == size) hash.digest() else null
    }
    val expected = source.inputStream().use { input ->
        if (cancelled()) throw InterruptedIOException()
        output().use { checkNotNull(digest(input, it)) }
    }
    if (cancelled()) throw InterruptedIOException()
    val actual = try {
        reopen().use { digest(it, null) }
    } catch (e: Exception) {
        if (cancelled()) throw e
        return DeliveryCheck.UNREADABLE
    }
    return if (expected.contentEquals(actual)) DeliveryCheck.VERIFIED else DeliveryCheck.DIFFERENT
}
