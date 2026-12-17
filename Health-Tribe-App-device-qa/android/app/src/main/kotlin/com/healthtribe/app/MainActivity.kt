package com.healthtribe.app

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.ContactsContract
import android.util.Base64
import androidx.core.content.ContextCompat
import com.google.android.gms.auth.api.phone.SmsRetriever
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Status
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest

class MainActivity : FlutterFragmentActivity() {
    private var otpChannel: MethodChannel? = null
    private var smsReceiver: BroadcastReceiver? = null
    private var pendingOtp: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Allow screenshots and app-switcher snapshot previews on Android
        // window.setFlags(
        //     WindowManager.LayoutParams.FLAG_SECURE,
        //     WindowManager.LayoutParams.FLAG_SECURE
        // )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CONTACTS_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getContacts" -> result.success(readContacts())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_FEEDBACK_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "vibrate" -> {
                    val durationMs = call.argument<Int>("durationMs") ?: 60
                    val amplitude = call.argument<Int>("amplitude") ?: 255
                    result.success(vibrateDevice(durationMs, amplitude))
                }
                else -> result.notImplemented()
            }
        }

        otpChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            OTP_CHANNEL
        )
        otpChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startSmsRetriever" -> {
                    startSmsRetriever()
                    result.success(true)
                }
                "stopSmsRetriever" -> {
                    stopSmsRetriever()
                    pendingOtp = null
                    result.success(true)
                }
                "getPendingOtp" -> {
                    val otp = pendingOtp
                    pendingOtp = null
                    result.success(otp)
                }
                "getAppSignatureHash" -> result.success(getAppSignatureHash())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CONNECTIVITY_CHECK_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasConnection" -> result.success(hasNetworkConnection())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BATTERY_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getBatteryLevel" -> {
                    val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                    val level = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
                    result.success(if (level in 0..100) level else null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CONNECTIVITY_EVENT_CHANNEL
        ).setStreamHandler(object : EventChannel.StreamHandler {
            private var callback: ConnectivityManager.NetworkCallback? = null
            private val mainHandler = Handler(Looper.getMainLooper())

            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                if (events == null) return
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                if (cm == null) {
                    events.success(false)
                    return
                }
                val networkCallback = object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(network: Network) {
                        mainHandler.post { events.success(hasNetworkConnection()) }
                    }

                    override fun onLost(network: Network) {
                        mainHandler.post { events.success(hasNetworkConnection()) }
                    }

                    override fun onCapabilitiesChanged(
                        network: Network,
                        networkCapabilities: NetworkCapabilities
                    ) {
                        mainHandler.post { events.success(hasNetworkConnection()) }
                    }
                }
                callback = networkCallback
                try {
                    cm.registerDefaultNetworkCallback(networkCallback)
                } catch (_: Exception) {
                    events.success(hasNetworkConnection())
                }
            }

            override fun onCancel(arguments: Any?) {
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                callback?.let {
                    try {
                        cm?.unregisterNetworkCallback(it)
                    } catch (_: Exception) {}
                }
                callback = null
            }
        })
    }

    private fun hasNetworkConnection(): Boolean {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
        val network = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(network) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    private fun vibrateDevice(durationMs: Int, amplitude: Int): Boolean {
        return try {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                manager.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }

            if (!vibrator.hasVibrator()) {
                return false
            }

            val safeDurationMs = durationMs.coerceIn(40, 500).toLong()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val safeAmplitude = amplitude.coerceIn(1, 255)
                vibrator.vibrate(VibrationEffect.createOneShot(safeDurationMs, safeAmplitude))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(safeDurationMs)
            }

            true
        } catch (_: Exception) {
            false
        }
    }

    override fun onDestroy() {
        stopSmsRetriever()
        pendingOtp = null
        otpChannel = null
        super.onDestroy()
    }

    private fun startSmsRetriever() {
        stopSmsRetriever()

        smsReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (SmsRetriever.SMS_RETRIEVED_ACTION != intent?.action) return

                val extras = intent.extras ?: return
                val status = extras.get(SmsRetriever.EXTRA_STATUS) as? Status ?: return
                when (status.statusCode) {
                    CommonStatusCodes.SUCCESS -> {
                        val message = extras.getString(SmsRetriever.EXTRA_SMS_MESSAGE).orEmpty()
                        val otp = Regex("""\b\d{6}\b""").find(message)?.value.orEmpty()
                        if (otp.isNotEmpty()) {
                            pendingOtp = otp
                            otpChannel?.invokeMethod("onOtp", otp)
                        }
                    }
                    CommonStatusCodes.TIMEOUT -> {
                        // Clean up receiver gracefully on timeout
                    }
                }
                stopSmsRetriever()
            }
        }

        val filter = IntentFilter(SmsRetriever.SMS_RETRIEVED_ACTION)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(smsReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(smsReceiver, filter)
        }

        SmsRetriever.getClient(this).startSmsRetriever()
            .addOnFailureListener {
                stopSmsRetriever()
            }
    }

    private fun stopSmsRetriever() {
        val receiver = smsReceiver ?: return
        try {
            unregisterReceiver(receiver)
        } catch (_: IllegalArgumentException) {
            // Receiver was already unregistered.
        } finally {
            smsReceiver = null
        }
    }

    private fun getAppSignatureHash(): String {
        return try {
            val appPackageName = applicationContext.packageName
            val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager.getPackageInfo(
                    appPackageName,
                    PackageManager.GET_SIGNING_CERTIFICATES
                ).signingInfo?.apkContentsSigners
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(
                    appPackageName,
                    PackageManager.GET_SIGNATURES
                ).signatures
            }

            val signature = signatures?.firstOrNull() ?: return ""
            val input = "$appPackageName ${signature.toCharsString()}"
            val messageDigest = MessageDigest.getInstance("SHA-256")
            messageDigest.update(input.toByteArray(java.nio.charset.StandardCharsets.UTF_8))
            var hashSignature = messageDigest.digest()
            // Canonical Google SMS Retriever specification requires 9 bytes truncated before Base64 encoding
            hashSignature = hashSignature.copyOfRange(0, 9)
            val base64Hash = Base64.encodeToString(hashSignature, Base64.NO_PADDING or Base64.NO_WRAP)
            base64Hash.substring(0, 11)
        } catch (_: Exception) {
            ""
        }
    }

    private fun readContacts(): List<Map<String, Any>> {
        val permissionStatus = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_CONTACTS
        )
        if (permissionStatus != PackageManager.PERMISSION_GRANTED) {
            return emptyList()
        }

        val contactsById = linkedMapOf<Long, ContactEntry>()
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER
        )

        contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            projection,
            null,
            null,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " ASC"
        )?.use { cursor ->
            val idIndex = cursor.getColumnIndex(
                ContactsContract.CommonDataKinds.Phone.CONTACT_ID
            )
            val nameIndex = cursor.getColumnIndex(
                ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME
            )
            val numberIndex = cursor.getColumnIndex(
                ContactsContract.CommonDataKinds.Phone.NUMBER
            )

            while (cursor.moveToNext()) {
                val contactId = if (idIndex >= 0) cursor.getLong(idIndex) else continue
                val contactName = if (nameIndex >= 0) {
                    cursor.getString(nameIndex)?.trim().orEmpty()
                } else {
                    ""
                }
                val phoneNumber = if (numberIndex >= 0) {
                    cursor.getString(numberIndex)?.trim().orEmpty()
                } else {
                    ""
                }
                if (phoneNumber.isEmpty()) continue

                val contact = contactsById.getOrPut(contactId) {
                    ContactEntry(
                        displayName = contactName.ifEmpty { "Unknown Contact" }
                    )
                }
                contact.phones.add(phoneNumber)
            }
        }

        return contactsById.values.map { contact ->
            mapOf(
                "displayName" to contact.displayName,
                "phones" to contact.phones.toList()
            )
        }
    }

    private data class ContactEntry(
        val displayName: String,
        val phones: LinkedHashSet<String> = linkedSetOf()
    )

    companion object {
        private const val CONTACTS_CHANNEL = "health_tribe_app/device_contacts"
        private const val DEVICE_FEEDBACK_CHANNEL = "health_tribe_app/device_feedback"
        private const val OTP_CHANNEL = "health_tribe_app/otp_autofill"
        private const val CONNECTIVITY_EVENT_CHANNEL = "com.healthtribe.app/connectivity"
        private const val CONNECTIVITY_CHECK_CHANNEL = "com.healthtribe.app/connectivity_check"
        private const val BATTERY_CHANNEL = "com.healthtribe.app/battery"
    }
}
