package com.shadow.shadow_safety

import android.Manifest
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.telephony.SmsManager
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import androidx.core.content.ContextCompat
import java.util.concurrent.Executors
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    private companion object {
        const val CHANNEL = "shadow/guardian_alert"
        const val DEVICE_CHANNEL = "shadow/device"
        const val SERVICE_CHANNEL = "shadow/service"
        const val MEDIA_CHANNEL = "shadow/media"
        const val SHADOW_MEDIA_FOLDER = "SHADOW"
        const val REQ_SMS = 4001
        const val REQ_CALL = 4002
    }

    // Pending native operations while a runtime permission dialog is up.
    private var pendingSmsPhone: String? = null
    private var pendingSmsMessage: String? = null
    private var pendingSmsResult: MethodChannel.Result? = null

    private var pendingDialPhone: String? = null
    private var pendingDialResult: MethodChannel.Result? = null

    private var flutterEngineRef: FlutterEngine? = null
    private var telephonyCallback: TelephonyCallback? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keep the process + Dart monitoring alive while other apps are used.
        startMonitorServiceIfPermitted()
        registerCallStateCallback()
    }

    /// Notifies Dart when a guardian call ends (either side hangs up) so SOS
    /// recording can re-assert itself (e.g. audio path freed after the call).
    private fun registerCallStateCallback() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        try {
            val manager = getSystemService(TelephonyManager::class.java) ?: return
            telephonyCallback = object : TelephonyCallback(), TelephonyCallback.CallStateListener {
                override fun onCallStateChanged(state: Int) {
                    val method = when (state) {
                        TelephonyManager.CALL_STATE_IDLE -> "onCallEnded"
                        TelephonyManager.CALL_STATE_OFFHOOK -> "onCallStarted"
                        else -> return
                    }
                    try {
                        MethodChannel(
                            flutterEngineRef?.dartExecutor?.binaryMessenger ?: return,
                            SERVICE_CHANNEL,
                        ).invokeMethod(method, null)
                    } catch (_: Exception) {
                    }
                }
            }
            manager.registerTelephonyCallback(
                Executors.newSingleThreadExecutor(),
                telephonyCallback!!,
            )
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && telephonyCallback != null) {
                val manager = getSystemService(TelephonyManager::class.java)
                manager?.unregisterTelephonyCallback(telephonyCallback!!)
            }
        } catch (_: Exception) {
        }
        telephonyCallback = null
        super.onDestroy()
    }

    private fun startMonitorServiceIfPermitted() {
        // On Android 10+ (API 29+), a foreground service with
        // FOREGROUND_SERVICE_TYPE_LOCATION requires location permissions to
        // already be granted at runtime (strictly enforced on API 36+).
        val hasFine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        val hasCoarse = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        if (hasFine || hasCoarse) {
            try {
                ShadowMonitorService.start(this)
            } catch (_: Exception) {}
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngineRef = flutterEngine
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sendSms" -> {
                        val phone = call.argument<String>("phone") ?: ""
                        val message = call.argument<String>("message") ?: ""
                        requestSmsAndSend(phone, message, result)
                    }
                    "sendVideo" -> {
                        val phone = call.argument<String>("phone") ?: ""
                        val path = call.argument<String>("path") ?: ""
                        sendVideo(phone, path, result)
                    }
                    "dial" -> {
                        val phone = call.argument<String>("phone") ?: ""
                        requestCallAndDial(phone, result)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getBatteryLevel" -> {
                    val pct =
                        try {
                            // Sticky battery intent respects `dumpsys battery
                            // set level` and matches real capacity otherwise.
                            val sticky = registerReceiver(
                                null,
                                android.content.IntentFilter(
                                    Intent.ACTION_BATTERY_CHANGED,
                                ),
                            )
                            val level = sticky?.getIntExtra(
                                BatteryManager.EXTRA_LEVEL,
                                -1,
                            ) ?: -1
                            val scale = sticky?.getIntExtra(
                                BatteryManager.EXTRA_SCALE,
                                100,
                            ) ?: 100
                            if (level < 0 || scale <= 0) -1
                            else (level * 100L / scale).toInt()
                        } catch (_: Exception) {
                            -1
                        }
                    result.success(pct)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SERVICE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startMonitorService" -> {
                    startMonitorServiceIfPermitted()
                    result.success(true)
                }
                "startRecordingService" -> {
                    try {
                        val dir = call.argument<String>("dir")
                            ?: getExternalFilesDir(null)?.resolve("sos_recordings")?.absolutePath
                            ?: filesDir.resolve("sos_recordings").absolutePath
                        val firstMs = (call.argument<Number>("firstMs")?.toLong())
                            ?: (5 * 60 * 1000L)
                        val segmentMs = (call.argument<Number>("segmentMs")?.toLong())
                            ?: (5 * 60 * 1000L)
                        result.success(
                            ShadowRecordingService.start(this, dir, firstMs, segmentMs)
                        )
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "stopRecordingService" -> {
                    try {
                        ShadowRecordingService.stop(this)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "startVoiceService" -> {
                    try {
                        ShadowVoiceService.start(this)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "stopVoiceService" -> {
                    try {
                        ShadowVoiceService.stop(this)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveToGallery" -> {
                    val path = call.argument<String>("path") ?: ""
                    val displayName = call.argument<String>("displayName") ?: ""
                    val mimeType = call.argument<String>("mimeType") ?: ""
                    result.success(saveToGallery(path, displayName, mimeType))
                }
                "deleteFromGallery" -> {
                    val uri = call.argument<String>("uri") ?: ""
                    result.success(deleteFromGallery(uri))
                }
                else -> result.notImplemented()
            }
        }
    }

    /// Copies a finished SOS segment into the public MediaStore so it is
    /// visible in the device gallery under Movies/SHADOW (or Music/SHADOW for
    /// audio-only fallback). Returns the content:// URI or null on failure.
    private fun saveToGallery(path: String, displayName: String, mimeType: String): String? {
        return try {
            val source = File(path)
            if (!source.exists()) return null

            val isAudio = mimeType.startsWith("audio/")
            val collection = if (isAudio) {
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            }
            val relativePath =
                if (isAudio) "${Environment.DIRECTORY_MUSIC}/$SHADOW_MEDIA_FOLDER"
                else "${Environment.DIRECTORY_MOVIES}/$SHADOW_MEDIA_FOLDER"
            val resolvedName = displayName.ifBlank { source.name }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, resolvedName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val uri = contentResolver.insert(collection, values) ?: return null
                contentResolver.openOutputStream(uri)?.use { output ->
                    source.inputStream().use { input -> input.copyTo(output) }
                } ?: return null
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                uri.toString()
            } else {
                @Suppress("DEPRECATION")
                val folder = File(
                    Environment.getExternalStoragePublicDirectory(
                        if (isAudio) Environment.DIRECTORY_MUSIC
                        else Environment.DIRECTORY_MOVIES,
                    ),
                    SHADOW_MEDIA_FOLDER,
                )
                if (!folder.exists() && !folder.mkdirs()) return null
                val target = File(folder, resolvedName)
                source.copyTo(target, overwrite = true)
                MediaScannerConnection.scanFile(
                    this,
                    arrayOf(target.absolutePath),
                    arrayOf(mimeType),
                    null,
                )
                Uri.fromFile(target).toString()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun deleteFromGallery(uriString: String): Boolean {
        return try {
            if (uriString.isBlank()) return false
            contentResolver.delete(Uri.parse(uriString), null, null) > 0
        } catch (_: Exception) {
            false
        }
    }

    private fun requestSmsAndSend(phone: String, message: String, result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.SEND_SMS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            pendingSmsPhone = phone
            pendingSmsMessage = message
            pendingSmsResult = result
            requestPermissions(arrayOf(Manifest.permission.SEND_SMS), REQ_SMS)
            return
        }
        doSendSms(phone, message, result)
    }

    private fun doSendSms(phone: String, message: String, result: MethodChannel.Result) {
        try {
            val manager = SmsManager.getDefault()
            val parts = manager.divideMessage(message)
            if (parts.size > 1) {
                manager.sendMultipartTextMessage(phone, null, parts, null, null)
            } else {
                manager.sendTextMessage(phone, null, message, null, null)
            }
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun requestCallAndDial(phone: String, result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CALL_PHONE)
            != PackageManager.PERMISSION_GRANTED
        ) {
            pendingDialPhone = phone
            pendingDialResult = result
            requestPermissions(arrayOf(Manifest.permission.CALL_PHONE), REQ_CALL)
            return
        }
        launchCall(phone, result, forceCall = true)
    }

    /// Sends a saved SOS recording to a phone number as an MMS-style
    /// multimedia message. SAF components need a content:// URI, so the
    /// internal recording file is exposed through the app's FileProvider.
    /// Returns true when the MMS transaction was accepted by the telephony
    /// stack (actual delivery depends on carrier MMS/APN configuration and
    /// carrier size limits).
    private fun sendVideo(phone: String, path: String, result: MethodChannel.Result) {
        try {
            val file = File(path)
            if (!file.exists()) {
                result.success(false)
                return
            }
            val uri: Uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file,
            )
            val sentIntent = PendingIntent.getBroadcast(
                this,
                0,
                Intent("SHADOW_MMS_SENT").setPackage(packageName),
                PendingIntent.FLAG_IMMUTABLE,
            )
            SmsManager.getDefault()
                .sendMultimediaMessage(
                    this,
                    uri,
                    null,
                    null,
                    sentIntent,
                )
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun launchCall(phone: String, result: MethodChannel.Result, forceCall: Boolean) {
        try {
            val action = if (forceCall) Intent.ACTION_CALL else Intent.ACTION_DIAL
            val intent = Intent(action, Uri.parse("tel:$phone"))
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            if (forceCall) {
                // No activity can place the call — fall back to the dialer.
                launchCall(phone, result, forceCall = false)
            } else {
                result.success(false)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        when (requestCode) {
            REQ_SMS -> {
                val phone = pendingSmsPhone
                val message = pendingSmsMessage
                val result = pendingSmsResult
                pendingSmsPhone = null
                pendingSmsMessage = null
                pendingSmsResult = null
                if (granted && phone != null && message != null && result != null) {
                    doSendSms(phone, message, result)
                } else {
                    result?.success(false)
                }
            }
            REQ_CALL -> {
                val phone = pendingDialPhone
                val result = pendingDialResult
                pendingDialPhone = null
                pendingDialResult = null
                if (phone != null && result != null) {
                    // Refused full call: at least open the dialer pre-filled.
                    launchCall(phone, result, forceCall = granted)
                }
            }
        }
    }
}