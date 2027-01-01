package com.kikoeta.kikoeta_transl

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

/**
 * Owns the single shared FlutterEngine for the process so headless
 * `bindService()` cold starts and `MainActivity` UI share one Dart isolate.
 */
object KtEngineHost {
    const val ENGINE_ID = "kt_shared_engine"
    const val CONTROL_CHANNEL = "com.kikoeta.transl/local_control"

    private val mainHandler = Handler(Looper.getMainLooper())
    private val readyLock = Any()

    @Volatile
    private var dartReadyFuture: CompletableFuture<Unit> = CompletableFuture()

    @Volatile
    private var controlChannel: MethodChannel? = null

    @Volatile
    private var audioDecoderPlugin: AudioDecoderPlugin? = null

    @Volatile
    var foregroundListener: ((running: Boolean, title: String, progress: Double) -> Unit)? = null

    @Volatile
    var jobUpdateListener: ((jobId: String, status: String, cursor: Int) -> Unit)? = null

    fun getOrCreateEngine(context: Context): FlutterEngine {
        check(Looper.myLooper() == Looper.getMainLooper()) {
            "getOrCreateEngine must be called on the main thread"
        }
        val cache = FlutterEngineCache.getInstance()
        val cached = cache.get(ENGINE_ID)
        if (cached != null) return cached

        val appContext = context.applicationContext
        val ready = CompletableFuture<Unit>()
        synchronized(readyLock) {
            dartReadyFuture = ready
        }

        val engine = FlutterEngine(appContext)
        audioDecoderPlugin = AudioDecoderPlugin.register(appContext, engine)

        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CONTROL_CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "channelReady" -> {
                    synchronized(readyLock) {
                        dartReadyFuture.complete(Unit)
                    }
                    result.success(null)
                }
                "updateForegroundState" -> {
                    val running = call.argument<Boolean>("running") ?: false
                    val title = call.argument<String>("title").orEmpty()
                    val progress = (call.argument<Number>("progress"))?.toDouble() ?: 0.0
                    foregroundListener?.invoke(running, title, progress)
                    result.success(null)
                }
                "notifyJobUpdated" -> {
                    val jobId = call.argument<String>("jobId").orEmpty()
                    val status = call.argument<String>("status").orEmpty()
                    val cursor = (call.argument<Number>("cursor"))?.toInt() ?: 0
                    if (jobId.isNotEmpty()) {
                        jobUpdateListener?.invoke(jobId, status, cursor)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        controlChannel = channel

        cache.put(ENGINE_ID, engine)
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
        )
        return engine
    }

    /**
     * Callable from Binder worker threads. Ensures the shared FlutterEngine is
     * started on the main thread, waits for Dart to register its control
     * handler, then asks Dart to start (or reuse) the loopback API server.
     */
    @Suppress("UNCHECKED_CAST")
    fun ensureLocalServerStarted(
        context: Context,
        timeoutMs: Long = 20_000L,
    ): Map<String, Any?> {
        val appContext = context.applicationContext
        val deadlineNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)

        val engineReady = CompletableFuture<CompletableFuture<Unit>>()
        mainHandler.post {
            try {
                getOrCreateEngine(appContext)
                synchronized(readyLock) {
                    engineReady.complete(dartReadyFuture)
                }
            } catch (t: Throwable) {
                engineReady.completeExceptionally(t)
            }
        }

        val readyFuture = engineReady.get(remainingMs(deadlineNanos), TimeUnit.MILLISECONDS)
        readyFuture.get(remainingMs(deadlineNanos), TimeUnit.MILLISECONDS)

        val serverFuture = CompletableFuture<Map<String, Any?>>()
        mainHandler.post {
            val channel = controlChannel
            if (channel == null) {
                serverFuture.completeExceptionally(
                    IllegalStateException("Control channel unavailable"),
                )
                return@post
            }
            channel.invokeMethod(
                "ensureServerStarted",
                null,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        val map = result as? Map<String, Any?>
                        if (map == null) {
                            serverFuture.completeExceptionally(
                                IllegalStateException("Unexpected server start payload"),
                            )
                        } else {
                            serverFuture.complete(map)
                        }
                    }

                    override fun error(
                        errorCode: String,
                        errorMessage: String?,
                        errorDetails: Any?,
                    ) {
                        serverFuture.completeExceptionally(
                            IllegalStateException(errorMessage ?: errorCode),
                        )
                    }

                    override fun notImplemented() {
                        serverFuture.completeExceptionally(
                            IllegalStateException("ensureServerStarted not implemented"),
                        )
                    }
                },
            )
        }
        return serverFuture.get(remainingMs(deadlineNanos), TimeUnit.MILLISECONDS)
    }

    private fun remainingMs(deadlineNanos: Long): Long {
        val rem = TimeUnit.NANOSECONDS.toMillis(deadlineNanos - System.nanoTime())
        return if (rem > 0) rem else 1L
    }
}
