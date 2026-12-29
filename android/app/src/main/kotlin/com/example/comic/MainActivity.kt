package com.example.comic

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.VibrationEffect
import android.provider.Settings
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val HAPTICS_CHANNEL = "com.example.comic/haptics"
        private const val STORAGE_CHANNEL = "com.example.comic/storage"
        private const val BACKGROUND_DOWNLOAD_CHANNEL =
            "com.example.comic/background_download"
    }

    private var notificationPermissionRequested = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BACKGROUND_DOWNLOAD_CHANNEL,
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> {
                        val title = call.argument<String>("title") ?: "鲸阅后台下载"
                        val message = call.argument<String>("message") ?: "正在下载漫画…"
                        val progress = call.argument<Int>("progress") ?: -1
                        val running = DownloadForegroundService.instance
                        if (running != null) {
                            running.updateNotification(title, message, progress)
                        } else {
                            requestNotificationPermissionOnce()
                            val intent =
                                Intent(this, DownloadForegroundService::class.java).apply {
                                    putExtra(
                                        DownloadForegroundService.EXTRA_TITLE,
                                        title,
                                    )
                                    putExtra(
                                        DownloadForegroundService.EXTRA_MESSAGE,
                                        message,
                                    )
                                    putExtra(
                                        DownloadForegroundService.EXTRA_PROGRESS,
                                        progress,
                                    )
                                }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                        }
                        result.success(true)
                    }
                    "stop" -> {
                        stopService(Intent(this, DownloadForegroundService::class.java))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("BACKGROUND_DOWNLOAD_ERROR", e.message, null)
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            STORAGE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "hasManageStorage" -> result.success(hasManageStoragePermission())
                    "requestManageStorage" -> {
                        if (hasManageStoragePermission()) {
                            result.success(true)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            try {
                                val intent =
                                    Intent(
                                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                                        Uri.parse("package:$packageName"),
                                    )
                                startActivity(intent)
                            } catch (_: Exception) {
                                startActivity(
                                    Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                                )
                            }
                            result.success(false)
                        } else {
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("STORAGE_ERROR", e.message, null)
            }
        }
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

    private fun hasManageStoragePermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
            Environment.isExternalStorageManager()

    private fun requestNotificationPermissionOnce() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (notificationPermissionRequested) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        notificationPermissionRequested = true
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4202)
    }
}
