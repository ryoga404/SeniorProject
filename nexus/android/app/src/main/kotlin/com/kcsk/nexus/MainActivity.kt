package com.kcsk.nexus

import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var proximityWakeLock: PowerManager.WakeLock? = null
    private var pushChannel: MethodChannel? = null
    private var showingWhenLockedForCall: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.getStringExtra(EXTRA_CALL_ACTION) == "accept") {
            applyShowWhenLockedForCall(true)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, PROXIMITY_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    setProximityScreenOffEnabled(enabled)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, RINGTONE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startRinging" -> {
                    CallRingtonePlayer.start(this)
                    result.success(null)
                }
                "stopRinging" -> {
                    CallRingtonePlayer.stop()
                    result.success(null)
                }
                "startRingback" -> {
                    CallRingtonePlayer.startRingback()
                    result.success(null)
                }
                "stopRingback" -> {
                    CallRingtonePlayer.stopRingback()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val channel = MethodChannel(messenger, PUSH_CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPushRegistration" -> handleGetPushRegistration(result)
                "consumePendingAction" -> result.success(CallPushState.consumePendingAction())
                "saveApiConfig" -> {
                    val baseUrl = call.argument<String>("baseUrl")
                    val authToken = call.argument<String>("authToken")
                    CallPushState.saveApiConfig(this, baseUrl, authToken)
                    result.success(null)
                }
                "setActiveCallRoom" -> {
                    val roomId = call.argument<String>("roomId")
                    val cleaned = roomId?.takeIf { it.isNotBlank() }
                    CallPushState.activeCallRoomId = cleaned
                    if (cleaned == null) {
                        finishLockScreenCallWindowIfNeeded()
                    }
                    result.success(null)
                }
                "reportCallConnected" -> {
                    CallRingtonePlayer.stop()
                    result.success(null)
                }
                "reportCallEnded" -> {
                    val callId = call.argument<String>("callId")
                    CallRingtonePlayer.stopRingback()
                    IncomingCallService.stop(this, callId)
                    if (CallPushState.activeCallRoomId == null && !showingWhenLockedForCall) {
                        applyShowWhenLockedForCall(false)
                    }
                    result.success(null)
                }
                "canUseFullScreenIntent" -> {
                    result.success(canUseFullScreenIntent())
                }
                "getSleepCallReadiness" -> {
                    result.success(getSleepCallReadiness())
                }
                "openFullScreenIntentSettings" -> {
                    openFullScreenIntentSettings()
                    result.success(null)
                }
                "openAppSettings" -> {
                    openAppSettings()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        pushChannel = channel
        activePushChannel = channel

        captureIntentAction(intent, notifyFlutter = false)
    }

    override fun onResume() {
        super.onResume()
        CallPushState.isAppInForeground = true
    }

    override fun onPause() {
        CallPushState.isAppInForeground = false
        super.onPause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureIntentAction(intent, notifyFlutter = true)
    }

    override fun onDestroy() {
        val activeRoom = CallPushState.activeCallRoomId
        if (!activeRoom.isNullOrBlank()) {
            CallPushState.activeCallRoomId = null
            CallPushState.sendLeaveHttpAsync(this, activeRoom)
        }
        CallRingtonePlayer.stopRingback()
        if (activePushChannel === pushChannel) {
            activePushChannel = null
        }
        releaseProximityWakeLock()
        super.onDestroy()
    }

    private fun captureIntentAction(intent: Intent?, notifyFlutter: Boolean) {
        val action = intent?.getStringExtra(EXTRA_CALL_ACTION) ?: return
        val callId = intent.getStringExtra(IncomingCallService.EXTRA_CALL_ID).orEmpty()
        val roomId = intent.getStringExtra(IncomingCallService.EXTRA_ROOM_ID).orEmpty()
        val kind = intent.getStringExtra(IncomingCallService.EXTRA_KIND).orEmpty().ifBlank { "audio" }
        val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        val fromLockScreen = intent.getBooleanExtra(EXTRA_FROM_LOCK_SCREEN, false) ||
            (km != null && km.isKeyguardLocked)
        intent.removeExtra(EXTRA_CALL_ACTION)
        intent.removeExtra(EXTRA_FROM_LOCK_SCREEN)
        if (roomId.isBlank()) return

        if (action == "accept") {
            IncomingCallService.stop(this, callId)
            applyShowWhenLockedForCall(true)
        }

        val payload = mapOf(
            "action" to action,
            "callId" to callId,
            "roomId" to roomId,
            "kind" to kind,
            "fromLockScreen" to if (fromLockScreen) "true" else "false",
        )
        // Flutter 側がまだ初期化前でも取りこぼさないよう常に pending にも保存しておく
        CallPushState.setPendingAction(payload)
        if (notifyFlutter && pushChannel != null) {
            mainHandler.post {
                pushChannel?.invokeMethod("onCallAction", payload)
            }
        }
    }

    private fun applyShowWhenLockedForCall(enabled: Boolean) {
        showingWhenLockedForCall = enabled
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(enabled)
            setTurnScreenOn(enabled)
        } else {
            @Suppress("DEPRECATION")
            if (enabled) {
                window.addFlags(
                    WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                        WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
                )
            } else {
                @Suppress("DEPRECATION")
                window.clearFlags(
                    WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                        WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
                )
            }
        }
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    private fun finishLockScreenCallWindowIfNeeded() {
        if (!showingWhenLockedForCall) return
        applyShowWhenLockedForCall(false)
        val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        // 通話終了時点でもまだ端末がロック中ならロック画面へ戻し、チャットの露出を防ぐ
        if (km != null && km.isKeyguardLocked) {
            moveTaskToBack(true)
        }
    }

    private fun handleGetPushRegistration(result: MethodChannel.Result) {
        if (FirebaseApp.getApps(this).isEmpty()) {
            val cached = CallPushState.getSavedFcmToken(this)
            result.success(cached?.let { buildRegistrationMap(it) })
            return
        }
        try {
            FirebaseMessaging.getInstance().token
                .addOnSuccessListener { token ->
                    if (!token.isNullOrBlank()) {
                        CallPushState.saveFcmToken(this, token)
                        result.success(buildRegistrationMap(token))
                    } else {
                        result.success(null)
                    }
                }
                .addOnFailureListener {
                    val cached = CallPushState.getSavedFcmToken(this)
                    result.success(cached?.let { buildRegistrationMap(it) })
                }
        } catch (_: Exception) {
            result.success(null)
        }
    }

    private fun canUseFullScreenIntent(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return true
        }
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        return nm?.canUseFullScreenIntent() ?: true
    }

    private fun getSleepCallReadiness(): Map<String, Boolean> {
        val notificationsEnabled = NotificationManagerCompat.from(this).areNotificationsEnabled()
        val fullScreenAllowed = canUseFullScreenIntent()
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val ignoringBattery = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pm?.isIgnoringBatteryOptimizations(packageName) ?: true
        } else {
            true
        }
        return mapOf(
            "notificationsEnabled" to notificationsEnabled,
            "fullScreenIntentAllowed" to fullScreenAllowed,
            "ignoringBatteryOptimizations" to ignoringBattery,
        )
    }

    private fun openAppSettings() {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:$packageName"),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }

    private fun openFullScreenIntentSettings() {
        val targetIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            Intent(
                Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                Uri.parse("package:$packageName"),
            )
        } else {
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName"),
            )
        }
        targetIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            startActivity(targetIntent)
        } catch (_: Exception) {
            val fallback = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(fallback)
        }
    }

    private fun setProximityScreenOffEnabled(enabled: Boolean) {
        if (enabled) {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
            if (!pm.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) {
                return
            }
            val lock = proximityWakeLock ?: pm.newWakeLock(
                PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK,
                "nexus:call_proximity",
            ).also {
                it.setReferenceCounted(false)
                proximityWakeLock = it
            }
            if (!lock.isHeld) {
                lock.acquire()
            }
        } else {
            releaseProximityWakeLock()
        }
    }

    private fun releaseProximityWakeLock() {
        val lock = proximityWakeLock ?: return
        if (lock.isHeld) {
            lock.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
        }
    }

    companion object {
        private const val PROXIMITY_CHANNEL = "nexus/call_proximity"
        private const val RINGTONE_CHANNEL = "nexus/call_ringtone"
        private const val PUSH_CHANNEL = "nexus/call_push"
        const val EXTRA_CALL_ACTION = "nexus_call_action"
        const val EXTRA_FROM_LOCK_SCREEN = "nexus_from_lock_screen"

        private val mainHandler = Handler(Looper.getMainLooper())

        @Volatile
        private var activePushChannel: MethodChannel? = null

        private fun buildRegistrationMap(token: String): Map<String, String> = mapOf(
            "token" to token,
            "platform" to "android",
            "tokenType" to "fcm",
            "environment" to "production",
            "appId" to "com.kcsk.nexus",
        )

        fun notifyTokenRefresh(token: String) {
            val ch = activePushChannel ?: return
            mainHandler.post {
                ch.invokeMethod("onPushTokenRefresh", buildRegistrationMap(token))
            }
        }

        fun notifyForegroundPushEvent(data: Map<String, String>) {
            val ch = activePushChannel ?: return
            mainHandler.post {
                ch.invokeMethod("onForegroundPush", data)
            }
        }
    }
}
