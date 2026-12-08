package com.longjs.researchnote

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.CalendarContract
import android.provider.OpenableColumns
import android.view.WindowManager
import java.util.TimeZone
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 主界面。另外提供给 Dart 的原生功能（通道 researchnote/native）：
 *  - 接收别的应用“分享”过来的文字、链接、图片、录音、PDF → 进收件箱；
 *  - 会议录音时启动前台服务，锁屏后继续录；
 *  - 应用锁打开时防截屏、最近任务里遮住内容；
 *  - 加入系统日历：打开日历的“新建日程”（不依赖 .ics，荣耀、华为等日历都支持），或直接同步到选定的日历。
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pendingShare: Map<String, Any?>? = null
    private var pendingPermission: MethodChannel.Result? = null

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
                "insertCalendarEvent" -> result.success(insertEvent(call.arguments as Map<*, *>))
                "calendarPermission" -> {
                    if (hasCalendarPermission()) {
                        result.success(true)
                    } else if (call.argument<Boolean>("request") == true) {
                        pendingPermission = result
                        requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR), CAL_REQ)
                    } else {
                        result.success(false)
                    }
                }
                "listCalendars" -> result.success(if (hasCalendarPermission()) listCalendars() else emptyList<Map<String, Any?>>())
                "upsertCalendarEvents" -> {
                    try {
                        result.success(upsertEvents(call.argument<Number>("calendarId")!!.toLong(), call.argument<List<Map<String, Any?>>>("events")!!))
                    } catch (e: Exception) {
                        result.error("calendar", e.message, null)
                    }
                }
                "deleteCalendarEvents" -> {
                    var n = 0
                    for (id in call.argument<List<Number>>("ids") ?: emptyList()) {
                        try {
                            n += contentResolver.delete(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id.toLong()), null, null)
                        } catch (e: Exception) {
                            // 已经被删掉
                        }
                    }
                    result.success(n)
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
        if (pendingShare == null) pendingShare = readShare(intent)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == CAL_REQ) {
            pendingPermission?.success(hasCalendarPermission())
            pendingPermission = null
        }
    }

    private fun hasCalendarPermission(): Boolean =
        checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED &&
            checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED

    /** 打开系统日历的“新建日程”，标题、时间、地点、备注都填好，用户点保存即可。 */
    private fun insertEvent(a: Map<*, *>): Boolean {
        val allDay = a["allDay"] == true
        val i = Intent(Intent.ACTION_INSERT)
            .setData(CalendarContract.Events.CONTENT_URI)
            .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, (a["begin"] as Number).toLong())
            .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, (a["end"] as Number).toLong())
            .putExtra(CalendarContract.EXTRA_EVENT_ALL_DAY, allDay)
            .putExtra(CalendarContract.Events.TITLE, a["title"] as String? ?: "")
            .putExtra(CalendarContract.Events.DESCRIPTION, a["description"] as String? ?: "")
            .putExtra(CalendarContract.Events.EVENT_LOCATION, a["location"] as String? ?: "")
        return try {
            startActivity(i)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    private fun listCalendars(): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        val cols = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
            CalendarContract.Calendars.ACCOUNT_NAME,
            CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL,
            CalendarContract.Calendars.VISIBLE,
        )
        contentResolver.query(CalendarContract.Calendars.CONTENT_URI, cols, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                if (c.getInt(3) < CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR) continue
                out.add(mapOf("id" to c.getLong(0), "name" to (c.getString(1) ?: ""), "account" to (c.getString(2) ?: ""), "visible" to (c.getInt(4) == 1)))
            }
        }
        return out
    }

    /** 新建或更新事件（按传进来的 eventId；被用户删掉了就新建），返回 key → 事件 ID。 */
    private fun upsertEvents(calendarId: Long, events: List<Map<String, Any?>>): Map<String, Long> {
        val out = HashMap<String, Long>()
        val tz = TimeZone.getDefault().id
        for (e in events) {
            val key = e["key"] as String
            val allDay = e["allDay"] == true
            val v = ContentValues().apply {
                put(CalendarContract.Events.CALENDAR_ID, calendarId)
                put(CalendarContract.Events.TITLE, e["title"] as String? ?: "")
                put(CalendarContract.Events.DESCRIPTION, e["description"] as String? ?: "")
                put(CalendarContract.Events.EVENT_LOCATION, e["location"] as String? ?: "")
                put(CalendarContract.Events.DTSTART, (e["begin"] as Number).toLong())
                put(CalendarContract.Events.DTEND, (e["end"] as Number).toLong())
                put(CalendarContract.Events.ALL_DAY, if (allDay) 1 else 0)
                put(CalendarContract.Events.EVENT_TIMEZONE, if (allDay) "UTC" else tz)
                put(CalendarContract.Events.HAS_ALARM, 1)
            }
            var id = (e["eventId"] as Number?)?.toLong() ?: -1L
            var updated = 0
            if (id > 0) {
                updated = contentResolver.update(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id), v, null, null)
            }
            if (updated == 0) {
                val uri = contentResolver.insert(CalendarContract.Events.CONTENT_URI, v) ?: continue
                id = ContentUris.parseId(uri)
            }
            contentResolver.delete(CalendarContract.Reminders.CONTENT_URI, "${CalendarContract.Reminders.EVENT_ID} = ?", arrayOf(id.toString()))
            val minutes = (e["reminder"] as Number?)?.toInt() ?: -1
            if (minutes >= 0) {
                contentResolver.insert(CalendarContract.Reminders.CONTENT_URI, ContentValues().apply {
                    put(CalendarContract.Reminders.EVENT_ID, id)
                    put(CalendarContract.Reminders.MINUTES, minutes)
                    put(CalendarContract.Reminders.METHOD, CalendarContract.Reminders.METHOD_ALERT)
                })
            }
            out[key] = id
        }
        return out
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

    companion object {
        const val CAL_REQ = 4301
    }
}
