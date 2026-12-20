package com.example.fm1_mobile

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class RenderBridge(activity: Activity, messenger: BinaryMessenger) {
    private val context = activity.applicationContext
    private val channel = MethodChannel(messenger, "fm1/render")
    private var disposed = false
    private var job: Job? = null

    // Activity recreation can overlap teardown of the previous engine.
    private companion object {
        var busy = false
    }

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.arguments as? String
            when (call.method) {
                "prepare" -> when {
                    busy -> result.error("busy", "H1 ocupado", null)
                    id == null -> result.error("request", "Petición inválida", null)
                    else -> {
                        busy = true
                        val next = Job(id, result)
                        job = next
                        next.bind()
                    }
                }
                "cancel" -> {
                    job?.takeIf { it.id == id }?.cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        job?.cancel()
    }

    private inner class Job(val id: String, val result: MethodChannel.Result) : ServiceConnection {
        private val main = Handler(Looper.getMainLooper())
        private var bound = false
        private var remote: IBinder? = null
        private var output: String? = null
        private var cancelled = false
        private val reply = Messenger(Handler(Looper.getMainLooper()) { message ->
            if (job === this && message.what == RENDER_RESULT && message.data.getString(REQUEST) == id) {
                output = message.data.getString(OUTPUT)
                unbind()
            }
            true
        })

        fun bind() {
            bound = runCatching {
                context.bindService(Intent(context, RenderService::class.java), this, Context.BIND_AUTO_CREATE)
            }.getOrDefault(false)
            if (!bound) finish()
            else main.postDelayed({ if (remote == null) finish() }, 15_000)
        }

        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (!bound || remote != null) return
            remote = binder
            try {
                binder.linkToDeath({ main.post { finish() } }, 0)
                send(START_RENDER)
                if (cancelled) cancel()
            } catch (_: RemoteException) {
                unbind()
                if (!binder.isBinderAlive) finish()
            }
        }

        private fun send(op: Int) {
            Messenger(remote!!).send(Message.obtain(null, op).apply {
                data.putString(REQUEST, id)
                replyTo = reply
            })
        }

        fun cancel() {
            cancelled = true
            if (remote != null && bound) {
                try {
                    send(CANCEL_RENDER)
                } catch (_: RemoteException) {
                    unbind()
                }
                main.postDelayed({ unbind() }, 750)
            }
        }

        override fun onServiceDisconnected(name: ComponentName) = finish()
        override fun onBindingDied(name: ComponentName) = finish()
        override fun onNullBinding(name: ComponentName) = finish()

        private fun unbind() {
            if (bound) {
                bound = false
                context.unbindService(this)
            }
        }

        private fun finish() {
            if (job !== this) return
            main.removeCallbacksAndMessages(null)
            unbind()
            job = null
            busy = false
            if (!disposed) when {
                cancelled -> result.error("cancelled", "Preparación cancelada", null)
                output == null -> result.error("render", "No se pudo preparar el WAV H1", null)
                else -> result.success(output)
            }
        }
    }
}
