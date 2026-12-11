package com.kcsk.nexus

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/**
 * 端末の電話と同じデフォルト着信音（RingtoneManager.TYPE_RINGTONE）とバイブレーションを再生する。
 *
 * 端末の着信モード（AudioManager.ringerMode）に従う:
 * - RINGER_MODE_NORMAL : デフォルト着信音 + バイブレーション
 * - RINGER_MODE_VIBRATE: バイブレーションのみ
 * - RINGER_MODE_SILENT : 無音・バイブなし
 */
object CallRingtonePlayer {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var ringtone: Ringtone? = null
    private var vibrator: Vibrator? = null
    private var isPlaying: Boolean = false

    private val loopWatchdog = object : Runnable {
        override fun run() {
            synchronized(this@CallRingtonePlayer) {
                if (!isPlaying) return
                val current = ringtone
                if (current != null && !current.isPlaying) {
                    try {
                        current.play()
                    } catch (_: Exception) {
                    }
                }
                mainHandler.postDelayed(this, 1000L)
            }
        }
    }

    @Synchronized
    fun start(context: Context) {
        if (isPlaying) return
        val appContext = context.applicationContext
        val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val ringerMode = audioManager?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL

        if (ringerMode == AudioManager.RINGER_MODE_SILENT) {
            return
        }

        isPlaying = true

        if (ringerMode == AudioManager.RINGER_MODE_NORMAL) {
            try {
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                    ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                val r = uri?.let { RingtoneManager.getRingtone(appContext, it) }
                if (r != null) {
                    r.audioAttributes = AudioAttributes.Builder()
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                        .build()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        r.isLooping = true
                    }
                    r.play()
                    ringtone = r
                    mainHandler.postDelayed(loopWatchdog, 1500L)
                }
            } catch (_: Exception) {
            }
        }

        startVibration(appContext)
    }

    @Synchronized
    fun stop() {
        isPlaying = false
        mainHandler.removeCallbacks(loopWatchdog)
        try {
            ringtone?.stop()
        } catch (_: Exception) {
        }
        ringtone = null
        try {
            vibrator?.cancel()
        } catch (_: Exception) {
        }
        vibrator = null
    }

    private fun startVibration(context: Context) {
        try {
            val vib = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val mgr = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                mgr?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            } ?: return

            if (!vib.hasVibrator()) return
            val pattern = longArrayOf(0L, 700L, 900L)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val attrs = AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .build()
                @Suppress("DEPRECATION")
                vib.vibrate(VibrationEffect.createWaveform(pattern, 0), attrs)
            } else {
                @Suppress("DEPRECATION")
                vib.vibrate(pattern, 0)
            }
            vibrator = vib
        } catch (_: Exception) {
        }
    }
}
