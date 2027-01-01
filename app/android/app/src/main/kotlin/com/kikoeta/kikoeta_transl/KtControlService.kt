package com.kikoeta.kikoeta_transl

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Binder
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.PowerManager
import android.os.RemoteCallbackList
import com.kikoeta.transl.ipc.IKikoetaTranslCallback
import com.kikoeta.transl.ipc.IKikoetaTranslControl
import java.security.MessageDigest

class KtControlService : Service() {

    companion object {
        const val ACTION_LOCAL_CONTROL = "kikoeta.chenflxs.transl.action.LOCAL_CONTROL"
        const val PROTOCOL_VERSION = 1
        private const val ALLOWED_CLIENT_PACKAGE = "kikoeta.chenflxs"
        private const val CHANNEL_ID = "kt_local_control"
        private const val NOTIFICATION_ID = 2370
        private const val WAKE_LOCK_TIMEOUT_MS = 2L * 60L * 60L * 1000L // 2 hours

        // Optional release signing certificate SHA-256 whitelist (uppercase hex, no colons).
        // Leave empty until the official Kikoeta release certificate fingerprint is pinned.
        private val TRUSTED_RELEASE_SHA256: Set<String> = emptySet()
    }

    private val callbacks = RemoteCallbackList<IKikoetaTranslCallback>()
    private var wakeLock: PowerManager.WakeLock? = null
    private var isForeground = false
    private var clientKeepAlive = false
    private var engineRunning = false
    private var currentTitle = "Kikoeta Transl"
    private var currentProgress = 0.0

    private val binder = object : IKikoetaTranslControl.Stub() {
        override fun handshake(clientInfo: Bundle?): Bundle {
            if (!verifyCaller(Binder.getCallingUid())) {
                return errorBundle("unauthorized", "Caller is not trusted")
            }
            val requestedVersion = clientInfo?.getInt("protocolVersion", PROTOCOL_VERSION)
                ?: PROTOCOL_VERSION
            if (requestedVersion != PROTOCOL_VERSION) {
                return errorBundle(
                    "version_mismatch",
                    "Unsupported protocol version: $requestedVersion",
                )
            }
            return buildSessionBundle()
        }

        override fun refreshSession(): Bundle {
            if (!verifyCaller(Binder.getCallingUid())) {
                return errorBundle("unauthorized", "Caller is not trusted")
            }
            return buildSessionBundle()
        }

        override fun registerCallback(callback: IKikoetaTranslCallback?) {
            if (callback == null || !verifyCaller(Binder.getCallingUid())) return
            callbacks.register(callback)
        }

        override fun unregisterCallback(callback: IKikoetaTranslCallback?) {
            if (callback == null || !verifyCaller(Binder.getCallingUid())) return
            callbacks.unregister(callback)
        }

        override fun setKeepAliveHint(active: Boolean, reason: String?) {
            if (!verifyCaller(Binder.getCallingUid())) return
            clientKeepAlive = active
            syncForegroundState()
        }
    }

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
        KtEngineHost.foregroundListener = { running, title, progress ->
            engineRunning = running
            if (title.isNotBlank()) currentTitle = title
            currentProgress = progress
            syncForegroundState()
        }
        KtEngineHost.jobUpdateListener = { jobId, status, cursor ->
            broadcastJobUpdated(jobId, status, cursor)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? {
        if (intent?.action != ACTION_LOCAL_CONTROL) return null
        return binder
    }

    override fun onUnbind(intent: Intent?): Boolean {
        clientKeepAlive = false
        syncForegroundState()
        return false
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15 (API 35) dataSync foreground service timeout guard.
        clientKeepAlive = false
        engineRunning = false
        releaseWakeLock()
        if (isForeground) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            isForeground = false
        }
        stopSelf(startId)
    }

