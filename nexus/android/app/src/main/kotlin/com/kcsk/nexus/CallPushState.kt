package com.kcsk.nexus

import android.content.Context
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlin.concurrent.thread

/**
 * ネイティブ着信サービス・着信画面・MainActivity 間で共有する状態と設定。
 */
object CallPushState {
    private const val PREFS_NAME = "nexus_call_push_prefs"
    private const val KEY_API_BASE_URL = "api_base_url"
    private const val KEY_AUTH_TOKEN = "auth_token"
    private const val KEY_FCM_TOKEN = "fcm_token"

    @Volatile
    var isAppInForeground: Boolean = false

    @Volatile
    var activeRingingCallId: String? = null

    @Volatile
    var activeCallRoomId: String? = null

    @Volatile
    private var pendingAction: Map<String, String>? = null

    fun setPendingAction(action: Map<String, String>) {
        pendingAction = action
    }

    @Synchronized
    fun consumePendingAction(): Map<String, String>? {
        val current = pendingAction
        pendingAction = null
        return current
    }

    fun saveApiConfig(context: Context, baseUrl: String?, authToken: String?) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().apply {
            if (!baseUrl.isNullOrBlank()) {
                putString(KEY_API_BASE_URL, baseUrl.trimEnd('/'))
            }
            if (authToken.isNullOrBlank()) {
                remove(KEY_AUTH_TOKEN)
            } else {
                putString(KEY_AUTH_TOKEN, authToken)
            }
        }.apply()
    }

    fun saveFcmToken(context: Context, token: String) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY_FCM_TOKEN, token).apply()
    }

    fun getSavedFcmToken(context: Context): String? {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString(KEY_FCM_TOKEN, null)
    }

    /**
     * ロック画面や通知から「拒否」を押したときに、Flutter Engine を起動せず
     * バックグラウンドスレッドでサーバーへ着信拒否 API を送る。
     */
    fun sendDeclineHttpAsync(context: Context, roomId: String) {
        sendRoomCallActionHttpAsync(context, roomId, "decline", "nexus-call-decline")
    }

    /**
     * 通話中にアプリをスワイプ終了されたとき、バックグラウンドスレッドで
     * サーバーへ通話退出 API（/call/leave）を送って相手画面の滞留を防ぐ。
     */
    fun sendLeaveHttpAsync(context: Context, roomId: String) {
        sendRoomCallActionHttpAsync(context, roomId, "leave", "nexus-call-leave")
    }

    private fun sendRoomCallActionHttpAsync(
        context: Context,
        roomId: String,
        action: String,
        threadName: String,
    ) {
        if (roomId.isBlank()) return
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val baseUrl = prefs.getString(KEY_API_BASE_URL, null)?.trimEnd('/') ?: return
        val token = prefs.getString(KEY_AUTH_TOKEN, null) ?: return

        thread(name = threadName, isDaemon = false) {
            var conn: HttpURLConnection? = null
            try {
                val encodedRoom = URLEncoder.encode(roomId, "UTF-8").replace("+", "%20")
                val url = URL("$baseUrl/chat/rooms/$encodedRoom/call/$action")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 8_000
                    readTimeout = 8_000
                    doOutput = true
                    setRequestProperty("Authorization", "Bearer $token")
                    setRequestProperty("Accept", "application/json")
                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                }
                conn.outputStream.use { it.write("{}".toByteArray(Charsets.UTF_8)) }
                conn.responseCode
            } catch (_: Exception) {
            } finally {
                conn?.disconnect()
            }
        }
    }
}
