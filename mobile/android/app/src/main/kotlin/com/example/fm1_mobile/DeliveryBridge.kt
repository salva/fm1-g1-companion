package com.example.fm1_mobile

import android.app.Activity
import android.app.AlertDialog
import android.content.ClipData
import android.content.ContentResolver
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

class DeliveryProvider : FileProvider()

private const val CREATE = 0x464d
private const val CANCELLED = "Cancelado. Tu copia sigue aquí."
private const val UNCERTAIN = "Destino incierto · puede estar vacío o parcial. Compruébalo antes de repetir. Conservamos la copia privada."
private const val PRIVATE = "Sólo en privado. Comprueba el espacio y la aplicación de destino."
private const val IDLE_MS = 60_000L
private const val NOT_EMPTY = "No se pudo confirmar que el destino esté vacío. No se escribió. Elige un nombre nuevo en otro destino."
private val providers = deliveryWorkers()
private val attachments = Executors.newSingleThreadExecutor()

class DeliveryBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "fm1/delivery")
    private val main = Handler(Looper.getMainLooper())
    private val root = File(activity.cacheDir, "fm1-music").canonicalFile
    private val cache = DeliveryCache(root)
    private class Job(val source: File, val format: DeliveryFormat, var reply: MethodChannel.Result?) {
        var picking = false
        @Volatile var cancelled = false
        @Volatile var lastProgress = SystemClock.uptimeMillis()
        var complete: ((String) -> Unit)? = null
    }
    private var active: Job? = null
    private var dialog: AlertDialog? = null

    init {
        attachments.execute { cache.available(0) }
        channel.setMethodCallHandler { call, result ->
            when {
                call.method == "space" -> result.success(activity.filesDir.usableSpace)
                call.method != "deliver" -> result.notImplemented()
                active != null -> result.success("Ya hay una entrega en curso.")
                else -> try {
                    val file = File(requireNotNull(call.argument<String>("path"))).canonicalFile
                    require(listOf(activity.filesDir, activity.noBackupFilesDir, activity.cacheDir)
                        .any { file.path.startsWith(it.canonicalPath + File.separator) })
                    require(file.isFile && file.length() > 0)
                    require(!file.path.startsWith(root.path + File.separator))
                    val share = requireNotNull(call.argument<Boolean>("share"))
                    val backup = requireNotNull(call.argument<Boolean>("privateBackup"))
                    val job = Job(file, DeliveryFormat.select(file, backup, share), result)
                    active = job
                    when {
                        share -> transfer(job, null)
                        backup -> confirmBackup(job)
                        else -> pick(job)
                    }
                } catch (_: Exception) {
                    active = null
                    result.success(PRIVATE)
                }
            }
        }
    }

    private fun finish(job: Job, message: String) {
        if (job !== active) return
        dialog?.dismiss()
        dialog = null
        active = null
        main.removeCallbacksAndMessages(job)
        job.complete = null
        job.reply?.success(message)
        job.reply = null
    }

    private fun confirmBackup(job: Job) {
        dialog = AlertDialog.Builder(activity)
            .setTitle("Guardar copia privada")
            .setMessage("Contiene memoria del FM‑1. Elige otro soporte de confianza y un nombre nuevo. Desinstalar puede borrar la biblioteca. Comprueba la copia al reimportarla.")
            .setPositiveButton("Elegir destino…") { _, _ -> pick(job) }
            .setNegativeButton("Cancelar") { _, _ -> finish(job, CANCELLED) }
            .setOnCancelListener { finish(job, CANCELLED) }
            .show()
    }

    @Suppress("DEPRECATION")
    private fun pick(job: Job) {
        if (active !== job) return
        job.picking = true
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            // DocumentsUI API 35 appends .rtx to audio/midi. Keep the
            // requested .mid extension on disk; sharing still uses audio/midi.
            type = if (job.format == DeliveryFormat.MIDI) "application/octet-stream" else job.format.mime
            putExtra(Intent.EXTRA_TITLE, job.format.filename)
        }
        try {
            activity.startActivityForResult(intent, CREATE)
        } catch (_: Exception) {
            finish(job, PRIVATE)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != CREATE) return false
        val job = active?.takeIf { it.picking } ?: return true
        job.picking = false
        val uri = data?.data
        when {
            resultCode == Activity.RESULT_CANCELED -> finish(job, CANCELLED)
            resultCode != Activity.RESULT_OK || uri?.scheme != "content" ||
                uri.authority == authority -> finish(job, UNCERTAIN)
            else -> try {
                transfer(job, uri)
            } catch (_: Exception) {
                finish(job, UNCERTAIN)
            }
        }
        return true
    }

    private val authority get() = "${activity.packageName}.fm1.delivery"

    private fun transfer(job: Job, destination: Uri?) {
        val progress = AlertDialog.Builder(activity)
            .setMessage("Copiando y verificando…")
            .setCancelable(false)
            .setNegativeButton("Cancelar", null)
            .show()
        dialog = progress
        progress.getButton(AlertDialog.BUTTON_NEGATIVE).setOnClickListener {
            job.cancelled = true
            finish(job, if (destination == null) CANCELLED else "Cancelado. $UNCERTAIN")
        }
        if (destination != null) {
            saveAsync(job, destination)
            return
        }
        attachments.execute {
            var attachment: File? = null
            val message = try {
                if (cache.available(job.source.length())) {
                    val dir = File(root, UUID.randomUUID().toString())
                    check(dir.mkdirs())
                    val copy = File(dir, job.format.filename)
                    attachment = copy
                    check(deliverStreams(job.source, copy::outputStream, copy::inputStream) {
                        job.cancelled
                    } == DeliveryCheck.VERIFIED)
                    null
                } else "Cuota de adjuntos agotada. Guarda el archivo o vuelve a compartir en 24 horas. Tu copia sigue aquí."
            } catch (_: Exception) {
                PRIVATE
            }
            activity.runOnUiThread {
                if (job !== active || job.cancelled || message != null) {
                    attachment?.let(::discardAttachment)
                    finish(job, message ?: PRIVATE)
                } else {
                    try {
                        send(job, checkNotNull(attachment))
                        finish(job, "Selector de compartir abierto. Recepción sin confirmar. Tu copia sigue aquí.")
                    } catch (_: Exception) {
                        attachment?.let(::discardAttachment)
                        finish(job, PRIVATE)
                    }
                }
            }
        }
    }

    private fun discardAttachment(file: File) {
        file.delete()
        file.parentFile?.delete()
    }

    private fun saveAsync(job: Job, uri: Uri) {
        job.lastProgress = SystemClock.uptimeMillis()
        job.complete = { finish(job, it) }
        val watchdog = object : Runnable {
            override fun run() {
                if (job !== active) return
                val deadline = job.lastProgress + IDLE_MS
                if (SystemClock.uptimeMillis() < deadline) {
                    main.postAtTime(this, job, deadline)
                } else {
                    job.cancelled = true
                    finish(job, "El proveedor no responde. $UNCERTAIN")
                }
            }
        }
        main.postAtTime(watchdog, job, job.lastProgress + IDLE_MS)
        try {
            Storage.submit(activity.applicationContext.contentResolver, job, uri, main)
        } catch (_: RejectedExecutionException) {
            finish(job, "Hay proveedores bloqueados. $UNCERTAIN")
        }
    }

    // A provider can ignore interruption indefinitely. A detached task must
    // retain neither the Activity nor the Flutter reply after cancellation.
    private object Storage {
        fun submit(resolver: ContentResolver, job: Job, uri: Uri, handler: Handler) {
            providers.execute {
                val message = try {
                    save(resolver, job, uri)
                } catch (_: Exception) {
                    UNCERTAIN
                }
                handler.post { job.complete?.invoke(message) }
            }
        }

        private fun save(resolver: ContentResolver, job: Job, uri: Uri): String {
            // CREATE_DOCUMENT can also return an existing URI. Never delete on error:
            // even a zero-length document is not proof of ownership.
            val empty = try {
                resolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use {
                    val index = it.getColumnIndex(OpenableColumns.SIZE)
                    val size = if (index >= 0 && it.moveToFirst() &&
                        it.getType(index) == Cursor.FIELD_TYPE_INTEGER) it.getLong(index) else null
                    emptyDocument(size, it.count)
                }
            } catch (_: Exception) {
                false
            }
            if (empty != true) return NOT_EMPTY
            val check = deliverStreams(
                job.source,
                { checkNotNull(resolver.openOutputStream(uri, "w")) },
                { checkNotNull(resolver.openInputStream(uri)) },
                { job.lastProgress = SystemClock.uptimeMillis() },
            ) { job.cancelled }
            return when (check) {
                DeliveryCheck.VERIFIED -> "Verificado por relectura. Tu copia sigue aquí."
                DeliveryCheck.UNREADABLE -> "Entregado al selector · sin verificar. Tu copia sigue aquí."
                DeliveryCheck.DIFFERENT -> "La relectura no coincide. $UNCERTAIN"
            }
        }
    }

    private fun send(job: Job, file: File) {
        val uri = FileProvider.getUriForFile(activity, authority, file)
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = job.format.mime
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri(job.format.filename, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(Intent.createChooser(intent, "Compartir música"))
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        active?.let {
            it.cancelled = true
            it.reply = null
            it.complete = null
            main.removeCallbacksAndMessages(it)
        }
        active = null
        dialog?.dismiss()
    }
}
