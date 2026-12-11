package com.kcsk.nexus

import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.content.ContextCompat

/**
 * スリープ／ロック画面上に全画面表示されるネイティブ着信画面。
 * Flutter Engine の起動を待たずに即座に画面点灯＋応答／拒否を表示する。
 */
class IncomingCallActivity : Activity() {
    private var callId: String = ""
    private var roomId: String = ""
    private var kind: String = "audio"
    private var callerName: String = "着信"
    private var receiverRegistered = false
    private var isAccepting = false

    private val closeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            // 自分自身の応答操作で IncomingCallService.stop() を呼んだ際の自滅を防ぐ
            if (isAccepting) return
            finishSafely()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableShowOnLockScreen()
        readExtras(intent)
        setContentView(buildUi())

        ContextCompat.registerReceiver(
            this,
            closeReceiver,
            IntentFilter(IncomingCallService.ACTION_CLOSE_INCOMING_UI),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        receiverRegistered = true
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readExtras(intent)
        setContentView(buildUi())
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            try {
                unregisterReceiver(closeReceiver)
            } catch (_: Exception) {
            }
            receiverRegistered = false
        }
        super.onDestroy()
    }

    private fun readExtras(intent: Intent?) {
        callId = intent?.getStringExtra(IncomingCallService.EXTRA_CALL_ID).orEmpty()
        roomId = intent?.getStringExtra(IncomingCallService.EXTRA_ROOM_ID).orEmpty()
        kind = intent?.getStringExtra(IncomingCallService.EXTRA_KIND).orEmpty().ifBlank { "audio" }
        callerName = intent?.getStringExtra(IncomingCallService.EXTRA_CALLER_NAME).orEmpty().ifBlank { "着信" }
    }

    private fun enableShowOnLockScreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics,
        ).toInt()

    private fun buildUi(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setBackgroundColor(Color.parseColor("#111318"))
            setPadding(dp(28), dp(72), dp(28), dp(56))
        }

        val subtitle = TextView(this).apply {
            text = if (kind == "video") "NEXUS ビデオ通話の着信" else "NEXUS 音声通話の着信"
            setTextColor(Color.parseColor("#B0B8C5"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            gravity = Gravity.CENTER
        }
        root.addView(subtitle)

        val avatarInitial = callerName.trim().take(1).ifEmpty { "N" }
        val avatar = TextView(this).apply {
            text = avatarInitial
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 40f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#2B3445"))
                setStroke(dp(2), Color.parseColor("#4CAF50"))
            }
        }
        root.addView(
            avatar,
            LinearLayout.LayoutParams(dp(108), dp(108)).apply {
                topMargin = dp(40)
            },
        )

        val nameView = TextView(this).apply {
            text = callerName
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 28f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
        }
        root.addView(
            nameView,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(24)
            },
        )

        val spacer = View(this)
        root.addView(spacer, LinearLayout.LayoutParams(0, 0, 1f))

        val buttonsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }

        val declineCol = buildActionButton(
            label = "拒否",
            symbol = "✕",
            colorHex = "#E53935",
            onClick = ::handleDecline,
        )
        val acceptCol = buildActionButton(
            label = "応答",
            symbol = "📞",
            colorHex = "#2E7D32",
            onClick = ::handleAccept,
        )

        buttonsRow.addView(
            declineCol,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                marginEnd = dp(56)
            },
        )
        buttonsRow.addView(acceptCol)

        root.addView(
            buttonsRow,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        return root
    }

    private fun buildActionButton(
        label: String,
        symbol: String,
        colorHex: String,
        onClick: () -> Unit,
    ): LinearLayout {
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            isClickable = true
            isFocusable = true
            setOnClickListener { onClick() }
        }
        val circle = TextView(this).apply {
            text = symbol
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 26f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor(colorHex))
            }
            setOnClickListener { onClick() }
        }
        val text = TextView(this).apply {
            text = label
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            gravity = Gravity.CENTER
        }
        container.addView(circle, LinearLayout.LayoutParams(dp(76), dp(76)))
        container.addView(
            text,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(10)
            },
        )
        return container
    }

    private fun handleAccept() {
        if (isAccepting) return
        isAccepting = true
        IncomingCallService.stop(this, callId)
        val payload = mapOf(
            "action" to "accept",
            "callId" to callId,
            "roomId" to roomId,
            "kind" to kind,
        )
        CallPushState.setPendingAction(payload)

        val launchMain = {
            val intent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(MainActivity.EXTRA_CALL_ACTION, "accept")
                putExtra(IncomingCallService.EXTRA_CALL_ID, callId)
                putExtra(IncomingCallService.EXTRA_ROOM_ID, roomId)
                putExtra(IncomingCallService.EXTRA_KIND, kind)
            }
            startActivity(intent)
            finish()
        }

        val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && km != null && km.isKeyguardLocked) {
            km.requestDismissKeyguard(
                this,
                object : KeyguardManager.KeyguardDismissCallback() {
                    override fun onDismissSucceeded() {
                        launchMain()
                    }

                    override fun onDismissCancelled() {
                        launchMain()
                    }

                    override fun onDismissError() {
                        launchMain()
                    }
                },
            )
        } else {
            launchMain()
        }
    }

    private fun handleDecline() {
        IncomingCallService.stop(this, callId)
        CallPushState.sendDeclineHttpAsync(this, roomId)
        finishSafely()
    }

    private fun finishSafely() {
        if (!isFinishing && !isDestroyed) {
            finishAndRemoveTask()
        }
    }
}
