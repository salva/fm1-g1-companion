package com.example.fm1_mobile

// JVM-only test: compile together with MidiFrames.kt, no Android runtime.
fun main() {
    val queue = MidiFrames()
    val first = byteArrayOf(44, -16, 1, -8, 2, 77)
    queue.feed(first, 1, 4)
    val second = byteArrayOf(-9, -16, 3, -16, 4, -9)
    queue.feed(second, 0, second.size)
    check(queue.receive(1).contentEquals(byteArrayOf(-16, 1, 2, -9)))
    check(queue.receive(1).contentEquals(byteArrayOf(-16, 4, -9)))
    val huge = ByteArray(321)
    huge[0] = -16
    huge[320] = -9
    queue.feed(huge, 0, huge.size)
    check(queue.receive(1).isEmpty())
    repeat(17) { queue.feed(second, 3, 3) }
    check(runCatching { queue.receive(1) }.isFailure)
    queue.stop()
    check(runCatching { queue.receive(1) }.isFailure)
    for (op in 0..127) {
        val request = byteArrayOf(-16,125,103,49,1,op.toByte()) + ByteArray(11) + byteArrayOf(-9)
        check(allowedMidi(request) == (op.toChar() in "IBREA"))
    }
}
