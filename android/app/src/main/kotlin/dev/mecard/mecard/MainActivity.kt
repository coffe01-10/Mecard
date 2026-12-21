package dev.mecard.mecard

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private companion object {
        // 路径切换、恢复提醒和预览都可能打开 SQLite，按请求顺序在后台处理。
        val reminderWorker = Executors.newSingleThreadExecutor()
        // 外部大文件分享读取放在独立后台线程，避免阻塞主线程触发 ANR。
        val shareWorker = Executors.newSingleThreadExecutor()
    }

    private var pendingNotificationPermission: MethodChannel.Result? = null
    private var pendingAudioPermission: MethodChannel.Result? = null
    private val notificationPermissionRequest = 7082
    private val audioPermissionRequest = 7083

    private var mediaRecorder: MediaRecorder? = null
    private var activeRecordingFile: File? = null

    private var incomingShareChannel: MethodChannel? = null
    private var initialSharePayload: Map<String, Any>? = null
    private var pendingShareLoads = 0
    private var pendingTakeInitialResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        dispatchShareIntent(intent, isInitial = true)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mecard/study_reminders")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "sync", "preview" -> {
                            val context = applicationContext
                            val path = call.argument<String>("databasePath")
                            reminderWorker.execute {
                                try {
                                    if (call.method == "preview") {
                                        val ok = StudyReminders.preview(context)
                                        runOnUiThread { result.success(ok) }
                                    } else {
                                        if (path == null) StudyReminders.sync(context)
                                        else StudyReminders.configure(context, path)
                                        runOnUiThread { result.success(null) }
                                    }
                                } catch (error: Exception) {
                                    runOnUiThread {
                                        result.error("reminder_failed", error.localizedMessage, null)
                                    }
                                }
                            }
                        }
                        "isAllowed" -> result.success(StudyReminders.isAllowed(this))
                        "requestPermission" -> {
                            StudyReminders.createChannel(this)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                                // 若已有进行中的权限请求，先安全结束旧回调防止 Dart 侧 Future 永久悬挂。
                                pendingNotificationPermission?.success(false)
                                pendingNotificationPermission = result
                                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), notificationPermissionRequest)
                            } else {
                                result.success(StudyReminders.isAllowed(this))
                            }
                        }
                        "openSettings" -> {
                            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            } else {
                                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                            }
                            startActivity(intent)
                            result.success(null)
                        }
                        "refreshWidgets" -> {
                            StudyAppWidgetProvider.updateAll(this)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("reminder_failed", error.localizedMessage, null)
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mecard/secure_storage")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "write" -> {
                            val key = requireNotNull(call.argument<String>("key"))
                            val value = requireNotNull(call.argument<String>("value"))
                            SecureCredentialStore.write(this, key, value)
                            result.success(null)
                        }
                        "read" -> {
                            val key = requireNotNull(call.argument<String>("key"))
                            result.success(SecureCredentialStore.read(this, key))
                        }
                        "delete" -> {
                            val key = requireNotNull(call.argument<String>("key"))
                            SecureCredentialStore.delete(this, key)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("secure_storage_failed", error.localizedMessage, null)
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mecard/app_updater")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "deviceAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                        "canInstallPackages" -> {
                            val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                packageManager.canRequestPackageInstalls()
                            } else {
                                true
                            }
                            result.success(allowed)
                        }
                        "openInstallPermissionSettings" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                )
                                startActivity(intent)
                            }
                            result.success(null)
                        }
                        "installApk" -> {
                            val path = requireNotNull(call.argument<String>("path"))
                            val updatesDir = File(cacheDir, "updates").canonicalFile
                            val apkFile = File(path).canonicalFile
                            require(apkFile.exists() && apkFile.isFile) { "安装包不存在" }
                            require(apkFile.path.startsWith(updatesDir.path + File.separator)) {
                                "安装包路径不在受控更新目录内"
                            }
                            val uri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                apkFile
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("updater_failed", error.localizedMessage, null)
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mecard/audio_recorder")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "start" -> {
                            if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                                pendingAudioPermission?.success(false)
                                pendingAudioPermission = result
                                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), audioPermissionRequest)
                            } else {
                                startRecording()
                                result.success(true)
                            }
                        }
                        "stop" -> {
                            result.success(stopRecording())
                        }
                        "cancel" -> {
                            cancelRecording()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    cancelRecording()
                    result.error("audio_recorder_failed", error.localizedMessage ?: "录音操作失败", null)
                }
            }

        incomingShareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mecard/incoming_share").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeInitial" -> {
                        val payload = initialSharePayload
                        if (payload != null) {
                            initialSharePayload = null
                            result.success(payload)
                        } else if (pendingShareLoads > 0) {
                            pendingTakeInitialResult?.success(null)
                            pendingTakeInitialResult = result
                        } else {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        dispatchShareIntent(intent, isInitial = false)
    }

    private fun dispatchShareIntent(intent: Intent?, isInitial: Boolean) {
        if (intent == null) return
        val action = intent.action
        val type = intent.type ?: ""
        val isHeavyFile =
            (action == Intent.ACTION_SEND && type.startsWith("image/")) ||
            action == Intent.ACTION_VIEW
        if (!isHeavyFile) {
            val payload = extractSharePayload(intent) ?: return
            deliverSharePayload(payload, isInitial)
            return
        }
        val copy = Intent(intent)
        pendingShareLoads++
        shareWorker.execute {
            val payload = extractSharePayload(copy)
            runOnUiThread {
                pendingShareLoads = (pendingShareLoads - 1).coerceAtLeast(0)
                if (isDestroyed || isFinishing) return@runOnUiThread
                if (payload != null) {
                    deliverSharePayload(payload, isInitial)
                } else if (pendingShareLoads == 0) {
                    pendingTakeInitialResult?.success(null)
                    pendingTakeInitialResult = null
                }
            }
        }
    }

    private fun deliverSharePayload(payload: Map<String, Any>, isInitial: Boolean) {
        val waiting = pendingTakeInitialResult
        if (waiting != null) {
            pendingTakeInitialResult = null
            waiting.success(payload)
            return
        }
        if (!isInitial && incomingShareChannel != null) {
            incomingShareChannel?.invokeMethod("onShare", payload)
        } else {
            initialSharePayload = payload
        }
    }

    override fun onDestroy() {
        pendingNotificationPermission?.success(false)
        pendingNotificationPermission = null
        pendingAudioPermission?.success(false)
        pendingAudioPermission = null
        pendingTakeInitialResult?.success(null)
        pendingTakeInitialResult = null
        cancelRecording()
        super.onDestroy()
    }

    private fun startRecording() {
        cancelRecording()
        val stamp = SimpleDateFormat("HHmmss", Locale.US).format(Date())
        val outFile = File(cacheDir, "mecard_rec_$stamp.m4a")
        val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(this)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }
        recorder.apply {
            setAudioSource(MediaRecorder.AudioSource.MIC)
            setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            setAudioEncodingBitRate(96000)
            setAudioSamplingRate(44100)
            setOutputFile(outFile.absolutePath)
            prepare()
            start()
        }
        mediaRecorder = recorder
        activeRecordingFile = outFile
    }

    private fun stopRecording(): Map<String, Any>? {
        val recorder = mediaRecorder ?: return null
        val file = activeRecordingFile
        mediaRecorder = null
        activeRecordingFile = null
        try {
            recorder.stop()
        } catch (_: RuntimeException) {
            file?.delete()
            return null
        } finally {
            try {
                recorder.release()
            } catch (_: Exception) {
            }
        }
        if (file == null || !file.exists()) return null
        return try {
            val bytes = file.readBytes()
            if (bytes.isEmpty()) null else mapOf("fileName" to file.name, "bytes" to bytes)
        } finally {
            file.delete()
        }
    }

    private fun cancelRecording() {
        val recorder = mediaRecorder
        val file = activeRecordingFile
        mediaRecorder = null
        activeRecordingFile = null
        if (recorder != null) {
            try {
                recorder.stop()
            } catch (_: Exception) {
            }
            try {
                recorder.release()
            } catch (_: Exception) {
            }
        }
        file?.delete()
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (_: Exception) {
            null
        } ?: uri.lastPathSegment
    }

    private fun readUriBytesBounded(uri: Uri, maxBytes: Int): ByteArray? {
        return try {
            contentResolver.openInputStream(uri)?.use { stream ->
                val out = java.io.ByteArrayOutputStream()
                val buf = ByteArray(16384)
                var total = 0
                while (true) {
                    val read = stream.read(buf)
                    if (read <= 0) break
                    total += read
                    if (total > maxBytes) return null
                    out.write(buf, 0, read)
                }
                out.toByteArray()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun extractSharePayload(intent: Intent?): Map<String, Any>? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_PROCESS_TEXT -> {
                val text = intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()?.trim()
                if (!text.isNullOrEmpty()) mapOf("kind" to "text", "text" to text) else null
            }
            Intent.ACTION_SEND -> {
                val type = intent.type ?: ""
                if (type.startsWith("text/")) {
                    val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
                    if (!text.isNullOrEmpty()) mapOf("kind" to "text", "text" to text) else null
                } else if (type.startsWith("image/")) {
                    @Suppress("DEPRECATION")
                    val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM) ?: return null
                    val bytes = readUriBytesBounded(uri, 20 * 1024 * 1024) ?: return null
                    val name = queryDisplayName(uri) ?: "shared_image.png"
                    mapOf("kind" to "image", "fileName" to name, "bytes" to bytes)
                } else {
                    null
                }
            }
            Intent.ACTION_VIEW -> {
                val uri = intent.data ?: return null
                val name = queryDisplayName(uri) ?: "shared.mdeck"
                val lower = name.lowercase(Locale.US)
                if (!lower.endsWith(".mdeck") && !lower.endsWith(".apkg")) return null
                val bytes = readUriBytesBounded(uri, 120 * 1024 * 1024) ?: return null
                mapOf("kind" to "deckFile", "fileName" to name, "bytes" to bytes)
            }
            else -> null
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == notificationPermissionRequest) {
            pendingNotificationPermission?.success(StudyReminders.isAllowed(this))
            pendingNotificationPermission = null
        } else if (requestCode == audioPermissionRequest) {
            val callback = pendingAudioPermission
            pendingAudioPermission = null
            if (callback == null) return
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            if (granted) {
                try {
                    startRecording()
                    callback.success(true)
                } catch (error: Exception) {
                    cancelRecording()
                    callback.error("audio_recorder_failed", error.localizedMessage ?: "无法启动录音", null)
                }
            } else {
                callback.success(false)
            }
        }
    }
}
