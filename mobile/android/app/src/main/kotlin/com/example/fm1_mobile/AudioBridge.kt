package com.example.fm1_mobile

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.*
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.RandomAccessFile
import java.util.concurrent.Executors

private const val RATE = 44100
private const val BLOCK = 512

// Hound writes WAVE_FORMAT_EXTENSIBLE for PCM24. Skip ancillary chunks, including padding.
internal fun RandomAccessFile.pcmOffset(frames: Long): Long {
    fun u16() = readUnsignedByte() or (readUnsignedByte() shl 8)
    fun u32() = u16().toLong() or (u16().toLong() shl 16)
    require(readInt() == 0x52494646 && u32() + 8 == length() && readInt() == 0x57415645)
    var format = false
    var data = -1L
    while (filePointer < length()) {
        val tag = readInt()
        val size = u32()
        val next = filePointer + size + size % 2
        require(next <= length())
        when (tag) {
            0x666d7420 -> {
                require(!format && size >= 16)
                val type = u16()
                require(u16() == 2 && u32() == 44100L && u32() == 264600L)
                require(u16() == 6 && u16() == 24)
                if (type == 0xfffe) {
                    require(size >= 40 && u16() == 22 && u16() == 24)
                    val mask = u32()
                    require(mask == 0L || mask == 3L)
                    require(u32() == 1L && readInt() == 0x00001000)
                    require(readInt() == 0x800000aa.toInt() && readInt() == 0x00389b71)
                } else require(type == 1)
                format = true
            }
            0x64617461 -> {
                require(data < 0 && frames > 0 && size == frames * 6)
                data = filePointer
            }
        }
        seek(next)
    }
    require(format && data >= 0)
    return data
}

internal fun decode24(bytes: ByteArray, samples: FloatArray, count: Int) {
    for (i in 0 until count) {
        val j = i * 3
        val signed = (bytes[j + 2].toInt() shl 16) or
            ((bytes[j + 1].toInt() and 255) shl 8) or (bytes[j].toInt() and 255)
        samples[i] = signed / 8388608f
    }
}

