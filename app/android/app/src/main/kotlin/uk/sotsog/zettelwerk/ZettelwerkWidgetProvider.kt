package uk.sotsog.zettelwerk

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.io.File

class ZettelwerkWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
        for (id in appWidgetIds) {
            prefs.remove("mode_$id")
            prefs.remove("note_id_$id")
        }
        prefs.apply()
    }

    companion object {
        const val PREFS_NAME = "zettelwerk_widgets"
        const val MODE_PINNED = "pinned"
        const val MODE_TODOS = "todos"
        const val MODE_SINGLE = "single"

        private val ITEM_IDS = intArrayOf(
            R.id.widget_item_0,
            R.id.widget_item_1,
            R.id.widget_item_2,
            R.id.widget_item_3,
            R.id.widget_item_4,
            R.id.widget_item_5,
        )

        fun refreshAll(context: Context) {
            val mgr = AppWidgetManager.getInstance(context)
            val ids = mgr.getAppWidgetIds(ComponentName(context, ZettelwerkWidgetProvider::class.java))
            if (ids.isEmpty()) return
            for (id in ids) {
                updateWidget(context, mgr, id)
            }
        }

        fun openDbReadOnly(context: Context): SQLiteDatabase? {
            val dbFile = File(context.getDatabasePath("zettelwerk.db").path)
            if (!dbFile.exists()) return null
            return try {
                SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY)
            } catch (_: Exception) {
                null
            }
        }

        fun updateWidget(context: Context, manager: AppWidgetManager, appWidgetId: Int) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val mode = prefs.getString("mode_$appWidgetId", MODE_PINNED) ?: MODE_PINNED
            val targetNoteId = prefs.getString("note_id_$appWidgetId", null)

            val views = RemoteViews(context.packageName, R.layout.zettelwerk_widget)

            // "+" button opens new note
            views.setOnClickPendingIntent(
                R.id.widget_btn_new,
                createDeepLinkIntent(context, "zettelwerk://new", appWidgetId * 100 + 99)
            )
            views.setOnClickPendingIntent(
                R.id.widget_title,
                createLaunchIntent(context, appWidgetId * 100 + 98)
            )

            // Hide all rows initially
            for (itemId in ITEM_IDS) {
                views.setViewVisibility(itemId, View.GONE)
            }
            views.setViewVisibility(R.id.widget_empty, View.GONE)

            val db = openDbReadOnly(context)
            val entries = mutableListOf<Pair<String, String?>>() // displayLine -> noteId
            var header = "Zettelwerk"

            if (db != null) {
                try {
                    when (mode) {
                        MODE_PINNED -> {
                            header = "Angepinnte Notizen"
                            val cursor = db.rawQuery(
                                "SELECT id, title FROM notes WHERE deleted_at IS NULL AND is_pinned = 1 ORDER BY sort_order ASC, updated_at DESC LIMIT 6",
                                null
                            )
                            cursor.use {
                                while (it.moveToNext()) {
                                    val id = it.getString(0)
                                    val title = it.getString(1).ifBlank { "Unbenannte Notiz" }
                                    entries.add("📌  $title" to id)
                                }
                            }
                        }

                        MODE_TODOS -> {
                            header = "Offene ToDos"
                            val cursor = db.rawQuery(
                                "SELECT id, title, content_json FROM notes WHERE deleted_at IS NULL ORDER BY is_pinned DESC, updated_at DESC LIMIT 40",
                                null
                            )
                            cursor.use {
                                while (it.moveToNext() && entries.size < ITEM_IDS.size) {
                                    val id = it.getString(0)
                                    val contentJson = it.getString(2) ?: continue
                                    val todos = extractOpenTodos(contentJson)
                                    for (todo in todos) {
                                        if (entries.size >= ITEM_IDS.size) break
                                        entries.add("☐  $todo" to id)
                                    }
                                }
                            }
                        }

                        MODE_SINGLE -> {
                            if (targetNoteId != null) {
                                val cursor = db.rawQuery(
                                    "SELECT id, title, content_json, plain_text FROM notes WHERE id = ? AND deleted_at IS NULL LIMIT 1",
                                    arrayOf(targetNoteId)
                                )
                                cursor.use {
                                    if (it.moveToFirst()) {
                                        val id = it.getString(0)
                                        header = it.getString(1).ifBlank { "Notiz" }
                                        val contentJson = it.getString(2) ?: ""
                                        val lines = extractPreviewLines(contentJson, it.getString(3) ?: "")
                                        for (line in lines.take(ITEM_IDS.size)) {
                                            entries.add(line to id)
                                        }
                                        views.setOnClickPendingIntent(
                                            R.id.widget_title,
                                            createDeepLinkIntent(context, "zettelwerk://note/$id", appWidgetId * 100 + 97)
                                        )
                                    } else {
                                        header = "Notiz nicht gefunden"
                                    }
                                }
                            } else {
                                header = "Notiz"
                            }
                        }
                    }
                } catch (_: Exception) {
                    // Fallback gracefully
                } finally {
                    db.close()
                }
            }

            views.setTextViewText(R.id.widget_title, header)

            if (entries.isEmpty()) {
                views.setViewVisibility(R.id.widget_empty, View.VISIBLE)
                views.setTextViewText(
                    R.id.widget_empty,
                    when (mode) {
                        MODE_PINNED -> "Keine angepinnten Notizen"
                        MODE_TODOS -> "Alle ToDos erledigt!"
                        else -> "Notiz ist leer"
                    }
                )
            } else {
                for (i in entries.indices.take(ITEM_IDS.size)) {
                    val (label, noteId) = entries[i]
                    val viewId = ITEM_IDS[i]
                    views.setViewVisibility(viewId, View.VISIBLE)
                    views.setTextViewText(viewId, label)
                    if (noteId != null) {
                        views.setOnClickPendingIntent(
                            viewId,
                            createDeepLinkIntent(context, "zettelwerk://note/$noteId", appWidgetId * 100 + i)
                        )
                    }
                }
            }

            manager.updateAppWidget(appWidgetId, views)
        }

        private fun extractOpenTodos(contentJson: String): List<String> {
            val result = mutableListOf<String>()
            try {
                val blocks = JSONObject(contentJson).optJSONArray("blocks") ?: return result
                for (i in 0 until blocks.length()) {
                    val b = blocks.optJSONObject(i) ?: continue
                    if (b.optString("type") == "todo" && !b.optBoolean("checked", false)) {
                        val text = b.optString("text", "").trim()
                        if (text.isNotEmpty()) result.add(text)
                    }
                }
            } catch (_: Exception) {}
            return result
        }

        private fun extractPreviewLines(contentJson: String, plainFallback: String): List<String> {
            val result = mutableListOf<String>()
            try {
                val blocks = JSONObject(contentJson).optJSONArray("blocks")
                if (blocks != null) {
                    for (i in 0 until blocks.length()) {
                        val b = blocks.optJSONObject(i) ?: continue
                        val type = b.optString("type", "paragraph")
                        val text = b.optString("text", "").trim()
                        when (type) {
                            "todo" -> {
                                if (text.isNotEmpty()) {
                                    val mark = if (b.optBoolean("checked", false)) "☑" else "☐"
                                    result.add("$mark  $text")
                                }
                            }
                            "bullet" -> if (text.isNotEmpty()) result.add("•  $text")
                            "numbered" -> if (text.isNotEmpty()) result.add("▸  $text")
                            else -> if (text.isNotEmpty()) result.add(text)
                        }
                    }
                }
            } catch (_: Exception) {}
            if (result.isEmpty() && plainFallback.isNotBlank()) {
                return plainFallback.lines().map { it.trim() }.filter { it.isNotEmpty() }
            }
            return result
        }

        private fun createDeepLinkIntent(context: Context, uri: String, reqCode: Int): PendingIntent {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri)).apply {
                setPackage(context.packageName)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            return PendingIntent.getActivity(
                context,
                reqCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun createLaunchIntent(context: Context, reqCode: Int): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            return PendingIntent.getActivity(
                context,
                reqCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
    }
}
