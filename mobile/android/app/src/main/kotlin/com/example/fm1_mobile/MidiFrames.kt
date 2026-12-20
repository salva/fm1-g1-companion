package com.example.fm1_mobile

import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

internal class MidiFrames {
    private val frames = ArrayBlockingQueue<ByteArray>(16)
    private val buffer = ByteArray(320)
    private var length = 0
    @Volatile private var failed = false

    fun stop() {
        failed = true
        frames.clear()
        frames.offer(byteArrayOf())
    }

    @Synchronized fun feed(bytes: ByteArray, offset: Int, count: Int) {
        for (i in offset until offset + count) {
            if (failed) return
            when (val b = bytes[i].toInt() and 255) {
                in 248..255 -> continue
                240 -> { buffer[0] = b.toByte(); length = 1 }
                247 -> {
                    if (length > 0) {
                        buffer[length++] = b.toByte()
                        if (!frames.offer(buffer.copyOf(length))) stop()
                    }
                    length = 0
                }
                in 128..246 -> length = 0
                else -> if (length > 0) {
                    if (length == buffer.lastIndex) length = 0
                    else buffer[length++] = bytes[i]
                }
            }
        }
    }

    fun receive(ms: Int): ByteArray {
        check(!failed)
        val frame = frames.poll(ms.coerceIn(1, 1000).toLong(), TimeUnit.MILLISECONDS)
        check(!failed)
        return frame ?: byteArrayOf()
    }
}

internal fun allowedMidi(frame: ByteArray): Boolean {
    if (frame.contentEquals(byteArrayOf(-16,0,50,69,0,0,0,64,127,-9)) ||
        frame.contentEquals(byteArrayOf(-16,0,50,69,8,0,0,64,0,126,1,-9))) return true
    return frame.size == 18 && frame.copyOf(5).contentEquals(byteArrayOf(-16,125,103,49,1)) &&
        frame[5].toInt().toChar() in "IBREA" && frame.last() == (-9).toByte() &&
        (1..16).all { frame[it] >= 0 }
}
