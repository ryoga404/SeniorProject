package com.kcsk.nexus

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
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat

/**
 * スリープ／バックグラウンド時に高優先度 FCM を受け取って起動する着信サービス。
 *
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
        ensureNotificationChannel()

        val fullScreenIntent = Intent(this, IncomingCallActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_CALL_ID, callId)
            putExtra(EXTRA_ROOM_ID, roomId)
            putExtra(EXTRA_KIND, kind)
            putExtra(EXTRA_CALLER_NAME, callerName)
        }
        val fullScreenPendingIntent = PendingIntent.getActivity(
            this,
            REQ_FULL_SCREEN,
            fullScreenIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val answerIntent = Intent(this, IncomingCallActionReceiver::class.java).apply {
            action = IncomingCallActionReceiver.ACTION_ANSWER
            putExtra(EXTRA_CALL_ID, callId)
            putExtra(EXTRA_ROOM_ID, roomId)
            putExtra(EXTRA_KIND, kind)
            putExtra(EXTRA_CALLER_NAME, callerName)
        }
        val answerPendingIntent = PendingIntent.getBroadcast(
            this,
            REQ_ANSWER,
            answerIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val declineIntent = Intent(this, IncomingCallActionReceiver::class.java).apply {
            action = IncomingCallActionReceiver.ACTION_DECLINE
            putExtra(EXTRA_CALL_ID, callId)
            putExtra(EXTRA_ROOM_ID, roomId)
        }
        val declinePendingIntent = PendingIntent.getBroadcast(
            this,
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

        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(callerName)
            .setContentText(callLabel)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setSilent(true)
            .setFullScreenIntent(fullScreenPendingIntent, true)
            .setStyle(
                NotificationCompat.CallStyle.forIncomingCall(
                    caller,
                    declinePendingIntent,
                    answerPendingIntent,
                ).setIsVideo(isVideo),
            )
            .build()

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

        mainHandler.removeCallbacks(timeoutRunnable)
        mainHandler.postDelayed(timeoutRunnable, RING_TIMEOUT_MS)
    }

    private fun stopIncomingCall() {
        mainHandler.removeCallbacks(timeoutRunnable)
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
        CallRingtonePlayer.stop()
        super.onDestroy()
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "通話の着信",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "スリープ中・ロック中の音声通話およびビデオ通話の着信"
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            // 着信音とバイブは CallRingtonePlayer が端末の電話着信音で一元制御する
            setSound(null, null)
            enableVibration(false)
            setBypassDnd(true)
        }
        nm.createNotificationChannel(channel)
    }

    companion object {
        const val CHANNEL_ID = "nexus_incoming_calls"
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
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context, callId: String? = null) {
            val currentCallId = CallPushState.activeRingingCallId
            if (callId != null && currentCallId != null && callId != currentCallId) {
                return
            }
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
