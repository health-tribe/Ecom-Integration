package com.healthtribe.app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject

class NutritionWidgetProvider : HomeWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        val streakJson = runCatching {
            JSONObject(widgetData.getString("challenge_streak_widget_v1", "{}") ?: "{}")
        }.getOrDefault(JSONObject())
        val isMealChallenge = streakJson.optString("activityUnit") == "meals"
        val headline = if (isMealChallenge) {
            streakJson.optString("headline", "Snap or log meal")
        } else {
            "Snap or log meal"
        }
        val subtext = if (isMealChallenge) {
            streakJson.optString("subtext", "KLIK Your Meal")
        } else {
            "KLIK Your Meal"
        }

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.nutrition_widget_layout).apply {
                setTextViewText(R.id.tv_widget_prompt, headline)
                setTextViewText(R.id.tv_widget_subtext, subtext)

                // Pending intent for camera / snap action
                val cameraIntent = HomeWidgetLaunchIntent.getActivity(
                    context,
                    MainActivity::class.java,
                    Uri.parse("healthtribe://camera")
                )
                setOnClickPendingIntent(R.id.btn_snap_action, cameraIntent)
                setOnClickPendingIntent(R.id.iv_camera_button, cameraIntent)

                // Pending intent for voice / speak action
                val voiceIntent = HomeWidgetLaunchIntent.getActivity(
                    context,
                    MainActivity::class.java,
                    Uri.parse("healthtribe://voice")
                )
                setOnClickPendingIntent(R.id.btn_speak_action, voiceIntent)
                setOnClickPendingIntent(R.id.iv_mic_button, voiceIntent)

                // Widget root background fallback
                setOnClickPendingIntent(
                    R.id.widget_root,
                    cameraIntent
                )
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
