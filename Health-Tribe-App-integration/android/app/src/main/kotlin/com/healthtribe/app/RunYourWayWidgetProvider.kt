package com.healthtribe.app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject
import java.time.LocalDate
import java.time.temporal.ChronoUnit

class RunYourWayWidgetProvider : ChallengeProgressWidgetProvider(false)

class KlikMealWidgetProvider : ChallengeProgressWidgetProvider(true)

abstract class ChallengeProgressWidgetProvider(
    private val mealChallenge: Boolean
) : HomeWidgetProvider() {

    override fun onUpdate(
        context: Context,
        manager: AppWidgetManager,
        widgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (id in widgetIds) {
            render(context, manager, id, manager.getAppWidgetOptions(id), widgetData)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        widgetId: Int,
        options: Bundle
    ) {
        super.onAppWidgetOptionsChanged(context, manager, widgetId, options)
        render(context, manager, widgetId, options, HomeWidgetPlugin.getData(context))
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        val data = HomeWidgetPlugin.getData(context)
        val editor = data.edit()
        for (id in appWidgetIds) {
            editor.remove("widget_instance_${id}_v2")
        }
        editor.apply()
    }

    private fun render(
        context: Context,
        manager: AppWidgetManager,
        widgetId: Int,
        options: Bundle,
        widgetData: SharedPreferences
    ) {
        // Prefer independent per-instance v2 snapshot, falling back to legacy v1 keys.
        val instanceKey = "widget_instance_${widgetId}_v2"
        val legacyKey = if (mealChallenge) "klik_meal_widget_v1" else "run_your_way_widget_v1"
        val raw = widgetData.getString(instanceKey, null)
            ?: widgetData.getString(legacyKey, "{}")
            ?: "{}"
        val data = runCatching { JSONObject(raw) }.getOrElse { JSONObject() }

        val minWidth = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
        val wide = minWidth >= 220
        val layout = if (wide) R.layout.run_your_way_widget_wide
            else R.layout.run_your_way_widget_compact
        val views = RemoteViews(context.packageName, layout)

        val isMeal = data.optString("activityType") == "meal" || mealChallenge
        if (isMeal) {
            views.setInt(
                R.id.run_widget_root,
                "setBackgroundResource",
                R.drawable.klik_meal_widget_background
            )
            views.setImageViewResource(
                R.id.challenge_widget_mascot,
                R.drawable.klik_meal_widget_mascot
            )
            views.setTextColor(R.id.run_widget_distance, Color.parseColor("#111827"))
            views.setTextColor(R.id.run_widget_status, Color.parseColor("#1F2937"))
            if (wide) {
                views.setTextColor(R.id.run_widget_days, Color.parseColor("#111827"))
                views.setTextColor(R.id.run_widget_overall, Color.parseColor("#374151"))
            }
        } else {
            views.setInt(
                R.id.run_widget_root,
                "setBackgroundResource",
                R.drawable.run_your_way_widget_background
            )
            views.setImageViewResource(
                R.id.challenge_widget_mascot,
                R.drawable.run_your_way_widget_mascot
            )
            views.setTextColor(R.id.run_widget_distance, Color.WHITE)
            views.setTextColor(R.id.run_widget_status, Color.WHITE)
            if (wide) {
                views.setTextColor(R.id.run_widget_days, Color.WHITE)
                views.setTextColor(R.id.run_widget_overall, Color.parseColor("#E8F5E9"))
            }
        }

        val isV2 = data.optInt("schemaVersion", 1) >= 2
        val duration = data.optInt("totalDays", data.optInt("duration", if (isMeal) 30 else 10))
            .coerceAtLeast(1)
        val recordedDays = data.optJSONArray("recordedDays")
        val completed = (0 until (recordedDays?.length() ?: 0))
            .mapNotNull { recordedDays?.optInt(it) }
            .toSet()

        val progress = data.optInt("progress", 0).coerceIn(0, 100)
        val streakDays = data.optInt("streakDays", 0).coerceAtLeast(0)
        val currentDay = if (isV2) {
            data.optInt("currentDay", 1).coerceIn(1, duration)
        } else {
            val start = runCatching { LocalDate.parse(data.optString("startDate")) }.getOrNull()
            val elapsedDay = if (start == null) 1
                else (ChronoUnit.DAYS.between(start, LocalDate.now()) + 1).coerceAtLeast(1).toInt()
            elapsedDay.coerceIn(1, duration)
        }

        val fallbackTitle = if (isMeal) {
            context.getString(R.string.klik_meal_widget_name)
        } else {
            context.getString(R.string.run_your_way_widget_name)
        }
        val heading = if (isV2 && data.optString("heading").isNotEmpty()) {
            data.optString("heading")
        } else if (completed.isNotEmpty() || data.optString("startDate").isNotEmpty()) {
            "${completed.size} / $duration days"
        } else {
            fallbackTitle
        }

        val status = if (isV2 && data.optString("supportingText").isNotEmpty()) {
            data.optString("supportingText")
        } else if (isMeal) {
            context.getString(R.string.klik_meal_widget_start)
        } else {
            context.getString(R.string.run_your_way_widget_start)
        }

        views.setTextViewText(R.id.run_widget_distance, heading)
        views.setTextViewText(R.id.run_widget_status, status)
        if (!wide) {
            if (isMeal) {
                views.setViewVisibility(R.id.run_widget_progress, View.GONE)
                views.setViewVisibility(R.id.meal_widget_progress, View.VISIBLE)
                views.setProgressBar(R.id.meal_widget_progress, 100, progress, false)
            } else {
                views.setViewVisibility(R.id.meal_widget_progress, View.GONE)
                views.setViewVisibility(R.id.run_widget_progress, View.VISIBLE)
                views.setProgressBar(R.id.run_widget_progress, 100, progress, false)
            }
        }

        // Show flame ONLY when genuine streakDays > 0.
        views.setViewVisibility(
            R.id.run_widget_flame,
            if (streakDays > 0) View.VISIBLE else View.GONE
        )
        val footerText = when {
            streakDays > 0 && wide -> "Day $currentDay of $duration · $streakDays-day streak"
            streakDays > 0 -> "$streakDays-day streak"
            wide -> "Day $currentDay of $duration"
            else -> "Day $currentDay/$duration"
        }
        views.setTextViewText(R.id.run_widget_days, footerText)

        if (wide) {
            val overallSummary = data.optString("overallSummaryText")
            if (overallSummary.isNotEmpty()) {
                views.setTextViewText(R.id.run_widget_overall, overallSummary)
                views.setViewVisibility(R.id.run_widget_overall, View.VISIBLE)
            } else {
                views.setViewVisibility(R.id.run_widget_overall, View.GONE)
            }

            if (isMeal) {
                views.setViewVisibility(R.id.meal_widget_cta, View.VISIBLE)
                val cameraIntent = HomeWidgetLaunchIntent.getActivity(
                    context,
                    MainActivity::class.java,
                    Uri.parse("healthtribe://camera")
                )
                views.setOnClickPendingIntent(R.id.meal_widget_cta, cameraIntent)
            } else {
                views.setViewVisibility(R.id.meal_widget_cta, View.GONE)
            }

            views.removeAllViews(R.id.run_widget_markers)
            val count = minOf(duration, 7)
            val first = (currentDay - 2).coerceIn(1, (duration - count + 1).coerceAtLeast(1))
            val last = first + count - 1
            val markerActiveColor = if (isMeal) Color.parseColor("#111827") else Color.WHITE
            val markerMutedColor = if (isMeal) Color.parseColor("#4B5563") else Color.parseColor("#E8F5E9")

            // Hide separate trophy TextView since the final milestone renders the trophy on the track.
            views.setViewVisibility(R.id.run_widget_trophy, View.GONE)

            for (day in first..last) {
                val marker = RemoteViews(context.packageName, R.layout.run_your_way_widget_day)
                val isDone = day in completed
                val isCurrent = day == currentDay
                val isReached = isDone || day <= currentDay
                val isFirst = day == first
                val isLast = day == last

                val trackRes = when {
                    isReached && isFirst -> R.drawable.widget_track_done_start
                    isReached && isLast -> R.drawable.widget_track_done_end
                    isReached -> R.drawable.widget_track_done
                    !isReached && isFirst -> R.drawable.widget_track_todo_start
                    !isReached && isLast -> R.drawable.widget_track_todo_end
                    else -> R.drawable.widget_track_todo
                }
                marker.setImageViewResource(R.id.run_widget_marker_track, trackRes)

                if (isCurrent && !isLast) {
                    marker.setViewVisibility(R.id.run_widget_marker_icon, View.GONE)
                    marker.setViewVisibility(R.id.run_widget_marker_icon_current, View.VISIBLE)
                } else {
                    marker.setViewVisibility(R.id.run_widget_marker_icon_current, View.GONE)
                    marker.setViewVisibility(R.id.run_widget_marker_icon, View.VISIBLE)
                    val iconRes = when {
                        isLast && !isDone -> R.drawable.widget_milestone_trophy
                        isDone -> R.drawable.widget_milestone_coin
                        else -> R.drawable.widget_milestone_upcoming
                    }
                    marker.setImageViewResource(R.id.run_widget_marker_icon, iconRes)
                }

                marker.setTextViewText(R.id.run_widget_marker, day.toString())
                marker.setTextColor(
                    R.id.run_widget_marker,
                    if (isDone || isCurrent) markerActiveColor else markerMutedColor
                )
                views.addView(R.id.run_widget_markers, marker)
            }
        }

        val defaultUri = if (isMeal) {
            "healthtribe://challenges?id=local_klik_your_meal"
        } else {
            "healthtribe://challenges?id=local_run_your_way"
        }
        val targetUri = data.optString("ctaAction").ifEmpty { defaultUri }
        val launchIntent = HomeWidgetLaunchIntent.getActivity(
            context,
            MainActivity::class.java,
            Uri.parse(targetUri)
        )
        views.setOnClickPendingIntent(R.id.run_widget_root, launchIntent)
        manager.updateAppWidget(widgetId, views)
    }
}
