package com.kcsk.nexus

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * 端末の電話と同じデフォルト着信音（RingtoneManager.TYPE_RINGTONE）とバイブレーション、
 * および1対1発信中の呼び出し音（ToneGenerator.TONE_SUP_RINGTONE）を管理する。
 *
 * 着信音は端末の着信モード（AudioManager.ringerMode）に従う:
 * - RINGER_MODE_NORMAL : デフォルト着信音 + バイブレーション
 * - RINGER_MODE_VIBRATE: バイブレーションのみ
 * - RINGER_MODE_SILENT : 無音・バイブなし
 */
object CallRingtonePlayer {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var ringtone: Ringtone? = null
    private var vibrator: Vibrator? = null
    private var isPlaying: Boolean = false

    private var ringbackTrack: AudioTrack? = null
    private var isRingbackPlaying: Boolean = false

    private const val RINGBACK_SAMPLE_RATE = 16000
    private const val RINGBACK_TONE_SAMPLES = RINGBACK_SAMPLE_RATE // 1.0 秒鳴動
    private const val RINGBACK_TOTAL_SAMPLES = RINGBACK_SAMPLE_RATE * 3 // 1.0 秒鳴動 + 2.0 秒休止
    private const val RINGBACK_FADE_SAMPLES = (RINGBACK_SAMPLE_RATE * 15) / 1000 // 15 ms

    private val ringbackPcm: ShortArray by lazy { buildJapaneseRingbackPcm() }

    /**
     * 日本の電話の標準呼出音（400 Hz を 16 Hz で振幅変調した「プルルルル…」音、
     * 1 秒鳴動・2 秒休止）の 16-bit PCM バッファを生成する。
     */
    private fun buildJapaneseRingbackPcm(): ShortArray {
        val pcm = ShortArray(RINGBACK_TOTAL_SAMPLES)
        val maxAmp = Short.MAX_VALUE * 0.35
        for (i in 0 until RINGBACK_TONE_SAMPLES) {
            val t = i.toDouble() / RINGBACK_SAMPLE_RATE
            val carrier = sin(2.0 * PI * 400.0 * t)
            val envelope = 0.5 + 0.5 * sin(2.0 * PI * 16.0 * t)
            var fade = 1.0
            if (i < RINGBACK_FADE_SAMPLES) {
                fade = 0.5 * (1.0 - cos(PI * i / RINGBACK_FADE_SAMPLES))
            } else {
                val fromEnd = RINGBACK_TONE_SAMPLES - 1 - i
                if (fromEnd < RINGBACK_FADE_SAMPLES) {
                    fade = 0.5 * (1.0 - cos(PI * fromEnd / RINGBACK_FADE_SAMPLES))
                }
            }
            pcm[i] = (carrier * envelope * fade * maxAmp).roundToInt().toShort()
        }
        return pcm
    }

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
        stopRingback()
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

    /**
     * 1対1通話の発信側で相手が出るまで流す呼び出し音（日本の「プルルル…」音）を開始する。
     */
    @Synchronized
    fun startRingback() {
        stop()
        if (isRingbackPlaying) return
        try {
            val pcm = ringbackPcm
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION_SIGNALLING)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val format = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(RINGBACK_SAMPLE_RATE)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .build()
            val track = AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(format)
                .setBufferSizeInBytes(pcm.size * 2)
                .setTransferMode(AudioTrack.MODE_STATIC)
                .build()
            val written = track.write(pcm, 0, pcm.size)
            if (written <= 0) {
                track.release()
                return
            }
            track.setLoopPoints(0, pcm.size, -1)
            track.play()
            ringbackTrack = track
            isRingbackPlaying = true
        } catch (_: Exception) {
            stopRingback()
        }
    }

    @Synchronized
    fun stopRingback() {
        isRingbackPlaying = false
        val track = ringbackTrack
        ringbackTrack = null
        if (track != null) {
            try {
                track.stop()
            } catch (_: Exception) {
            }
            try {
                track.flush()
            } catch (_: Exception) {
            }
            try {
                track.release()
            } catch (_: Exception) {
            }
        }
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
