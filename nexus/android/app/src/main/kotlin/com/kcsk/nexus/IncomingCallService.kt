package com.kcsk.nexus

import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat

/**
 * スリープ／バックグラウンド時に高優先度 FCM を受け取って起動する着信サービス。
 *
 * - 画面点灯用 WakeLock（ACQUIRE_CAUSES_WAKEUP）でスリープ端末を物理的に点灯
 * - Android 12+ の CallStyle 通知 + setFullScreenIntent でロック画面上に着信画面を表示
 * - CallRingtonePlayer で端末の電話と同じ標準着信音・バイブを鳴動
 * - 45 秒タイムアウトまたは call.ended / 応答 / 拒否で即座に終了
 */
class IncomingCallService : Service() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val timeoutRunnable = Runnable { stopIncomingCall() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP_CALL -> {
                val targetCallId = intent.getStringExtra(EXTRA_CALL_ID)
                val currentCallId = CallPushState.activeRingingCallId
                if (targetCallId.isNullOrBlank() || currentCallId == null || targetCallId == currentCallId) {
                    stopIncomingCall()
                }
                return START_NOT_STICKY
            }
            ACTION_INCOMING_CALL -> {
                val callId = intent.getStringExtra(EXTRA_CALL_ID).orEmpty()
                val roomId = intent.getStringExtra(EXTRA_ROOM_ID).orEmpty()
                val kind = intent.getStringExtra(EXTRA_KIND).orEmpty().ifBlank { "audio" }
                val callerName = intent.getStringExtra(EXTRA_CALLER_NAME).orEmpty().ifBlank { "着信" }

                if (callId.isBlank() || roomId.isBlank()) {
                    stopSelf()
                    return START_NOT_STICKY
                }

                startIncomingCall(callId, roomId, kind, callerName)
                return START_NOT_STICKY
            }
            else -> {
                stopSelf()
                return START_NOT_STICKY
            }
        }
    }

    private fun startIncomingCall(
        callId: String,
        roomId: String,
        kind: String,
        callerName: String,
    ) {
        CallPushState.activeRingingCallId = callId
        ensureNotificationChannel(this)
        wakeScreen(this)

        val fullScreenIntent = buildFullScreenIntent(this, callId, roomId, kind, callerName)
        val notification = buildIncomingNotification(this, callId, roomId, kind, callerName, fullScreenIntent)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        CallRingtonePlayer.start(this)
        tryLaunchIncomingUiWhenLocked(this, fullScreenIntent)

        mainHandler.removeCallbacks(timeoutRunnable)
        mainHandler.postDelayed(timeoutRunnable, RING_TIMEOUT_MS)
    }

    private fun stopIncomingCall() {
        mainHandler.removeCallbacks(timeoutRunnable)
        releaseWakeLock()
        CallPushState.activeRingingCallId = null
        CallRingtonePlayer.stop()

        val closeIntent = Intent(ACTION_CLOSE_INCOMING_UI).setPackage(packageName)
        sendBroadcast(closeIntent)

        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        nm?.cancel(NOTIFICATION_ID)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopIncomingCall()
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(timeoutRunnable)
        releaseWakeLock()
        CallRingtonePlayer.stop()
        super.onDestroy()
    }

    companion object {
        private const val LEGACY_CHANNEL_ID = "nexus_incoming_calls"
        const val CHANNEL_ID = "nexus_incoming_calls_v2"
        const val NOTIFICATION_ID = 41001
        const val RING_TIMEOUT_MS = 45_000L

        const val ACTION_INCOMING_CALL = "com.kcsk.nexus.action.INCOMING_CALL"
        const val ACTION_STOP_CALL = "com.kcsk.nexus.action.STOP_CALL"
        const val ACTION_CLOSE_INCOMING_UI = "com.kcsk.nexus.action.CLOSE_INCOMING_UI"

        const val EXTRA_CALL_ID = "callId"
        const val EXTRA_ROOM_ID = "roomId"
        const val EXTRA_KIND = "kind"
        const val EXTRA_CALLER_NAME = "callerName"

        private const val REQ_FULL_SCREEN = 4101
        private const val REQ_ANSWER = 4102
        private const val REQ_DECLINE = 4103

        private val fallbackHandler = Handler(Looper.getMainLooper())
        private var fallbackTimeoutRunnable: Runnable? = null

        @Volatile
        private var screenWakeLock: PowerManager.WakeLock? = null

        fun ensureNotificationChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            // 旧サイレント設定チャンネルが残っていれば整理する
            try {
                nm.deleteNotificationChannel(LEGACY_CHANNEL_ID)
            } catch (_: Exception) {
            }
            if (nm.getNotificationChannel(CHANNEL_ID) != null) return
            val channel = NotificationChannel(
                CHANNEL_ID,
                "通話の着信",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "スリープ中・ロック中の音声通話およびビデオ通話の着信"
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                // 着信音自体は CallRingtonePlayer で端末の電話着信音を再生し、
                // 通知側はバイブ・ライトを有効にして FullScreenIntent 抑止を避ける
                setSound(null, null)
                enableVibration(true)
                enableLights(true)
                setBypassDnd(true)
            }
            nm.createNotificationChannel(channel)
        }

        fun buildFullScreenIntent(
            context: Context,
            callId: String,
            roomId: String,
            kind: String,
            callerName: String,
        ): Intent = Intent(context, IncomingCallActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            putExtra(EXTRA_CALL_ID, callId)
            putExtra(EXTRA_ROOM_ID, roomId)
            putExtra(EXTRA_KIND, kind)
            putExtra(EXTRA_CALLER_NAME, callerName)
        }

        fun buildIncomingNotification(
            context: Context,
            callId: String,
            roomId: String,
            kind: String,
            callerName: String,
            fullScreenIntent: Intent,
        ): Notification {
            val fullScreenPendingIntent = PendingIntent.getActivity(
                context,
                REQ_FULL_SCREEN,
                fullScreenIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            // Android 12+ の通知トランポリン規制を回避するため、
            // 「応答」ボタンは BroadcastReceiver 経由ではなく MainActivity を直接起動する
            val answerIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(MainActivity.EXTRA_CALL_ACTION, "accept")
                putExtra(EXTRA_CALL_ID, callId)
                putExtra(EXTRA_ROOM_ID, roomId)
                putExtra(EXTRA_KIND, kind)
                putExtra(EXTRA_CALLER_NAME, callerName)
            }
            val answerPendingIntent = PendingIntent.getActivity(
                context,
                REQ_ANSWER,
                answerIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val declineIntent = Intent(context, IncomingCallActionReceiver::class.java).apply {
                action = IncomingCallActionReceiver.ACTION_DECLINE
                putExtra(EXTRA_CALL_ID, callId)
                putExtra(EXTRA_ROOM_ID, roomId)
            }
            val declinePendingIntent = PendingIntent.getBroadcast(
                context,
                REQ_DECLINE,
                declineIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val caller = Person.Builder()
                .setName(callerName)
                .setImportant(true)
                .build()

            val isVideo = kind == "video"
            val callLabel = if (isVideo) "ビデオ通話の着信" else "音声通話の着信"

            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(callerName)
                .setContentText(callLabel)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setAutoCancel(false)
                .setTimeoutAfter(RING_TIMEOUT_MS)
                .setFullScreenIntent(fullScreenPendingIntent, true)
                .setStyle(
                    NotificationCompat.CallStyle.forIncomingCall(
                        caller,
                        declinePendingIntent,
                        answerPendingIntent,
                    ).setIsVideo(isVideo),
                )
                .build()
        }

        @Synchronized
        fun wakeScreen(context: Context) {
            try {
                releaseWakeLock()
                val pm = context.applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                    ?: return
                @Suppress("DEPRECATION")
                val lock = pm.newWakeLock(
                    PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                        PowerManager.ACQUIRE_CAUSES_WAKEUP or
                        PowerManager.ON_AFTER_RELEASE,
                    "nexus:incoming_call_screen",
                )
                lock.setReferenceCounted(false)
                lock.acquire(10_000L)
                screenWakeLock = lock
            } catch (_: Exception) {
            }
        }

        @Synchronized
        fun releaseWakeLock() {
            try {
                val lock = screenWakeLock
                if (lock != null && lock.isHeld) {
                    lock.release()
                }
            } catch (_: Exception) {
            }
            screenWakeLock = null
        }

        fun tryLaunchIncomingUiWhenLocked(context: Context, fullScreenIntent: Intent) {
            try {
                val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
                val km = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                val isScreenOff = pm != null && !pm.isInteractive
                val isLocked = km != null && km.isKeyguardLocked
                if (isScreenOff || isLocked) {
                    context.startActivity(fullScreenIntent)
                }
            } catch (_: Exception) {
            }
        }

        fun startIncoming(
            context: Context,
            callId: String,
            roomId: String,
            kind: String,
            callerName: String,
        ) {
            val intent = Intent(context, IncomingCallService::class.java).apply {
                action = ACTION_INCOMING_CALL
                putExtra(EXTRA_CALL_ID, callId)
                putExtra(EXTRA_ROOM_ID, roomId)
                putExtra(EXTRA_KIND, kind)
                putExtra(EXTRA_CALLER_NAME, callerName)
            }
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (_: Exception) {
                // OEM 制限や ForegroundServiceStartNotAllowedException 時も通知＋着信音で確実に知らせる
                showFallbackIncomingNotification(context, callId, roomId, kind, callerName)
            }
        }

        fun showFallbackIncomingNotification(
            context: Context,
            callId: String,
            roomId: String,
            kind: String,
            callerName: String,
        ) {
            val appCtx = context.applicationContext
            CallPushState.activeRingingCallId = callId
            ensureNotificationChannel(appCtx)
            wakeScreen(appCtx)

            val fullScreenIntent = buildFullScreenIntent(appCtx, callId, roomId, kind, callerName)
            val notification = buildIncomingNotification(appCtx, callId, roomId, kind, callerName, fullScreenIntent)
            val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.notify(NOTIFICATION_ID, notification)

            CallRingtonePlayer.start(appCtx)
            tryLaunchIncomingUiWhenLocked(appCtx, fullScreenIntent)

            fallbackTimeoutRunnable?.let { fallbackHandler.removeCallbacks(it) }
            val r = Runnable { stop(appCtx, callId) }
            fallbackTimeoutRunnable = r
            fallbackHandler.postDelayed(r, RING_TIMEOUT_MS)
        }

        fun stop(context: Context, callId: String? = null) {
            val currentCallId = CallPushState.activeRingingCallId
            if (callId != null && currentCallId != null && callId != currentCallId) {
                return
            }
            fallbackTimeoutRunnable?.let { fallbackHandler.removeCallbacks(it) }
            fallbackTimeoutRunnable = null
            releaseWakeLock()
            CallPushState.activeRingingCallId = null
            CallRingtonePlayer.stop()
            context.sendBroadcast(Intent(ACTION_CLOSE_INCOMING_UI).setPackage(context.packageName))
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(NOTIFICATION_ID)
            try {
                context.stopService(Intent(context, IncomingCallService::class.java))
            } catch (_: Exception) {
            }
        }
    }
}
