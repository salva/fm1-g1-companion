package com.example.fm1_mobile

import android.app.Activity
import android.app.Application
import android.media.midi.*
import android.os.*
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

class MidiBridge(private val activity: Activity, messenger: BinaryMessenger) :
    Application.ActivityLifecycleCallbacks {
    companion object {
        // Also serialize replacement activities. A cold process may have lost a B ACK.
        private val serial = Executors.newSingleThreadExecutor()
        private var owner: MidiBridge? = null
        private var until = SystemClock.elapsedRealtime() + 5100
    }

    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "fm1/midi")
    private val manager = activity.getSystemService(MidiManager::class.java)
    private val epoch = AtomicLong()
    @Volatile private var foreground = true
    @Volatile private var disposed = false
    @Volatile private var current = -1
    @Volatile private var frames = MidiFrames()
    private var device: MidiDevice? = null
    private var input: MidiInputPort? = null
    private var output: MidiOutputPort? = null
    private var abort: ByteArray? = null
    private var attempted = false
    private var generation = -1L
    private val callback = object : MidiManager.DeviceCallback() {
        override fun onDeviceRemoved(info: MidiDeviceInfo) {
            if (info.id == current) invalidate()
        }
    }

    init {
        activity.application.registerActivityLifecycleCallbacks(this)
        channel.setMethodCallHandler { call, result ->
            val stamp = epoch.get()
            serial.execute {
                try {
                    val value = handle(call, stamp)
                    result.success(value)
                } catch (_: Exception) {
                    if (call.method != "list" && generation == call.argument<Number>("generation")?.toLong())
                        close(false)
                    result.error("midi", "Puerto ocupado, permiso denegado o conexión perdida.", null)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun devices(): List<MidiDeviceInfo> {
        val midi = manager ?: return emptyList()
        val all = if (Build.VERSION.SDK_INT >= 33)
            midi.getDevicesForTransport(MidiManager.TRANSPORT_MIDI_BYTE_STREAM)
        else midi.devices.toList()
        return all.filter { it.type == MidiDeviceInfo.TYPE_USB }
    }

    private fun handle(call: MethodCall, stamp: Long): Any? {
        if (call.method == "list") return mapOf(
            "free" to activity.filesDir.usableSpace,
            "wait" to remaining(),
            "devices" to devices().map {
                mapOf("id" to it.id, "inputs" to it.inputPortCount, "outputs" to it.outputPortCount,
                    "name" to it.properties.getString(MidiDeviceInfo.PROPERTY_NAME)?.take(80))
            })
        val id = call.argument<Number>("generation")!!.toLong()
        if (call.method == "close") {
            if (generation == id) close(call.argument<Boolean>("released") == true)
            return remaining()
        }
        check(!disposed && foreground && stamp == epoch.get())
        if (call.method == "open") {
            check(owner == null && remaining() == 0L)
            val midi = checkNotNull(manager)
            val info = devices().single { it.id == call.argument<Int>("id") }
            val to = call.argument<Int>("input")!!
            val from = call.argument<Int>("output")!!
            check(to in 0 until info.inputPortCount && from in 0 until info.outputPortCount)
            owner = this
            generation = id
            frames = MidiFrames()
            current = info.id
            if (Build.VERSION.SDK_INT >= 33)
                midi.registerDeviceCallback(MidiManager.TRANSPORT_MIDI_BYTE_STREAM,
                    { task -> main.post(task) }, callback)
            else @Suppress("DEPRECATION") midi.registerDeviceCallback(callback, main)
            val opened = CompletableFuture<MidiDevice?>()
            midi.openDevice(info, { d ->
                if (!opened.complete(d)) serial.execute { runCatching { d?.close() } }
            }, main)
            try {
                device = checkNotNull(opened.get(3, TimeUnit.SECONDS))
            } finally {
                if (!opened.cancel(false) && device == null)
                    runCatching { opened.getNow(null)?.close() }
            }
            check(stamp == epoch.get())
            input = checkNotNull(device!!.openInputPort(to))
            output = checkNotNull(device!!.openOutputPort(from))
            val queue = frames
            output!!.connect(object : MidiReceiver() {
                override fun onSend(data: ByteArray, offset: Int, count: Int, timestamp: Long) =
                    queue.feed(data, offset, count)
            })
            return null
        }
        check(call.method == "exchange" && generation == id && owner === this)
        val tx = call.argument<ByteArray>("tx")!!
        if (tx.isNotEmpty()) {
            check(allowedMidi(tx))
            if (tx.size == 18 && tx[5].toInt() == 66) {
                val a = call.argument<ByteArray>("abort")!!
                check(allowedMidi(a) && a.size == 18 && a[5].toInt() == 65 &&
                    a.copyOfRange(6,10).contentEquals(tx.copyOfRange(6,10)))
                abort = a
            }
            if (tx.size == 18 && tx[5].toInt() == 65) attempted = true
            input!!.send(tx, 0, tx.size)
        }
        return frames.receive(call.argument<Int>("ms")!!)
    }

    private fun remaining() = (until - SystemClock.elapsedRealtime()).coerceAtLeast(0)

    private fun close(released: Boolean) {
        if (owner !== this) return
        frames.stop()
        abort?.let {
            if (!released) {
                if (!attempted) runCatching { input?.send(it, 0, it.size) }
                until = SystemClock.elapsedRealtime() + 5100
            }
        }
        abort = null
        attempted = false
        current = -1
        runCatching { manager?.unregisterDeviceCallback(callback) }
        runCatching { output?.close() }
        runCatching { input?.close() }
        runCatching { device?.close() }
        output = null
        input = null
        device = null
        generation = -1
        owner = null
    }

    private fun invalidate() {
        epoch.incrementAndGet()
        frames.stop()
        serial.execute { close(false) }
    }
    fun dispose() {
        if (disposed) return
        disposed = true
        activity.application.unregisterActivityLifecycleCallbacks(this)
        channel.setMethodCallHandler(null)
        invalidate()
    }
    override fun onActivityStopped(a: Activity) {
        if (a === activity) { foreground = false; invalidate() }
    }
    override fun onActivityResumed(a: Activity) { if (a === activity) foreground = true }
    override fun onActivityDestroyed(a: Activity) { if (a === activity) dispose() }
    override fun onActivityStarted(a: Activity) {}
    override fun onActivityPaused(a: Activity) {}
    override fun onActivityCreated(a: Activity, state: Bundle?) {}
    override fun onActivitySaveInstanceState(a: Activity, state: Bundle) {}
}
