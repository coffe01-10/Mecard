package dev.mecard.mecard

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.Bundle
import android.util.Log
import android.widget.RemoteViews
import java.util.concurrent.Executors

/**
 * Mecard Android 桌面小组件：
 * 复用 StudyReminders 的本地只读 SQLite 统计与学习日切点，
 * 展示今日待学张数及近 7 / 30 天学习热力点阵。
 */
class StudyAppWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        if (appWidgetIds.isEmpty()) return
        val pending = goAsync()
        executor.execute {
            try {
                renderWidgets(context, appWidgetManager, appWidgetIds)
            } catch (error: Exception) {
                Log.e(TAG, "刷新桌面小组件失败", error)
            } finally {
                pending.finish()
            }
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        val pending = goAsync()
        executor.execute {
            try {
                renderWidgets(context, appWidgetManager, intArrayOf(appWidgetId))
            } catch (error: Exception) {
                Log.e(TAG, "调整小组件尺寸刷新失败", error)
            } finally {
                pending.finish()
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, StudyAppWidgetProvider::class.java)
            )
            if (ids.isNotEmpty()) {
                val pending = goAsync()
                executor.execute {
                    try {
                        renderWidgets(context, manager, ids)
                    } catch (error: Exception) {
                        Log.e(TAG, "手动刷新桌面小组件失败", error)
                    } finally {
                        pending.finish()
                    }
                }
            }
        }
    }

    companion object {
        private const val TAG = "StudyAppWidget"
        const val ACTION_REFRESH = "dev.mecard.mecard.REFRESH_STUDY_WIDGET"
        private val executor = Executors.newSingleThreadExecutor()

        /** 主动通知系统刷新全部已添加到桌面的 Mecard 小组件。 */
        fun updateAll(context: Context) {
            val appContext = context.applicationContext
            executor.execute {
                try {
                    val manager = AppWidgetManager.getInstance(appContext)
                    val ids = manager.getAppWidgetIds(
                        ComponentName(appContext, StudyAppWidgetProvider::class.java)
                    )
                    if (ids.isNotEmpty()) {
                        renderWidgets(appContext, manager, ids)
                    }
                } catch (error: Exception) {
                    Log.e(TAG, "触发桌面小组件更新失败", error)
                }
            }
        }

        private fun renderWidgets(
            context: Context,
            manager: AppWidgetManager,
            widgetIds: IntArray
        ) {
            val stats = StudyReminders.readWidgetStats(context)
            val isNight = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                Configuration.UI_MODE_NIGHT_YES

            val openIntent = PendingIntent.getActivity(
                context,
                3101,
                Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val refreshIntent = PendingIntent.getBroadcast(
                context,
                3102,
                Intent(context, StudyAppWidgetProvider::class.java).setAction(ACTION_REFRESH),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            for (widgetId in widgetIds) {
                val options = manager.getAppWidgetOptions(widgetId)
                val minWidthDp = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 220)
                val compact = minWidthDp < 210

                val views = RemoteViews(context.packageName, R.layout.study_app_widget)
                views.setOnClickPendingIntent(R.id.widget_root, openIntent)
                views.setOnClickPendingIntent(R.id.widget_refresh, refreshIntent)

                if (!stats.hasDatabase) {
                    views.setTextViewText(R.id.widget_pending_number, "—")
                    views.setTextViewText(R.id.widget_pending_label, "打开 Mecard 开始学习")
                    views.setTextViewText(R.id.widget_breakdown, "点击进入资料库")
                    views.setTextViewText(R.id.widget_heatmap_title, "学习热力")
                } else {
                    val total = stats.pendingTotal
                    views.setTextViewText(R.id.widget_pending_number, total.toString())
                    views.setTextViewText(
                        R.id.widget_pending_label,
                        if (total > 0) "今日待学" else "今日已完成"
                    )
                    val breakdown = if (total > 0) {
                        val parts = mutableListOf<String>()
                        if (stats.pendingReview > 0) parts.add("复习 ${stats.pendingReview}")
                        if (stats.pendingNew > 0) parts.add("新学 ${stats.pendingNew}")
                        if (stats.pendingRelearn > 0) parts.add("巩固 ${stats.pendingRelearn}")
                        parts.joinToString(" · ")
                    } else if (stats.completedToday > 0) {
                        "今天已学习 ${stats.completedToday} 张"
                    } else {
                        "暂无待学任务"
                    }
                    views.setTextViewText(R.id.widget_breakdown, breakdown)

                    val active7 = stats.dailyCounts30.takeLast(7).count { it > 0 }
                    views.setTextViewText(
                        R.id.widget_heatmap_title,
                        if (compact) "近 7 天 · 活跃 $active7 天" else "近 30 天 · 活跃 ${stats.activeDays30} 天"
                    )
                }

                val bitmap = drawHeatmapBitmap(
                    context = context,
                    counts = if (compact) stats.dailyCounts30.takeLast(7).toIntArray() else stats.dailyCounts30,
                    cols = if (compact) 7 else 10,
                    rows = if (compact) 1 else 3,
                    isNight = isNight
                )
                views.setImageViewBitmap(R.id.widget_heatmap, bitmap)
                manager.updateAppWidget(widgetId, views)
            }
        }

        private fun drawHeatmapBitmap(
            context: Context,
            counts: IntArray,
            cols: Int,
            rows: Int,
            isNight: Boolean
        ): Bitmap {
            val density = context.resources.displayMetrics.density.coerceAtLeast(1f)
            val cellPx = (if (rows == 1) 18f else 13f) * density
            val gapPx = (if (rows == 1) 6f else 4.5f) * density
            val padPx = 2f * density
            val width = (cols * cellPx + (cols - 1) * gapPx + padPx * 2).toInt().coerceAtLeast(1)
            val height = (rows * cellPx + (rows - 1) * gapPx + padPx * 2).toInt().coerceAtLeast(1)

            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
            val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = 1.4f * density
                color = if (isNight) 0xFFADC6FF.toInt() else 0xFF3E63A8.toInt()
            }

            val palette = if (isNight) {
                intArrayOf(
                    0xFF282C36.toInt(),
                    0xFF2B416B.toInt(),
                    0xFF3B60A6.toInt(),
                    0xFF5D89DE.toInt(),
                    0xFF93B7FF.toInt()
                )
            } else {
                intArrayOf(
                    0xFFE7ECF5.toInt(),
                    0xFFC5D7F8.toInt(),
                    0xFF90B3F0.toInt(),
                    0xFF5479BC.toInt(),
                    0xFF325596.toInt()
                )
            }

            val radius = 3.5f * density
            val rect = RectF()
            for (index in counts.indices) {
                val r = index / cols
                val c = index % cols
                val left = padPx + c * (cellPx + gapPx)
                val top = padPx + r * (cellPx + gapPx)
                rect.set(left, top, left + cellPx, top + cellPx)

                val count = counts[index]
                val level = when {
                    count <= 0 -> 0
                    count <= 5 -> 1
                    count <= 15 -> 2
                    count <= 35 -> 3
                    else -> 4
                }
                fillPaint.color = palette[level]
                canvas.drawRoundRect(rect, radius, radius, fillPaint)

                // 最后一格为今日，描一圈细框提示当前学习日。
                if (index == counts.lastIndex) {
                    val inset = 0.7f * density
                    rect.inset(inset, inset)
                    canvas.drawRoundRect(rect, radius, radius, ringPaint)
                }
            }
            return bitmap
        }
    }
}