@Suppress("DEPRECATION")
class AudioBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "fm1/audio")
    private val manager = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()
    private var current: Session? = null

    private inner class Session(val id: Long) {
        val initialRoute = mediaRoute()
        @Volatile var cancelled = false
        @Volatile var track: AudioTrack? = null
        var start = 0L
        var end = 0L
        var loop = -1L
        var route: Int? = null
        var request: AudioFocusRequest? = null
        val listener = AudioManager.OnAudioFocusChangeListener {
            if (it < 0) interrupt(this)
        }

        fun position(): Long {
            val head = track?.playbackHeadPosition?.toLong()?.and(0xffffffffL) ?: return start
            val frame = start + head
            return if (loop >= 0 && frame >= end) loop + (frame - end) % (end - loop)
            else minOf(frame, end)
        }

        fun focus(): Boolean {
            val status = if (Build.VERSION.SDK_INT >= 26) {
                val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(attributes).setWillPauseWhenDucked(true)
                    .setOnAudioFocusChangeListener(listener, main).build()
                request = focus
                manager.requestAudioFocus(focus)
            } else manager.requestAudioFocus(listener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
            return status == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        }
    }

    private fun outputs() = manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.id }.toSet()
    private fun mediaRoute() = if (Build.VERSION.SDK_INT >= 33) {
        manager.getAudioDevicesForAttributes(attributes).map { it.id }.toSet()
    } else emptySet()
    private var devices = outputs()
    private val changes = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<AudioDeviceInfo>) = checkDevices()
        override fun onAudioDevicesRemoved(removed: Array<AudioDeviceInfo>) = checkDevices()
    }

    private fun checkDevices() {
        val now = outputs()
        if (devices != now) current?.let { interrupt(it) }
        devices = now
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            current?.let { interrupt(it) }
        }
    }

    private fun available() = activity.hasWindowFocus() && manager.mode == AudioManager.MODE_NORMAL

    init {
        manager.registerAudioDeviceCallback(changes, main)
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY).apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED)
        }
        if (Build.VERSION.SDK_INT >= 33) activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        else activity.registerReceiver(receiver, filter)

        channel.setMethodCallHandler { call, result ->
            val id = call.argument<Number>("id")!!.toLong()
            val session = current
            try {
                when (call.method) {
                    "arm" -> {
                        session?.let { stop(it) }
                        val next = Session(id)
                        current = next
                        if (available() && next.focus()) {
                            startMonitoring()
                            result.success(true)
                        } else {
                            stop(next)
                            result.success(false)
                        }
                    }
                    "stop" -> result.success(if (session?.id == id) stop(session) else null)
                    "play" -> {
                        if (session?.id != id || !available() || session.initialRoute != mediaRoute()) {
                            if (session?.id == id) interrupt(session)
                            result.success(false)
                        } else {
                            val path = call.argument<String>("path")!!
                            val frames = call.argument<Number>("frames")!!.toLong()
                            session.start = call.argument<Number>("start")!!.toLong()
                            session.end = call.argument<Number>("end")!!.toLong()
                            session.loop = call.argument<Number>("loop")!!.toLong()
                            require(session.start in 0 until session.end && session.end <= frames)
                            require(session.loop in -1L..session.start)
                            worker.execute { stream(session, path, frames) }
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                current?.let { stop(it) }
                result.error("audio", "Salida no disponible", null)
            }
        }
    }

    // Also covers calls during render on devices where focus loss arrives late.
    private val monitor: Runnable = object : Runnable {
        override fun run() {
            val session = current ?: return
            if (!available() || session.initialRoute != mediaRoute()) return interrupt(session)
            if (session.track != null) event(session, "position", session.position())
            main.postDelayed(this, 80)
        }
    }

    private fun startMonitoring() {
        main.post(monitor)
    }

    private fun event(session: Session, name: String, frame: Long?) {
        channel.invokeMethod(name, mapOf("id" to session.id, "frame" to frame))
    }

    private fun interrupt(session: Session, reason: String = "interrupted") {
        if (current === session) event(session, reason, stop(session))
    }

    private fun stop(session: Session): Long? {
        current = null
        main.removeCallbacks(monitor)
        val frame = synchronized(session) {
            session.cancelled = true
            session.track?.let {
                try {
                    it.pause()
                    val frame = session.position()
                    it.flush()
                    frame
                } catch (_: IllegalStateException) {
                    // A removed device can invalidate the track before pause.
                    null
                }
            }
        }
        if (Build.VERSION.SDK_INT >= 26) session.request?.let { manager.abandonAudioFocusRequest(it) }
        else manager.abandonAudioFocus(session.listener)
        return frame
    }

    private fun stream(session: Session, path: String, frames: Long) {
        var reason = "wav"
        var output: AudioTrack? = null
        try {
            RandomAccessFile(path, "r").use { file ->
                val offset = file.pcmOffset(frames)
                file.seek(offset + session.start * 6)
                reason = "output"
                val stereo = AudioFormat.CHANNEL_OUT_STEREO
                val pcm = AudioFormat.ENCODING_PCM_FLOAT
                val minimum = AudioTrack.getMinBufferSize(RATE, stereo, pcm)
                require(minimum > 0)
                val track = AudioTrack.Builder().setAudioAttributes(attributes)
                    .setAudioFormat(AudioFormat.Builder().setSampleRate(RATE)
                        .setChannelMask(stereo).setEncoding(pcm).build())
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setBufferSizeInBytes(maxOf(minimum, BLOCK * 16)).build()
                output = track
                track.addOnRoutingChangedListener(AudioRouting.OnRoutingChangedListener {
                    if (current === session) {
                        val id = it.routedDevice?.id
                        if (id == null || (session.route != null && id != session.route)) interrupt(session)
                        session.route = id
                    }
                }, main)
                synchronized(session) {
                    if (session.cancelled) return
                    track.play()
                    session.track = track
                }
                main.post {
                    if (current === session) {
                        session.route = track.routedDevice?.id
                        event(session, "playing", session.start)
                    }
                }
                pump(file, offset, session, track)
                reason = "finished"
            }
        } catch (_: Exception) {
            // Report only the stage; paths belong to the private library.
        } finally {
            val track = output
            main.post {
                interrupt(session, reason)
                track?.release()
            }
        }
    }

    private fun pump(file: RandomAccessFile, offset: Long, session: Session, track: AudioTrack) {
        val bytes = ByteArray(BLOCK * 6)
        val samples = FloatArray(BLOCK * 2)
        var cursor = session.start
        // A seek near EOF can leave less PCM than the stream startup threshold.
        var padding = (track.bufferSizeInFrames - (session.end - session.start)).coerceAtLeast(0)
        var head = 0
        var advanced = SystemClock.elapsedRealtime()
        while (!session.cancelled) {
            val now = track.playbackHeadPosition
            if (now != head) {
                advanced = SystemClock.elapsedRealtime()
                head = now
            }
            check(SystemClock.elapsedRealtime() - advanced < 3000)
            if (cursor == session.end && session.loop >= 0) {
                cursor = session.loop
                file.seek(offset + cursor * 6)
            }
            val n: Int
            if (cursor == session.end) {
                if (session.position() == session.end) return
                if (padding == 0L) {
                    Thread.sleep(4)
                    continue
                }
                n = minOf(padding, BLOCK.toLong()).toInt()
                padding -= n
                samples.fill(0f)
            } else {
                n = minOf(session.end - cursor, BLOCK.toLong()).toInt()
                file.readFully(bytes, 0, n * 6)
                decode24(bytes, samples, n * 2)
                cursor += n
            }
            var sent = 0
            while (sent < n * 2) {
                val written = synchronized(session) {
                    if (session.cancelled) return
                    track.write(samples, sent, n * 2 - sent, AudioTrack.WRITE_NON_BLOCKING)
                }
                check(written >= 0)
                if (written == 0) {
                    check(SystemClock.elapsedRealtime() - advanced < 3000)
                    Thread.sleep(4)
                }
                sent += written
            }
        }
    }

    fun dispose() {
        current?.let { stop(it) }
        channel.setMethodCallHandler(null)
        manager.unregisterAudioDeviceCallback(changes)
        activity.unregisterReceiver(receiver)
        worker.shutdown()
    }
}
