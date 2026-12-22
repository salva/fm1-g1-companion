package com.example.fm1_mobile

import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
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
        check(runCatching { DeliveryFormat.select(File("a.bin"), true, false) }.isFailure)
        check(runCatching { DeliveryFormat.select(File("a.bin"), false, false) }.isFailure)
        check(DeliveryFormat.select(source, false, true) == DeliveryFormat.WAV)
        check(emptyDocument(0, 1))
        for (size in listOf(null, -1L, 1L)) check(!emptyDocument(size, 1))
        for (rows in listOf(0, 2)) check(!emptyDocument(0, rows))

        val root = File(dir, "cache")
        val cache = DeliveryCache(root, quota = 10, slots = 2)
        fun attachment(id: String) = File(root, "$id/cancion.mid").apply {
            check(checkNotNull(parentFile).mkdirs())
            writeBytes(ByteArray(4))
        }
        val fresh = attachment("fresh")
        val old = attachment("old")
        check(!cache.available(1))
        check(old.setLastModified(System.currentTimeMillis() - TimeUnit.DAYS.toMillis(2)))
        check(!cache.available(7))
        check(cache.available(6))
        check(fresh.exists() && !old.exists() && source.exists())

        // A provider stuck in open must not stall a second transfer. Once
        // released after cancellation, it must not write or start a reread.
        val pool = deliveryWorkers()
        val blocked = CountDownLatch(1)
        val release = CountDownLatch(1)
        val cancelled = AtomicBoolean()
        try {
            val late = pool.submit<Boolean> {
                runCatching {
                    deliverStreams(source, {
                        blocked.countDown()
                        release.await()
                        object : OutputStream() {
                            override fun write(b: Int) = error("late write")
                        }
                    }, { error("late reread") }, cancelled = cancelled::get)
                }.exceptionOrNull() is java.io.InterruptedIOException
            }
            check(blocked.await(2, TimeUnit.SECONDS))
            cancelled.set(true)
            val other = pool.submit<DeliveryCheck> { copy().also { release.await() } }
            check(runCatching { pool.execute {} }.exceptionOrNull() is RejectedExecutionException)
            release.countDown()
            check(other.get(2, TimeUnit.SECONDS) == DeliveryCheck.VERIFIED)
            check(late.get(2, TimeUnit.SECONDS))
        } finally {
            release.countDown()
            pool.shutdownNow()
        }
    } finally {
        dir.deleteRecursively()
    }
}
