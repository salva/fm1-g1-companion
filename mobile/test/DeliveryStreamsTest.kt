package com.example.fm1_mobile

import java.io.File
import java.io.IOException
import java.io.OutputStream
import kotlin.io.path.createTempDirectory

// JVM-only: compile alongside DeliveryStreams.kt, without an Android runtime.
fun main() {
    val dir = createTempDirectory().toFile()
    try {
        val source = File(dir, "large.wav")
        val target = File(dir, "target")
        val chunk = ByteArray(65536) { it.toByte() }
        source.outputStream().use { out -> repeat(81) { out.write(chunk) } }
        fun copy() = deliverStreams(source, target::outputStream, target::inputStream) { false }
        check(copy() == DeliveryCheck.VERIFIED)
        check(target.length() > 4 * 1024 * 1024)
        check(deliverStreams(source, target::outputStream, {
            throw SecurityException()
        }) { false } == DeliveryCheck.UNREADABLE)
        check(deliverStreams(source, target::outputStream, {
            target.writeBytes(chunk)
            target.inputStream()
        }) { false } == DeliveryCheck.DIFFERENT)
        check(deliverStreams(source, target::outputStream, {
            java.io.RandomAccessFile(target, "rw").use { it.write(42) }
            target.inputStream()
        }) { false } == DeliveryCheck.DIFFERENT)
        val failed = runCatching {
            deliverStreams(source, {
                object : OutputStream() {
                    override fun write(b: Int) = Unit
                    override fun close() = throw IOException("full")
                }
            }, target::inputStream) { false }
        }
        check(failed.exceptionOrNull() is IOException)
        var calls = 0
        check(runCatching {
            deliverStreams(source, target::outputStream, target::inputStream) { ++calls == 4 }
        }.exceptionOrNull() is java.io.InterruptedIOException)
        check(target.length() in 1 until source.length())
        check(copy() == DeliveryCheck.VERIFIED)
        for (backup in listOf(true, false)) {
            check(runCatching { DeliveryFormat.select(File("a.zip"), backup, true) }.isFailure)
            check(runCatching { DeliveryFormat.select(File("a.bin"), backup, true) }.isFailure)
        }
        check(DeliveryFormat.select(File("a.zip"), true, false) == DeliveryFormat.BACKUP)
        check(DeliveryFormat.select(source, false, true) == DeliveryFormat.WAV)
    } finally {
        dir.deleteRecursively()
    }
}
