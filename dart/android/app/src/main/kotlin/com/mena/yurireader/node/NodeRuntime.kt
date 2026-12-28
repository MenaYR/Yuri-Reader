package com.mena.yurireader.node

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

/// Starts the embedded Node runtime once per process for the tracker service.
///
/// The native side runs the runtime on its own thread, sends its output to
/// logcat, and reads the port the service chose from the `READY:<port>` line it
/// prints. That line is the same handshake the desktop sidecar uses, so the
/// Dart caller sees one contract on every platform.
object NodeRuntime {
    private val started = AtomicBoolean(false)
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var loaded = false

    private external fun startNative(script: String, dataDir: String): Int

    fun start(script: String, dataDir: String, result: MethodChannel.Result) {
        // A missing script makes Node abort the process, so reject it here.
        val scriptFile = java.io.File(script)
        if (!scriptFile.isFile) {
            result.error("RUNTIME_START_FAILED", "tracker script not found: $script", null)
            return
        }
        if (!load(result)) return
        if (!started.compareAndSet(false, true)) {
            result.error("ALREADY_RUNNING", "the tracker runtime is already running", null)
            return
        }
        pending = result
        Thread({
            val code = startNative(script, dataDir)
            if (code != 0) {
                main.post {
                    val r = pending ?: return@post
                    pending = null
                    started.set(false)
                    r.error("RUNTIME_START_FAILED", "the tracker runtime could not start ($code)", null)
                }
            }
        }, "yuri-node").start()
    }

    @JvmStatic
    fun onReady(port: Int) {
        main.post {
            val r = pending ?: return@post
            pending = null
            r.success(port)
        }
    }

    @JvmStatic
    fun onExit(code: Int) {
        main.post {
            val r = pending ?: return@post
            pending = null
            started.set(false)
            r.error("RUNTIME_EXITED", "the tracker runtime exited with code $code", null)
        }
    }

    // The runtime ships for arm64 only, so an x86_64 image has no library to
    // load. That is reported to the caller instead of crashing the app.
    private fun load(result: MethodChannel.Result): Boolean {
        if (loaded) return true
        try {
            System.loadLibrary("node")
            System.loadLibrary("yinode")
            loaded = true
            return true
        } catch (e: UnsatisfiedLinkError) {
            result.error("RUNTIME_UNAVAILABLE", e.message, null)
            return false
        }
    }
}
