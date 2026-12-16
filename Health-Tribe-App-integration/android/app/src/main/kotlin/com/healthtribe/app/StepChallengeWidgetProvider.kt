package com.healthtribe.app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject
import java.time.LocalDate
import java.time.ZoneId

class StepChallengeWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager,
                          appWidgetIds: IntArray, widgetData: SharedPreferences) {
        val data = runCatching { JSONObject(widgetData.getString("step_challenge_widget_v1", "{}") ?: "{}") }
            .getOrDefault(JSONObject())
        val state = data.optString("state", "join")
        val days = data.optJSONArray("markers")
        val completed = (0 until (days?.length() ?: 0)).map { days!!.optInt(it) }.toSet()
        val today = LocalDate.now(runCatching { ZoneId.of(data.optString("timezone")) }.getOrDefault(ZoneId.systemDefault()))
        val date = data.optString("date").take(10)
        val stale = state != "join" && completed.size < 7 && date.length == 10 && date != today.toString()
        val views = RemoteViews(context.packageName, R.layout.step_challenge_widget)
        val title = if (stale) "Waiting for step sync" else data.optString("title", "Step Club")
        val action = if (stale) "View challenge" else data.optString("action", "Explore challenges")
        val foreground = color(data, "text", Color.WHITE)
        views.setTextViewText(R.id.step_title, title)
        views.setTextColor(R.id.step_title, foreground)
        views.setTextViewText(R.id.step_action, action)
        views.setTextColor(R.id.step_action, color(data, "buttonText", foreground))
        views.setInt(R.id.step_action, "setBackgroundColor", color(data, "button", Color.TRANSPARENT))
        if (!data.isNull("background")) {
            views.setInt(R.id.step_card, "setBackgroundColor", color(data, "background", Color.rgb(52,124,246)))
        }
        views.setViewVisibility(R.id.step_bar, if (state == "progress" && !stale) View.VISIBLE else View.GONE)
        views.setProgressBar(R.id.step_bar, 100, data.optInt("percent"), false)
        if (android.os.Build.VERSION.SDK_INT >= 31) {
            views.setColorStateList(R.id.step_bar, "setProgressTintList",
                android.content.res.ColorStateList.valueOf(color(data, "accent", Color.YELLOW)))
        }
        views.setViewVisibility(R.id.step_days, if (state == "complete" && !stale) View.VISIBLE else View.GONE)
        views.setTextViewText(R.id.step_days, (1..7).joinToString(" ") { if (it in completed) "●" else "○" })
        views.setTextColor(R.id.step_days, color(data, "accent", Color.YELLOW))
        val art = bitmap(data.optString("imagePath"), 256)
        if (art == null) views.setImageViewResource(R.id.step_art, R.drawable.step_challenge_mascot)
        else views.setImageViewBitmap(R.id.step_art, art)
        val icon = bitmap(data.optString("iconPath"), 48)
        if (icon == null) views.setImageViewResource(R.id.step_icon,
            if (state == "photo_due" && !stale) android.R.drawable.ic_menu_camera else android.R.drawable.ic_menu_compass)
        else views.setImageViewBitmap(R.id.step_icon, icon)
        val uri = Uri.Builder().scheme("healthtribe").authority("step-challenge")
            .appendQueryParameter("id", data.optString("id"))
            .appendQueryParameter("photo", (state == "photo_due" && !stale).toString())
            .appendQueryParameter("day", if (state == "join") "" else "today").build()
        views.setOnClickPendingIntent(R.id.step_card,
            HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, uri))
        appWidgetIds.forEach { appWidgetManager.updateAppWidget(it, views) }
    }

    private fun color(data: JSONObject, key: String, fallback: Int): Int =
        runCatching { Color.parseColor(data.optString(key)) }.getOrDefault(fallback)

    private fun bitmap(path: String, size: Int): Bitmap? {
        if (path.isBlank()) return null
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, options)
        if (options.outWidth <= 0 || options.outHeight <= 0) return null
        var sample = 1
        while (maxOf(options.outWidth, options.outHeight) / sample > size * 2) sample *= 2
        options.inSampleSize = sample
        options.inJustDecodeBounds = false
        return BitmapFactory.decodeFile(path, options)
    }
}
