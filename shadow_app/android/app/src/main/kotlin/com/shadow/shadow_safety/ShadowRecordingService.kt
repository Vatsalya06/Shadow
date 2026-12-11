package com.shadow.shadow_safety

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Size
import android.view.Surface
import androidx.core.content.ContextCompat
import java.io.File

/// Real SOS recorder: Camera2 + MediaRecorder running in a foreground
/// service, independent of the Flutter activity/engine. Recording keeps
/// going when the user locks the phone, switches apps, talks to a guardian
/// on a call, or even closes the app — segment files are finalized on disk
/// (segment_N.mp4, rotated every segment) and Dart delivers them whenever
/// it next runs. The current segment is written to segment_N.tmp.mp4 and
/// renamed on rotation/stop so completed evidence is never half-written
/// under a .mp4 name.
class ShadowRecordingService : Service() {
    companion object {
        const val NOTIF_ID = 9103
        const val CHANNEL_ID = "shadow_recording"
        const val CHANNEL_NAME = "SHADOW SOS recording"
        const val CHANNEL_DESC = "Keeps the SOS camera and microphone active"
        const val ACTION_START = "com.shadow.shadow_safety.RECORD_START"
        const val ACTION_STOP = "com.shadow.shadow_safety.RECORD_STOP"
        const val EXTRA_DIR = "dir"
        const val EXTRA_FIRST_MS = "firstMs"
        const val EXTRA_SEGMENT_MS = "segmentMs"

        fun start(context: Context, dir: String, firstMs: Long, segmentMs: Long): Boolean {
            return try {
                val intent = Intent(context, ShadowRecordingService::class.java).apply {
                    action = ACTION_START
                    putExtra(EXTRA_DIR, dir)
                    putExtra(EXTRA_FIRST_MS, firstMs)
                    putExtra(EXTRA_SEGMENT_MS, segmentMs)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (_: Exception) {
                false
            }
        }

        fun stop(context: Context) {
            try {
                val intent = Intent(context, ShadowRecordingService::class.java).apply {
                    action = ACTION_STOP
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
                context.stopService(Intent(context, ShadowRecordingService::class.java))
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var cameraDevice: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var recorder: MediaRecorder? = null
    private var currentFile: File? = null
    private var segmentNumber = 1
    private var outputDir: File? = null
    private var firstSegmentMs = 5 * 60 * 1000L
    private var segmentMs = 5 * 60 * 1000L
    private var recording = false
    private var stopped = false

    private val rotateRunnable = Runnable {
        if (!stopped) {
            finalizeSegment()
            segmentNumber++
            beginSegment()
            scheduleRotation(segmentMs)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForegroundCompat()
        acquireWakeLock()
        when (intent?.action) {
            ACTION_STOP -> {
                stopped = true
                mainHandler.removeCallbacks(rotateRunnable)
                finalizeSegment()
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                if (recording) return START_STICKY
                if (ContextCompat.checkSelfPermission(this, android.Manifest.permission.CAMERA)
                    != PackageManager.PERMISSION_GRANTED
                ) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                intent?.let {
                    it.getStringExtra(EXTRA_DIR)?.let { path -> outputDir = File(path) }
                    firstSegmentMs = it.getLongExtra(EXTRA_FIRST_MS, firstSegmentMs).coerceAtLeast(1000L)
                    segmentMs = it.getLongExtra(EXTRA_SEGMENT_MS, segmentMs).coerceAtLeast(1000L)
                }
                segmentNumber = 1
                stopped = false
                cameraThread = HandlerThread("shadow-camera").apply { start() }
                cameraHandler = Handler(cameraThread!!.looper)
                beginSegment()
                scheduleRotation(firstSegmentMs)
                return START_STICKY
            }
        }
    }

    private fun scheduleRotation(delayMs: Long) {
        mainHandler.removeCallbacks(rotateRunnable)
        mainHandler.postDelayed(rotateRunnable, delayMs)
    }

    private fun segmentFile(n: Int, tmp: Boolean): File {
        val dir = outputDir ?: getExternalFilesDir(null)!!.resolve("sos_recordings")
        dir.mkdirs()
        return File(dir, "segment_$n${if (tmp) ".tmp" else ""}.mp4")
    }

    private fun beginSegment() {
        val tmp = segmentFile(segmentNumber, true)
        currentFile = tmp
        try {
            tmp.delete()
        } catch (_: Exception) {
        }
        startRecorderWithAudio(tmp, true)
    }

    private fun startRecorderWithAudio(file: File, withAudio: Boolean) {
        try {
            openCameraAndRecord(file, withAudio)
        } catch (_: Exception) {
            // During a phone call the mic is owned by telephony; retry muted.
            if (withAudio) {
                closeCamera()
                try {
                    openCameraAndRecord(file, false)
                } catch (_: Exception) {
                    recording = false
                }
            } else {
                recording = false
            }
        }
    }

    private fun createRecorder(file: File, withAudio: Boolean): MediaRecorder {
        @Suppress("DEPRECATION")
        val rec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(this)
        } else {
            MediaRecorder()
        }
        val cameraId = pickCameraId()
        val size = pickSize(cameraId)
        if (withAudio) {
            rec.setAudioSource(MediaRecorder.AudioSource.MIC)
        }
        rec.setVideoSource(MediaRecorder.VideoSource.SURFACE)
        rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
        rec.setOutputFile(file.absolutePath)
        rec.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
        if (withAudio) {
            rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            rec.setAudioEncodingBitRate(64000)
            rec.setAudioSamplingRate(16000)
        }
        rec.setVideoSize(size.width, size.height)
        rec.setVideoFrameRate(30)
        rec.setVideoEncodingBitRate(800_000)
        rec.prepare()
        return rec
    }

    private fun pickCameraId(): String {
        val manager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val ids = manager.cameraIdList
        for (id in ids) {
            val facing = manager.getCameraCharacteristics(id)
                .get(CameraCharacteristics.LENS_FACING)
            if (facing == CameraCharacteristics.LENS_FACING_FRONT) return id
        }
        return ids.firstOrNull() ?: throw IllegalStateException("No camera available")
    }

    private fun pickSize(cameraId: String): Size {
        val manager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val map = manager.getCameraCharacteristics(cameraId)
            .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val sizes = map?.getOutputSizes(SurfaceHolderCompat())
            ?: map?.getOutputSizes(android.view.SurfaceHolder::class.java)
            ?: return Size(640, 480)
        val candidates = sizes.filter { it.width <= 1280 && it.height <= 720 }
        if (candidates.isEmpty()) return sizes.first()
        // Prefer the largest supported size up to 720p for readable evidence
        // while staying well under the 50 MB cloud file limit at 800 kbps.
        return candidates.maxByOrNull { it.width * it.height } ?: Size(640, 480)
    }

    private fun SurfaceHolderCompat(): Class<*> = android.view.SurfaceHolder::class.java

    private fun openCameraAndRecord(file: File, withAudio: Boolean) {
        val manager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val cameraId = pickCameraId()
        val rec = createRecorder(file, withAudio)
        recorder = rec
        val surface = rec.surface
        manager.openCamera(cameraId, object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                cameraDevice = camera
                try {
                    val captureRequest = camera.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                        addTarget(surface)
                    }
                    @Suppress("DEPRECATION")
                    camera.createCaptureSession(
                        listOf(surface),
                        object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(sess: CameraCaptureSession) {
                                session = sess
                                try {
                                    sess.setRepeatingRequest(captureRequest.build(), null, cameraHandler)
                                    rec.start()
                                    recording = true
                                } catch (_: Exception) {
                                    if (withAudio) {
                                        releaseRecorder()
                                        startRecorderWithAudio(file, false)
                                    } else {
                                        recording = false
                                    }
                                }
                            }

                            override fun onConfigureFailed(sess: CameraCaptureSession) {
                                recording = false
                            }
                        },
                        cameraHandler,
                    )
                } catch (_: Exception) {
                    recording = false
                }
            }

            override fun onDisconnected(camera: CameraDevice) {
                camera.close()
                cameraDevice = null
            }

            override fun onError(camera: CameraDevice, error: Int) {
                camera.close()
                cameraDevice = null
                recording = false
            }
        }, cameraHandler)
    }

    private fun releaseRecorder() {
        try { session?.close() } catch (_: Exception) {}
        session = null
        try { recorder?.release() } catch (_: Exception) {}
        recorder = null
        try { cameraDevice?.close() } catch (_: Exception) {}
        cameraDevice = null
    }

    private fun closeCamera() = releaseRecorder()

    private fun finalizeSegment() {
        val tmp = currentFile ?: return
        try {
            if (recording) {
                try { recorder?.stop() } catch (_: Exception) {}
            }
        } finally {
            recording = false
            releaseRecorder()
            try {
                if (tmp.exists() && tmp.length() > 0) {
                    val done = File(tmp.parentFile, tmp.name.replace(".tmp.mp4", ".mp4"))
                    if (done.exists()) done.delete()
                    tmp.renameTo(done)
                }
            } catch (_: Exception) {
            }
            currentFile = null
        }
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(rotateRunnable)
        if (!stopped) {
            finalizeSegment()
        }
        try { cameraThread?.quitSafely() } catch (_: Exception) {}
        cameraThread = null
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    private fun startForegroundCompat() {
        val manager = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW,
        ).apply { description = CHANNEL_DESC }
        manager.createNotificationChannel(channel)

        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        val notification: Notification =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }.apply {
                setSmallIcon(R.mipmap.ic_launcher)
                setContentTitle("SHADOW SOS recording")
                setContentText("Recording audio and video evidence")
                setContentIntent(contentIntent)
                setOngoing(true)
            }.build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            startForeground(
                NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
            )
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    private fun acquireWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "SHADOW:recording",
            ).apply { acquire() }
        } catch (_: Exception) {
            wakeLock = null
        }
    }
}
