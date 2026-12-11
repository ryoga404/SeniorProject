package com.kcsk.nexus

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * CallStyle 通知の「拒否」ボタンからのアクションをバックグラウンドで処理するレシーバー。
 * （「応答」は Android 12+ のトランポリン規制回避のため MainActivity を直接起動する）
 */
class IncomingCallActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_DECLINE) return
        val callId = intent.getStringExtra(IncomingCallService.EXTRA_CALL_ID).orEmpty()
        val roomId = intent.getStringExtra(IncomingCallService.EXTRA_ROOM_ID).orEmpty()
        IncomingCallService.stop(context, callId)
        CallPushState.sendDeclineHttpAsync(context, roomId)
    }

    companion object {
        const val ACTION_DECLINE = "com.kcsk.nexus.action.DECLINE_CALL"
    }
}