    override fun onDestroy() {
        KtEngineHost.foregroundListener = null
        KtEngineHost.jobUpdateListener = null
        callbacks.kill()
        releaseWakeLock()
        if (isForeground) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            isForeground = false
        }
        super.onDestroy()
    }

    private fun buildSessionBundle(): Bundle {
        return try {
            val info = KtEngineHost.ensureLocalServerStarted(applicationContext)
            val endpoint = info["endpoint"] as? String ?: ""
            val token = info["token"] as? String ?: ""
            val capsRaw = info["capabilities"] as? List<*>
            val caps = ArrayList<String>()
            capsRaw?.forEach { if (it is String) caps.add(it) }
            if (endpoint.isEmpty() || token.isEmpty()) {
                return errorBundle("engine_error", "Local API server returned empty session")
            }
            Bundle().apply {
                putString("status", "ok")
                putInt("protocolVersion", PROTOCOL_VERSION)
                putString("endpoint", endpoint)
                putString("authScheme", "basic")
                putString("username", "local")
                putString("sessionToken", token)
                putStringArrayList("capabilities", caps)
            }
        } catch (t: Throwable) {
            errorBundle("engine_error", t.message ?: t.javaClass.simpleName)
        }
    }

    private fun errorBundle(status: String, message: String): Bundle = Bundle().apply {
        putString("status", status)
        putInt("protocolVersion", PROTOCOL_VERSION)
        putString("errorMessage", message)
    }

    private fun verifyCaller(uid: Int): Boolean {
        val packages = packageManager.getPackagesForUid(uid) ?: return false
        if (!packages.contains(ALLOWED_CLIENT_PACKAGE)) return false
        val isDebuggable = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (isDebuggable || TRUSTED_RELEASE_SHA256.isEmpty()) return true
        return hasTrustedSignature(ALLOWED_CLIENT_PACKAGE)
    }

    @Suppress("DEPRECATION")
    private fun hasTrustedSignature(pkg: String): Boolean {
        return try {
            val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val info = packageManager.getPackageInfo(
                    pkg,
                    PackageManager.GET_SIGNING_CERTIFICATES,
                )
                val signingInfo = info.signingInfo ?: return false
                if (signingInfo.hasMultipleSigners()) {
                    signingInfo.apkContentsSigners
                } else {
                    signingInfo.signingCertificateHistory
                }
            } else {
                packageManager.getPackageInfo(pkg, PackageManager.GET_SIGNATURES).signatures
            } ?: return false
            val md = MessageDigest.getInstance("SHA-256")
            signatures.any { sig ->
                val hex = md.digest(sig.toByteArray()).joinToString("") { "%02X".format(it) }
                TRUSTED_RELEASE_SHA256.contains(hex)
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun syncForegroundState() {
        val shouldStayForeground = clientKeepAlive || engineRunning
        if (shouldStayForeground) {
            val notification = buildNotification()
            if (!isForeground) {
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        startForeground(
                            NOTIFICATION_ID,
                            notification,
                            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                        )
                    } else {
                        startForeground(NOTIFICATION_ID, notification)
                    }
                    isForeground = true
                } catch (_: Exception) {
                    // Android 12+ may restrict FGS launch in edge states; keep running bound.
                }
            } else {
                val nm = getSystemService(NotificationManager::class.java)
                nm?.notify(NOTIFICATION_ID, notification)
            }
            acquireWakeLock()
        } else {
            releaseWakeLock()
            if (isForeground) {
                stopForeground(STOP_FOREGROUND_REMOVE)
                isForeground = false
            }
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Kikoeta Transl",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Background transcription and translation"
            setShowBadge(false)
        }
        nm.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val text = if (engineRunning) {
            val pct = (currentProgress.coerceIn(0.0, 1.0) * 100).toInt()
            "Processing ($pct%)"
        } else {
            "Connected to Kikoeta"
        }
        builder
            .setContentTitle(currentTitle)
            .setContentText(text)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
        if (engineRunning) {
            builder.setProgress(100, (currentProgress.coerceIn(0.0, 1.0) * 100).toInt(), false)
        }
        return builder.build()
    }

    private fun acquireWakeLock() {
        val existing = wakeLock
        if (existing != null && existing.isHeld) return
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        val wl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kikoeta_transl:local_ipc")
        wl.setReferenceCounted(false)
        wl.acquire(WAKE_LOCK_TIMEOUT_MS)
        wakeLock = wl
    }

    private fun releaseWakeLock() {
        val wl = wakeLock ?: return
        if (wl.isHeld) {
            try {
                wl.release()
            } catch (_: Exception) {}
        }
        wakeLock = null
    }

    private fun broadcastJobUpdated(jobId: String, status: String, cursor: Int) {
        val count = callbacks.beginBroadcast()
        try {
            for (i in 0 until count) {
                try {
                    callbacks.getBroadcastItem(i).onJobUpdated(jobId, status, cursor)
                } catch (_: Exception) {}
            }
        } finally {
            callbacks.finishBroadcast()
        }
    }
}
