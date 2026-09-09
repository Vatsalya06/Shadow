package com.shadow.shadow_safety

import android.Manifest
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Bundle
import android.telephony.SmsManager
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private companion object {
        const val CHANNEL = "shadow/guardian_alert"
        const val DEVICE_CHANNEL = "shadow/device"
        const val REQ_SMS = 4001
        const val REQ_CALL = 4002
    }

    // Pending native operations while a runtime permission dialog is up.
    private var pendingSmsPhone: String? = null
    private var pendingSmsMessage: String? = null
    private var pendingSmsResult: MethodChannel.Result? = null

    private var pendingDialPhone: String? = null
    private var pendingDialResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keep the process + Dart monitoring alive while other apps are used.
        try {
            ShadowMonitorService.start(this)
        } catch (_: Exception) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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