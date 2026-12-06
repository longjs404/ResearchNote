package com.longjs.researchnote

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 主界面。另外提供给 Dart 的原生功能（通道 researchnote/native）：
 *  - 接收别的应用“分享”过来的文字、链接、图片、录音、PDF → 进收件箱；
 *  - 会议录音时启动前台服务，锁屏后继续录；
 *  - 应用锁打开时防截屏、最近任务里遮住内容。
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pendingShare: Map<String, Any?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "researchnote/native")
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialShare" -> {
                    result.success(pendingShare)
                    pendingShare = null
                }
                "startRecordingService" -> {
                    val i = Intent(this, RecordingService::class.java)
                        .putExtra("title", call.argument<String>("title") ?: "ResearchNote 正在录音")
                        .putExtra("text", call.argument<String>("text") ?: "")
                    try {
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("service", e.message, null)
                    }
                }
                "stopRecordingService" -> {
                    stopService(Intent(this, RecordingService::class.java))
                    result.success(true)
                }
                "setSecure" -> {
                    if (call.argument<Boolean>("on") == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
        if (pendingShare == null) pendingShare = readShare(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val share = readShare(intent) ?: return
        val ch = channel
        if (ch != null) ch.invokeMethod("onShare", share) else pendingShare = share
    }

    @Suppress("DEPRECATION")
    private fun streamUris(intent: Intent): List<Uri> {
        val out = ArrayList<Uri>()
        if (intent.action == Intent.ACTION_SEND) {
            val u: Uri? = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (u != null) out.add(u)
        } else {
            val list: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            if (list != null) out.addAll(list)
        }
        return out
    }

    private fun displayName(u: Uri): String? = try {
        contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    } catch (e: Exception) {
        null
    }

    private fun readShare(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null
        if (intent.getBooleanExtra("rn_consumed", false)) return null
        intent.putExtra("rn_consumed", true)
        val text = intent.getStringExtra(Intent.EXTRA_TEXT) ?: ""
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT) ?: ""
        val files = ArrayList<Map<String, Any?>>()
        for (u in streamUris(intent).take(10)) {
            try {
                val mime = contentResolver.getType(u) ?: intent.type ?: "application/octet-stream"
                val bytes = contentResolver.openInputStream(u)?.use { it.readBytes() } ?: continue
                if (bytes.size > 200 * 1024 * 1024) continue
                files.add(mapOf("name" to (displayName(u) ?: u.lastPathSegment ?: "shared"), "mime" to mime, "bytes" to bytes))
            } catch (e: Exception) {
                // 读不了的文件跳过
            }
        }
        if (text.isBlank() && files.isEmpty()) return null
        return mapOf("text" to text, "subject" to subject, "files" to files)
    }
}
