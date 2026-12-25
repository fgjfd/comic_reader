package com.example.comic

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val HAPTICS_CHANNEL = "com.example.comic/haptics"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HAPTICS_CHANNEL,
        ).setMethodCallHandler { call, result ->
            if (call.method != "vibrate") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val timings = call.argument<List<Int>>("timings") ?: emptyList()
                val amplitudes = call.argument<List<Int>>("amplitudes") ?: emptyList()
                if (timings.isEmpty()) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val manager =
                        getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                    manager.defaultVibrator
                } else {
                    @Suppress("DEPRECATION")
                    getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                }
                if (!vibrator.hasVibrator()) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val longTimings = LongArray(timings.size) { timings[it].toLong() }
                    val hasAmplitude = vibrator.hasAmplitudeControl()
                    val effectAmplitudes = if (hasAmplitude && amplitudes.size == timings.size) {
                        IntArray(amplitudes.size) { index ->
                            if (index % 2 == 0) 0 else amplitudes[index].coerceIn(1, 255)
                        }
                    } else {
                        IntArray(timings.size) { index ->
                            if (index % 2 == 0) 0 else VibrationEffect.DEFAULT_AMPLITUDE
                        }
                    }
                    vibrator.vibrate(
                        VibrationEffect.createWaveform(longTimings, effectAmplitudes, -1),
                    )
                } else {
                    @Suppress("DEPRECATION")
                    val longTimings = LongArray(timings.size) { timings[it].toLong() }
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(longTimings, -1)
                }
                result.success(true)
            } catch (e: Exception) {
                result.error("VIBRATE_ERROR", e.message, null)
            }
        }
    }
}
