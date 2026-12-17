package com.healthtribe.app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.content.res.ColorStateList
import android.graphics.BitmapFactory
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONArray
import java.io.File

class ChallengeWidgetProvider : HomeWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (appWidgetId in appWidgetIds) {
            updateAppWidget(context, appWidgetManager, appWidgetId, widgetData)
        }
    }

    companion object {
        private val DOT_VIEW_IDS = intArrayOf(
            R.id.dot_day_1,
            R.id.dot_day_2,
            R.id.dot_day_3,
            R.id.dot_day_4,
            R.id.dot_day_5,
            R.id.dot_day_6,
            R.id.dot_day_7
        )

        fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
            prefs: SharedPreferences
        ) {
            val views = RemoteViews(context.packageName, R.layout.challenge_widget_layout)

            val state = prefs.getString("step_widget_state", "before_joining") ?: "before_joining"
            val challengeId = prefs.getString("step_challenge_id", "") ?: ""
            val currentDay = prefs.getInt("step_current_day", 1)
            val progressPercent = prefs.getInt("step_progress_percent", 0)
            val dayFlagsJson = prefs.getString("step_day_flags_json", "[]") ?: "[]"

            // Text values
            val headline = prefs.getString("step_headline", "STEP CLUB") ?: "STEP CLUB"
            val subtext = prefs.getString("step_subtext", "Walk 7 days & win rewards") ?: ""
            val ctaLabel = prefs.getString("step_cta_label", "Join challenge") ?: "Join challenge"

            // Colors
            val bgColor = parseColorSafe(prefs.getString("step_bg_color", "#05A64B"), "#05A64B")
            val headlineColor = parseColorSafe(prefs.getString("step_headline_color", "#FFFFFF"), "#FFFFFF")
            val subtextColor = parseColorSafe(prefs.getString("step_subtext_color", "#E8F5E9"), "#E8F5E9")
            val progressFillColor = parseColorSafe(prefs.getString("step_progress_fill_color", "#FACC15"), "#FACC15")
            val progressTrackColor = parseColorSafe(prefs.getString("step_progress_track_color", "#6EE7B7"), "#6EE7B7")
            val ctaBgColor = parseColorSafe(prefs.getString("step_cta_bg_color", "#FFFFFF"), "#FFFFFF")
            val ctaTextColor = parseColorSafe(prefs.getString("step_cta_text_color", "#111827"), "#111827")
            val dotActiveColor = parseColorSafe(prefs.getString("step_dot_active_color", "#FACC15"), "#FACC15")
            val dotInactiveColor = parseColorSafe(prefs.getString("step_dot_inactive_color", "#6EE7B7"), "#6EE7B7")

            // Apply root card tint
            setTintSafe(views, R.id.widget_root_container, "setBackgroundTintList", bgColor)

            // Bind Headline & Subtext
            views.setTextViewText(R.id.tv_widget_headline, headline)
            views.setTextColor(R.id.tv_widget_headline, headlineColor)
            views.setTextViewText(R.id.tv_widget_subtext, subtext)
            views.setTextColor(R.id.tv_widget_subtext, subtextColor)

            // Bind Cached Mascot PNG (fallback to bundled kettlebell PNG if null/missing)
            val mascotPath = prefs.getString("step_mascot_path", "") ?: ""
            val mascotBitmap = decodeSampledBitmap(mascotPath, 256)
            if (mascotBitmap != null) {
                views.setImageViewBitmap(R.id.iv_widget_mascot, mascotBitmap)
            } else {
                views.setImageViewResource(R.id.iv_widget_mascot, R.drawable.kettlebell)
            }

            // Bind Optional Action Icon PNG (collapse cleanly if null/empty)
            val iconPath = prefs.getString("step_action_icon_path", "") ?: ""
            val iconBitmap = decodeSampledBitmap(iconPath, 64)
            if (iconBitmap != null) {
                views.setImageViewBitmap(R.id.iv_cta_icon, iconBitmap)
                views.setViewVisibility(R.id.iv_cta_icon, View.VISIBLE)
            } else if (state == "photo_due") {
                views.setImageViewResource(R.id.iv_cta_icon, android.R.drawable.ic_menu_camera)
                views.setViewVisibility(R.id.iv_cta_icon, View.VISIBLE)
            } else {
                views.setViewVisibility(R.id.iv_cta_icon, View.GONE)
            }

            // State-specific UI visibility
            when (state) {
                "before_joining" -> {
                    views.setViewVisibility(R.id.pb_step_progress, View.GONE)
                    views.setViewVisibility(R.id.ll_seven_day_dots, View.GONE)
                    views.setViewVisibility(R.id.ll_cta_pill, View.VISIBLE)
                    views.setTextViewText(R.id.tv_cta_label, ctaLabel)
                    views.setTextColor(R.id.tv_cta_label, ctaTextColor)
                    setTintSafe(views, R.id.ll_cta_pill, "setBackgroundTintList", ctaBgColor)
                }
                "in_progress" -> {
                    views.setViewVisibility(R.id.pb_step_progress, View.VISIBLE)
                    views.setProgressBar(R.id.pb_step_progress, 100, progressPercent, false)
                    setTintSafe(views, R.id.pb_step_progress, "setProgressTintList", progressFillColor)
                    setTintSafe(views, R.id.pb_step_progress, "setProgressBackgroundTintList", progressTrackColor)
                    views.setViewVisibility(R.id.ll_seven_day_dots, View.GONE)
                    views.setViewVisibility(R.id.ll_cta_pill, View.GONE)
                }
                "photo_due" -> {
                    views.setViewVisibility(R.id.pb_step_progress, View.GONE)
                    views.setViewVisibility(R.id.ll_seven_day_dots, View.GONE)
                    views.setViewVisibility(R.id.ll_cta_pill, View.VISIBLE)
                    views.setTextViewText(R.id.tv_cta_label, ctaLabel)
                    views.setTextColor(R.id.tv_cta_label, ctaTextColor)
                    setTintSafe(views, R.id.ll_cta_pill, "setBackgroundTintList", ctaBgColor)
                }
                "day_complete" -> {
                    views.setViewVisibility(R.id.pb_step_progress, View.GONE)
                    views.setViewVisibility(R.id.ll_cta_pill, View.GONE)
                    views.setViewVisibility(R.id.ll_seven_day_dots, View.VISIBLE)
                    bindSevenDayDots(views, dayFlagsJson, dotActiveColor, dotInactiveColor)
                }
            }

            // Deep-link Intent on tap (routes to photo upload when state == photo_due)
            val actionRoute = if (state == "photo_due") "post_photo" else "open_challenge"
            val deepLinkUri = Uri.parse(
                "healthtribe://challenges?id=$challengeId&action=$actionRoute&day=$currentDay"
            )
            val pendingIntent = HomeWidgetLaunchIntent.getActivity(
                context,
                MainActivity::class.java,
                deepLinkUri
            )
            views.setOnClickPendingIntent(R.id.widget_root_container, pendingIntent)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        private fun bindSevenDayDots(
            views: RemoteViews,
            dayFlagsJson: String,
            activeColor: Int,
            inactiveColor: Int
        ) {
            val array = try {
                JSONArray(dayFlagsJson)
            } catch (_: Exception) {
                JSONArray()
            }

            for (i in DOT_VIEW_IDS.indices) {
                val isCompleted = if (i < array.length()) array.optBoolean(i, false) else false
                val tint = if (isCompleted) activeColor else inactiveColor
                setTintSafe(views, DOT_VIEW_IDS[i], "setBackgroundTintList", tint)
            }
        }

        private fun setTintSafe(views: RemoteViews, viewId: Int, methodName: String, color: Int) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                views.setColorStateList(viewId, methodName, ColorStateList.valueOf(color))
            }
        }

        private fun decodeSampledBitmap(path: String, maxSize: Int): android.graphics.Bitmap? {
            if (path.isBlank() || !File(path).exists()) return null
            return try {
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, options)
                if (options.outWidth <= 0 || options.outHeight <= 0) return null
                var sample = 1
                while (maxOf(options.outWidth, options.outHeight) / sample > maxSize * 2) {
                    sample *= 2
                }
                options.inSampleSize = sample
                options.inJustDecodeBounds = false
                BitmapFactory.decodeFile(path, options)
            } catch (_: Exception) {
                null
            }
        }

        private fun parseColorSafe(hex: String?, fallback: String): Int {
            return try {
                Color.parseColor(hex ?: fallback)
            } catch (_: Exception) {
                Color.parseColor(fallback)
            }
        }
    }
}
