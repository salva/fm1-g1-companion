package com.example.fm1_mobile

import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.Files

// JVM smoke test; compile alongside AudioBridge.kt. No Android device required.
fun main() {
    val wav = ByteBuffer.allocate(84).order(ByteOrder.LITTLE_ENDIAN).apply {
        put("RIFF".toByteArray()).putInt(76).put("WAVEJUNK".toByteArray())
        putInt(1).putShort(0)
        put("fmt ".toByteArray()).putInt(40)
        putShort(-2).putShort(2).putInt(44100).putInt(264600)
        putShort(6).putShort(24).putShort(22).putShort(24).putInt(3)
        putInt(1).putInt(0x00100000).putInt(0xaa000080.toInt()).putInt(0x719b3800)
        put("data".toByteArray()).putInt(6)
        put(byteArrayOf(0, 0, -128, -1, -1, 127))
    }.array()
    val path = Files.createTempFile("audio-test", ".wav")
    try {
        Files.write(path, wav)
        RandomAccessFile(path.toFile(), "rw").use { file ->
            fun locate(frames: Long): Long {
                file.seek(0)
                return file.pcmOffset(frames)
            }
            check(locate(1) == 78L)
            val stereo = FloatArray(2)
            decode24(wav.copyOfRange(78, 84), stereo, 2)
            check(stereo[0] == -1f && stereo[1] == 8388607f / 8388608f)
            check(runCatching { locate(2) }.isFailure)
            file.seek(34)
            file.writeInt(0)
            check(runCatching { locate(1) }.isFailure)
            file.seek(0)
            file.write(wav)
            file.setLength(83)
            check(runCatching { locate(1) }.isFailure)
        }
    } finally {
        Files.delete(path)
    }
}
