package com.kcsk.nexus

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * FCM 高優先度データ通知を受け取り、スリープ／ロック中でも着信画面を起動するサービス。
 */
class NexusFirebaseMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        super.onNewToken(token)
        CallPushState.saveFcmToken(applicationContext, token)
        MainActivity.notifyTokenRefresh(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        super.onMessageReceived(message)
        val data = message.data
        if (data.isEmpty()) return

        when (data["type"]) {
            "call.incoming" -> {
                val callId = data["callId"].orEmpty()
                val roomId = data["roomId"].orEmpty()
                val kind = data["kind"].orEmpty().ifBlank { "audio" }
                val roomKind = data["roomKind"].orEmpty()
                val roomName = data["roomName"].orEmpty().trim()
                val startedByName = data["startedByName"].orEmpty().trim()
                val startedBy = data["startedBy"].orEmpty()
                val displayName = when {
                    roomKind == "group" && roomName.isNotEmpty() -> roomName
                    startedByName.isNotEmpty() -> startedByName
                    startedBy.isNotEmpty() -> startedBy
                    else -> "着信"
                }

                if (callId.isBlank() || roomId.isBlank()) return

                if (CallPushState.isAppInForeground) {
                    // フォアグラウンド時は Flutter 側の着信オーバーレイに任せる
                    MainActivity.notifyForegroundPushEvent(data)
                } else {
                    IncomingCallService.startIncoming(
                        context = applicationContext,
                        callId = callId,
                        roomId = roomId,
                        kind = kind,
                        callerName = displayName,
                    )
                }
            }
            "call.ended", "call.declined" -> {
                val callId = data["callId"]
                IncomingCallService.stop(applicationContext, callId)
                if (CallPushState.isAppInForeground) {
                    MainActivity.notifyForegroundPushEvent(data)
                }
            }
        }
    }
}
