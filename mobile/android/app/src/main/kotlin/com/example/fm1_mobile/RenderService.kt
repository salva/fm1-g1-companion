package com.example.fm1_mobile

import android.app.Service
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Process
import android.os.RemoteException
import java.io.File

internal const val START_RENDER = 1
internal const val CANCEL_RENDER = 2
internal const val RENDER_RESULT = 3
internal const val REQUEST = "request"
internal const val OUTPUT = "output"

class RenderService : Service() {
    private external fun render(directory: String): String?
    private external fun cancelNative()
    private var request: String? = null
    private val main = Handler(Looper.getMainLooper())
    private val inbox = Messenger(Handler(Looper.getMainLooper()) { message ->
        val id = message.data.getString(REQUEST)
        when (message.what) {
            START_RENDER -> {
                if (request != null || id == null || !Regex("request-[a-zA-Z0-9_-]+").matches(id)) {
                    android.util.Log.e("FM1Render","Rejected request envelope")
                    terminate()
                } else {
                    start(id, message.replyTo)
                }
            }
            CANCEL_RENDER -> if (id == request) {
                main.postDelayed({ terminate() }, 500)
                cancelNative()
            }
        }
        true
    })

    override fun onCreate() {
        super.onCreate()
        System.loadLibrary("fm1_render")
        main.postDelayed({ terminate() }, 15_000)
    }

    private fun start(id: String, reply: Messenger) {
        request = id
        main.removeCallbacksAndMessages(null)
        main.postDelayed({ terminate() }, 15 * 60_000L)
        Thread(null, {
            val name = runCatching {
                // Android can alias /data/user/0 and /data/data. Resolve the
                // OS-owned base first, then forbid links within our subtree.
                val dir = File(filesDir.canonicalFile, "fm1/render-v1/$id")
                check(dir.canonicalFile == dir)
                require(dir.isDirectory)
                render(dir.path)
            }.onFailure { android.util.Log.e("FM1Render","Worker failed: ${it.javaClass.simpleName}") }.getOrNull()
            if (name == null) android.util.Log.e("FM1Render","No verified WAV returned")
            main.post {
                // Stay alive until the client has received the reply and unbound.
                main.postDelayed({ terminate() }, 5_000)
                try {
                    reply.send(Message.obtain(null, RENDER_RESULT).apply {
                        data.putString(REQUEST, id)
                        data.putString(OUTPUT, name)
                    })
                } catch (_: RemoteException) {
                    terminate()
                }
            }
        }, "G1-WAV", 4L shl 20).start()
    }

    private fun terminate() = Process.killProcess(Process.myPid())

    override fun onBind(intent: Intent) = inbox.binder

    override fun onUnbind(intent: Intent): Boolean {
        terminate()
        return false
    }

    override fun onDestroy() = terminate()
}
