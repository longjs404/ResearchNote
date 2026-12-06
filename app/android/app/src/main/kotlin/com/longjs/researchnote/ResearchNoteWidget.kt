package com.longjs.researchnote

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * 桌面小组件：今天的安排（进行中的会议、到期、逾期、待问、收件箱）+ 三个按钮：记想法、记问题、语音速记。
 * 数据由应用写入（HomeWidget.saveWidgetData）。
 */
class ResearchNoteWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val line1 = widgetData.getString("rn_line1", null) ?: "打开 ResearchNote"
        val line2 = widgetData.getString("rn_line2", null) ?: "随手记想法和问题"
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.researchnote_widget)
            views.setTextViewText(R.id.widget_line1, line1)
            views.setTextViewText(R.id.widget_line2, line2)
            views.setOnClickPendingIntent(
                R.id.widget_info,
                HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("researchnote://widget/today")),
            )
            views.setOnClickPendingIntent(
                R.id.widget_idea,
                HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("researchnote://widget/idea")),
            )
            views.setOnClickPendingIntent(
                R.id.widget_question,
                HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("researchnote://widget/question")),
            )
            views.setOnClickPendingIntent(
                R.id.widget_voice,
                HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("researchnote://widget/voice")),
            )
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
