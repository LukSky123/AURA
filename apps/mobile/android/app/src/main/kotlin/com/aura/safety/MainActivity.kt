package com.aura.safety

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.ContactsContract
import android.provider.Settings
import android.telephony.SmsManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

class MainActivity : FlutterActivity() {
    /**
     * One FlutterEngine per process, kept alive by AudioDetectionService.
     * Listening and inference run in Dart, so if the engine died with this
     * Activity (swiped away / closed by the system) detection would stop
     * while the "Protection active" notification stayed up.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        return cache.get(ENGINE_ID) ?: FlutterEngine(context.applicationContext).also { engine ->
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            cache.put(ENGINE_ID, engine)
        }
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyThreatWindowFlags(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        applyThreatWindowFlags(intent)
    }

    /** Lets the danger countdown appear over the lock screen, only for a threat alert. */
    private fun applyThreatWindowFlags(intent: Intent?) {
        val isThreat = intent?.getBooleanExtra(ThreatAlertNotifier.EXTRA_THREAT, false) == true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(isThreat)
            setTurnScreenOn(isThreat)
        }
    }

    private var detectionEventSink: EventChannel.EventSink? = null
    private var hardwareEventSink: EventChannel.EventSink? = null
    private val REQUEST_CODE_PICK_CONTACT = 1001

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Native controls channel (SMS, Contacts, Accessibility, Battery Optimizations, Background Service)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aura.safety/native_controls")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePendingContact" -> {
                        result.success(latePickedContact)
                        latePickedContact = null
                    }
                    "pickContact" -> {
                        if (pendingContactResult != null) {
                            result.error("ALREADY_PICKING", "Contact picker is already active", null)
                            return@setMethodCallHandler
                        }
                        pendingContactResult = result
                        try {
                            val intent = Intent(Intent.ACTION_PICK, ContactsContract.CommonDataKinds.Phone.CONTENT_URI)
                            startActivityForResult(intent, REQUEST_CODE_PICK_CONTACT)
                        } catch (e: Exception) {
                            pendingContactResult = null
                            result.error("PICK_FAILED", e.message, null)
                        }
                    }
                    "sendDirectSms" -> {
                        val phone = call.argument<String>("phoneNumber")
                        val message = call.argument<String>("message")
                        if (phone.isNullOrBlank() || message.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENTS", "Phone number and message must not be empty", null)
                            return@setMethodCallHandler
                        }
                        sendSmsAwaitingCarrier(phone, message) { ok, error ->
                            runOnUiThread {
                                if (ok) {
                                    result.success(true)
                                } else {
                                    result.error("SMS_FAILED", error ?: "Carrier did not accept the message", null)
                                }
                            }
                        }
                    }
                    "openSmsDraft" -> {
                        val phone = call.argument<String>("phoneNumber") ?: ""
                        val message = call.argument<String>("message") ?: ""
                        try {
                            val uri = if (phone.isNotEmpty()) {
                                Uri.parse("smsto:$phone")
                            } else {
                                Uri.parse("smsto:")
                            }
                            val intent = Intent(Intent.ACTION_SENDTO, uri).apply {
                                putExtra("sms_body", message)
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            }
                            applicationContext.startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            try {
                                val fallbackIntent = Intent(Intent.ACTION_VIEW).apply {
                                    data = Uri.parse("sms:$phone?body=${Uri.encode(message)}")
                                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                                }
                                applicationContext.startActivity(fallbackIntent)
                                result.success(true)
                            } catch (e2: Exception) {
                                result.error("OPEN_SMS_FAILED", e2.message, null)
                            }
                        }
                    }
                    "isAccessibilityEnabled" -> {
                        val expectedComponentName = ComponentName(this, AuraAccessibilityService::class.java).flattenToString()
                        val enabledServices = Settings.Secure.getString(contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: ""
                        val isEnabled = enabledServices.split(':').any {
                            it.equals(expectedComponentName, ignoreCase = true) ||
                            it.equals("${packageName}/.AuraAccessibilityService", ignoreCase = true)
                        }
                        result.success(isEnabled)
                    }
                    "openAccessibilitySettings" -> {
                        val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                            flags = Intent.FLAG_ACTIVITY_NEW_TASK
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    "isBatteryOptimizationIgnored" -> {
                        val powerManager = getSystemService(POWER_SERVICE) as PowerManager
                        val isIgnored = powerManager.isIgnoringBatteryOptimizations(packageName)
                        result.success(isIgnored)
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                            data = Uri.parse("package:$packageName")
                            flags = Intent.FLAG_ACTIVITY_NEW_TASK
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    "showThreatAlert" -> {
                        ThreatAlertNotifier.show(
                            applicationContext,
                            call.argument<String>("title") ?: "Danger heard",
                            call.argument<String>("body") ?: "Tap to tell AURA you're safe.",
                        )
                        result.success(true)
                    }
                    "clearThreatAlert" -> {
                        ThreatAlertNotifier.clear(applicationContext)
                        result.success(true)
                    }
                    "startForegroundService" -> {
                        ContextCompat.startForegroundService(this, Intent(this, AudioDetectionService::class.java))
                        result.success(true)
                    }
                    "stopForegroundService" -> {
                        stopService(Intent(this, AudioDetectionService::class.java))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        // Hardware volume key events stream channel
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aura.safety/hardware_events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    hardwareEventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    hardwareEventSink = null
                }
            })

        // Safety shortcut bus listener dispatching to Flutter UI thread
        SafetyShortcutBus.listener = { eventName ->
            runOnUiThread {
                hardwareEventSink?.success(eventName)
            }
        }

        // Backward compatibility for detection service
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aura.safety/detection")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        ContextCompat.startForegroundService(this, Intent(this, AudioDetectionService::class.java))
                        result.success(null)
                    }
                    "stop" -> {
                        stopService(Intent(this, AudioDetectionService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aura.safety/detection-events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    detectionEventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    detectionEventSink = null
                }
            })

        DetectionBus.listener = { prediction ->
            runOnUiThread {
                detectionEventSink?.success(mapOf("kind" to prediction.kind, "confidence" to prediction.confidence))
            }
        }
    }

    /**
     * Sends an SMS and reports success only after the carrier confirms every
     * part (SmsManager sent-status RESULT_OK). Fails on any error code or if
     * no confirmation arrives within [SMS_CONFIRM_TIMEOUT_MS].
     */
    private fun sendSmsAwaitingCarrier(
        phone: String,
        message: String,
        onDone: (Boolean, String?) -> Unit,
    ) {
        val appContext = applicationContext
        val smsManager: SmsManager = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                appContext.getSystemService(SmsManager::class.java)
            } else {
                @Suppress("DEPRECATION")
                SmsManager.getDefault()
            }
        } catch (e: Exception) {
            onDone(false, e.message)
            return
        }

        val parts = smsManager.divideMessage(message)
        val action = "com.aura.safety.SMS_SENT." + UUID.randomUUID()
        val handler = Handler(Looper.getMainLooper())
        var remaining = parts.size
        var finished = false
        lateinit var receiver: BroadcastReceiver
        lateinit var timeout: Runnable

        fun finish(ok: Boolean, error: String?) {
            if (finished) return
            finished = true
            handler.removeCallbacks(timeout)
            try { appContext.unregisterReceiver(receiver) } catch (_: Exception) {}
            onDone(ok, error)
        }

        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (resultCode != Activity.RESULT_OK) {
                    finish(false, "Carrier send failed (code $resultCode)")
                    return
                }
                remaining -= 1
                if (remaining <= 0) finish(true, null)
            }
        }
        timeout = Runnable { finish(false, "No carrier confirmation within ${SMS_CONFIRM_TIMEOUT_MS / 1000}s") }

        ContextCompat.registerReceiver(
            appContext, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        handler.postDelayed(timeout, SMS_CONFIRM_TIMEOUT_MS)

        try {
            val sentIntents = ArrayList<PendingIntent>()
            for (i in parts.indices) {
                val intent = Intent(action).setPackage(appContext.packageName)
                sentIntents.add(
                    PendingIntent.getBroadcast(
                        appContext, i, intent,
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT,
                    )
                )
            }
            if (parts.size > 1) {
                smsManager.sendMultipartTextMessage(phone, null, parts, sentIntents, null)
            } else {
                smsManager.sendTextMessage(phone, null, message, sentIntents[0], null)
            }
        } catch (e: Exception) {
            finish(false, e.message)
        }
    }

    companion object {
        private const val SMS_CONFIRM_TIMEOUT_MS = 30_000L
        private const val ENGINE_ID = "aura_main_engine"
        private var latePickedContact: Map<String, String>? = null
        // Static so a picker result still reaches Dart if Android recreates
        // this Activity (same process) while the picker is open.
        private var pendingContactResult: MethodChannel.Result? = null
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CODE_PICK_CONTACT) return
        val result = pendingContactResult
        pendingContactResult = null

        var picked: Map<String, String>? = null
        var error: String? = null
        if (resultCode == Activity.RESULT_OK && data?.data != null) {
            val projection = arrayOf(
                ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                ContactsContract.CommonDataKinds.Phone.NUMBER
            )
            try {
                contentResolver.query(data.data!!, projection, null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameIndex = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
                        val numberIndex = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.NUMBER)
                        picked = mapOf(
                            "name" to (if (nameIndex >= 0) cursor.getString(nameIndex) ?: "" else ""),
                            "phone" to (if (numberIndex >= 0) cursor.getString(numberIndex) ?: "" else ""),
                        )
                    }
                }
            } catch (e: Exception) {
                error = e.message
            }
        }

        if (result != null) {
            when {
                picked != null -> result.success(picked)
                error != null -> result.error("QUERY_FAILED", error, null)
                else -> result.success(null)
            }
        } else if (picked != null) {
            // Android restarted AURA while the picker was open: keep the
            // contact until the setup screen asks for it.
            latePickedContact = picked
        }
    }
}

data class DetectionPrediction(val kind: String, val confidence: Double)

object DetectionBus {
    var listener: ((DetectionPrediction) -> Unit)? = null

    fun emit(kind: String, confidence: Double) {
        listener?.invoke(DetectionPrediction(kind, confidence))
    }
}

