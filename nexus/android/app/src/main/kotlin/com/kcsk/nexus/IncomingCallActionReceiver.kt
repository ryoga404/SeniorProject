package com.kcsk.nexus

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * CallStyle 通知の「応答」「拒否」ボタンからのアクションを受け取るレシーバー。
 */
class IncomingCallActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val callId = intent.getStringExtra(IncomingCallService.EXTRA_CALL_ID).orEmpty()
        val roomId = intent.getStringExtra(IncomingCallService.EXTRA_ROOM_ID).orEmpty()
        val kind = intent.getStringExtra(IncomingCallService.EXTRA_KIND).orEmpty().ifBlank { "audio" }

        when (intent.action) {
            ACTION_ANSWER -> {
                IncomingCallService.stop(context, callId)
                val payload = mapOf(
                    "action" to "accept",
                    "callId" to callId,
                    "roomId" to roomId,
                    "kind" to kind,
                )
                CallPushState.setPendingAction(payload)
                val launch = Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP
                    putExtra(MainActivity.EXTRA_CALL_ACTION, "accept")
                    putExtra(IncomingCallService.EXTRA_CALL_ID, callId)
                    putExtra(IncomingCallService.EXTRA_ROOM_ID, roomId)
                    putExtra(IncomingCallService.EXTRA_KIND, kind)
                }
                context.startActivity(launch)
            }
            ACTION_DECLINE -> {
                IncomingCallService.stop(context, callId)
                CallPushState.sendDeclineHttpAsync(context, roomId)
            }
        }
    }

    companion object {
        const val ACTION_ANSWER = "com.kcsk.nexus.action.ANSWER_CALL"
        const val ACTION_DECLINE = "com.kcsk.nexus.action.DECLINE_CALL"
    }
}
