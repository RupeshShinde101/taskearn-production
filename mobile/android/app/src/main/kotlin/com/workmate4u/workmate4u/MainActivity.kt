package com.workmate4u.workmate4u

import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val alarmChannel = "workmate4u/alarm_tone"
    private var mediaPlayer: MediaPlayer? = null
    private var activeRingtone: Ringtone? = null
    private val replayHandler = Handler(Looper.getMainLooper())
    private var shouldLoop = false

    private val replayRunnable = object : Runnable {
        override fun run() {
            val rt = activeRingtone ?: return
            if (!shouldLoop) return
            try {
                if (!rt.isPlaying) {
                    rt.play()
                }
            } catch (_: Exception) {}
            replayHandler.postDelayed(this, 1000L)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, alarmChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startAlarm" -> {
                        startAlarmTone()
                        result.success(true)
                    }
                    "stopAlarm" -> {
                        stopAlarmTone()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startAlarmTone() {
        stopAlarmTone()
        try {
            val mp = MediaPlayer.create(applicationContext, R.raw.workmate_offer_alarm)
            if (mp != null) {
                mp.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                mp.isLooping = true
                mediaPlayer = mp
                shouldLoop = true
                mp.start()
                return
            }
        } catch (_: Exception) {
            mediaPlayer = null
        }

        // Fallback to system ringtone if custom raw audio unavailable.
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                ?: return
            val rt = RingtoneManager.getRingtone(applicationContext, uri) ?: return
            rt.audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                rt.isLooping = true
            }
            activeRingtone = rt
            shouldLoop = true
            rt.play()
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                replayHandler.postDelayed(replayRunnable, 1000L)
            }
        } catch (_: Exception) {
            stopAlarmTone()
        }
    }

    private fun stopAlarmTone() {
        shouldLoop = false
        replayHandler.removeCallbacks(replayRunnable)
        try {
            mediaPlayer?.apply {
                if (isPlaying) stop()
                release()
            }
        } catch (_: Exception) {}
        mediaPlayer = null
        try {
            activeRingtone?.stop()
        } catch (_: Exception) {}
        activeRingtone = null
    }

    override fun onDestroy() {
        stopAlarmTone()
        super.onDestroy()
    }
}
