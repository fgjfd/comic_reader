package com.example.comic

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.provider.OpenableColumns
import android.provider.Settings
import android.os.Vibrator
import android.os.VibratorManager
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val HAPTICS_CHANNEL = "com.example.comic/haptics"
        private const val STORAGE_CHANNEL = "com.example.comic/storage"
        private const val FILE_IMPORT_CHANNEL = "com.example.comic/file_import"
        private const val BACKGROUND_DOWNLOAD_CHANNEL =
            "com.example.comic/background_download"
        private const val PICK_FILES_REQUEST = 4303
    }

    private var notificationPermissionRequested = false
    private var pendingFilePickResult: MethodChannel.Result? = null
    private var fileImportChannel: MethodChannel? = null
    @Volatile private var copyCancelled = false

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
        val importChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FILE_IMPORT_CHANNEL)
        fileImportChannel = importChannel
        importChannel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "pickFiles" -> {
                        if (pendingFilePickResult != null) {
                            result.error("BUSY", "文件选择器已在运行", null)
                            return@setMethodCallHandler
                        }
                        pendingFilePickResult = result
                        val intent =
                            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                                addFlags(
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                                )
                            }
                        startActivityForResult(intent, PICK_FILES_REQUEST)
                    }
                    "copyUriToCache" -> {
                        val uri = call.argument<String>("uri")
                        val name = call.argument<String>("name") ?: "import.bin"
                        if (uri == null) {
                            result.error("INVALID", "缺少文件 URI", null)
                        } else {
                            copyUriToCache(uri, name, result)
                        }
                    }
                    "cancelCopy" -> {
                        copyCancelled = true
                        result.success(true)
                    }
                    "cleanImportCache" -> {
                        try {
                            File(cacheDir, "import_cache").deleteRecursively()
                        } catch (_: Exception) {}
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("FILE_IMPORT_ERROR", e.message, null)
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

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_FILES_REQUEST) return
        val result = pendingFilePickResult ?: return
        pendingFilePickResult = null
        try {
            if (resultCode != Activity.RESULT_OK || data == null) {
                result.success(emptyList<Map<String, Any?>>())
                return
            }
            val uris = mutableListOf<Uri>()
            val clipData = data.clipData
            if (clipData != null) {
                for (i in 0 until clipData.itemCount) {
                    uris.add(clipData.getItemAt(i).uri)
                }
            } else {
                data.data?.let { uris.add(it) }
            }
            val files = mutableListOf<Map<String, Any?>>()
            for (uri in uris) {
                var name = "未知文件"
                var size = -1L
                try {
                    contentResolver
                        .query(
                            uri,
                            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                            null,
                            null,
                            null,
                        )
                        ?.use { cursor ->
                            if (cursor.moveToFirst()) {
                                val nameIndex =
                                    cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                                if (nameIndex >= 0 && !cursor.isNull(nameIndex)) {
                                    name = cursor.getString(nameIndex) ?: name
                                }
                                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                                if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                                    size = cursor.getLong(sizeIndex)
                                }
                            }
                        }
                } catch (_: Exception) {}
                // 以字符串传递 64 位大小，避免 >2GB 文件在通道中被截断
                files.add(mapOf("name" to name, "size" to size.toString(), "uri" to uri.toString()))
            }
            result.success(files)
        } catch (e: Exception) {
            result.error("PICK_ERROR", e.message, null)
        }
    }

    private fun copyUriToCache(uriText: String, rawName: String, result: MethodChannel.Result) {
        copyCancelled = false
        val safeName = File(rawName).name.ifBlank { "import.bin" }
        val cacheDir = File(cacheDir, "import_cache").apply { mkdirs() }
        // 每次导入使用独立子目录，保留原始文件名（避免时间戳前缀污染书名）
        val itemDir = File(cacheDir, java.util.UUID.randomUUID().toString()).apply { mkdirs() }
        val outFile = File(itemDir, safeName)
        Thread {
            var input: InputStream? = null
            var output: FileOutputStream? = null
            try {
                val uri = Uri.parse(uriText)
                var total = -1L
                try {
                    contentResolver
                        .query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
                        ?.use { cursor ->
                            if (cursor.moveToFirst()) {
                                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                                if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                                    total = cursor.getLong(sizeIndex)
                                }
                            }
                        }
                } catch (_: Exception) {}
                input =
                    contentResolver.openInputStream(uri)
                        ?: throw Exception("无法读取文件")
                output = FileOutputStream(outFile)
                val buffer = ByteArray(64 * 1024)
                var copied = 0L
                var lastReport = 0L
                while (true) {
                    if (copyCancelled) {
                        try {
                            output.close()
                        } catch (_: Exception) {}
                        try {
                            input.close()
                        } catch (_: Exception) {}
                        outFile.delete()
                        outFile.parentFile?.delete()
                        Handler(Looper.getMainLooper()).post {
                            result.error("CANCELLED", "已停止导入", null)
                        }
                        return@Thread
                    }
                    val len = input.read(buffer)
                    if (len < 0) break
                    output.write(buffer, 0, len)
                    copied += len
                    val now = System.currentTimeMillis()
                    if (now - lastReport >= 150 || (total > 0 && copied >= total)) {
                        lastReport = now
                        val copiedSnapshot = copied
                        val totalSnapshot = total
                        Handler(Looper.getMainLooper()).post {
                            try {
                                fileImportChannel?.invokeMethod(
                                    "copyProgress",
                                    mapOf(
                                        "name" to safeName,
                                        "copied" to copiedSnapshot.toString(),
                                        "total" to totalSnapshot.toString(),
                                    ),
                                )
                            } catch (_: Exception) {}
                        }
                    }
                }
                output.flush()
                output.fd.sync()
                output.close()
                input.close()
                val path = outFile.absolutePath
                Handler(Looper.getMainLooper()).post { result.success(path) }
            } catch (e: Exception) {
                try {
                    output?.close()
                } catch (_: Exception) {}
                try {
                    input?.close()
                } catch (_: Exception) {}
                outFile.delete()
                outFile.parentFile?.delete()
                Handler(Looper.getMainLooper()).post {
                    result.error("COPY_ERROR", e.message, null)
                }
            }
        }.start()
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
