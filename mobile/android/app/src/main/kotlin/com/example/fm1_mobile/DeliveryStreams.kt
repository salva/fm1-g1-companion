package com.example.fm1_mobile

import java.io.File
import java.io.InputStream
import java.io.InterruptedIOException
import java.io.OutputStream
import java.security.MessageDigest

internal enum class DeliveryFormat(val filename: String, val mime: String) {
    MIDI("cancion.mid", "audio/midi"),
    WAV("cancion.wav", "audio/wav"),
    PROJECT("proyecto.json", "application/json"),
    BACKUP("copia-privada.zip", "application/zip");

    companion object {
        fun select(file: File, backup: Boolean, share: Boolean): DeliveryFormat {
            val format = entries.single { it.filename.substringAfterLast('.') == file.extension.lowercase() }
            require((format == BACKUP) == backup && !(backup && share))
            return format
        }
    }
}

internal enum class DeliveryCheck { VERIFIED, UNREADABLE, DIFFERENT }

// A successful close matters: providers may report write errors only then.
internal fun deliverStreams(
    source: File,
    output: () -> OutputStream,
    reopen: () -> InputStream,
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
            if (n < 0) break
            count += n
            if (count > size) return null
            sink?.write(buffer, 0, n)
            hash.update(buffer, 0, n)
        }
        return if (count == size) hash.digest() else null
    }
    val expected = source.inputStream().use { input ->
        if (cancelled()) throw InterruptedIOException()
        output().use { checkNotNull(digest(input, it)) }
    }
    val actual = try {
        reopen().use { digest(it, null) }
    } catch (e: Exception) {
        if (cancelled()) throw e
        return DeliveryCheck.UNREADABLE
    }
    return if (expected.contentEquals(actual)) DeliveryCheck.VERIFIED else DeliveryCheck.DIFFERENT
}
