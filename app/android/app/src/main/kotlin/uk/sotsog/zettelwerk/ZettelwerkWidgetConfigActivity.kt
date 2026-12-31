package uk.sotsog.zettelwerk

import android.app.Activity
import android.app.AlertDialog
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Bundle

class ZettelwerkWidgetConfigActivity : Activity() {
    private var appWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setResult(RESULT_CANCELED)

        appWidgetId = intent?.extras?.getInt(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID
        ) ?: AppWidgetManager.INVALID_APPWIDGET_ID

        if (appWidgetId == AppWidgetManager.INVALID_APPWIDGET_ID) {
            finish()
            return
        }

        val options = arrayOf(
            "📌  Angepinnte Notizen",
            "☑  Offene ToDos",
            "📝  Eine bestimmte Notiz auswählen"
        )

        AlertDialog.Builder(this)
            .setTitle("Zettelwerk-Widget einrichten")
            .setItems(options) { _, which ->
                when (which) {
                    0 -> saveAndFinish(ZettelwerkWidgetProvider.MODE_PINNED, null)
                    1 -> saveAndFinish(ZettelwerkWidgetProvider.MODE_TODOS, null)
                    2 -> showNotePicker()
                }
            }
            .setOnCancelListener { finish() }
            .show()
    }

    private fun showNotePicker() {
        val notes = mutableListOf<Pair<String, String>>()
        val db = ZettelwerkWidgetProvider.openDbReadOnly(this)
        if (db != null) {
            try {
                val cursor = db.rawQuery(
                    "SELECT id, title FROM notes WHERE deleted_at IS NULL ORDER BY is_pinned DESC, sort_order ASC, updated_at DESC LIMIT 60",
                    null
                )
                cursor.use {
                    while (it.moveToNext()) {
                        val id = it.getString(0)
                        val title = it.getString(1).ifBlank { "Unbenannte Notiz" }
                        notes.add(id to title)
                    }
                }
            } finally {
                db.close()
            }
        }

        if (notes.isEmpty()) {
            AlertDialog.Builder(this)
                .setTitle("Keine Notizen vorhanden")
                .setMessage("Lege zuerst eine Notiz in Zettelwerk an.")
                .setPositiveButton("OK") { _, _ -> finish() }
                .setOnCancelListener { finish() }
                .show()
            return
        }

        val titles = notes.map { it.second }.toTypedArray()
        AlertDialog.Builder(this)
            .setTitle("Notiz für Widget wählen")
            .setItems(titles) { _, index ->
                saveAndFinish(ZettelwerkWidgetProvider.MODE_SINGLE, notes[index].first)
            }
            .setOnCancelListener { finish() }
            .show()
    }

    private fun saveAndFinish(mode: String, noteId: String?) {
        val prefs = getSharedPreferences(ZettelwerkWidgetProvider.PREFS_NAME, Context.MODE_PRIVATE).edit()
        prefs.putString("mode_$appWidgetId", mode)
        if (noteId != null) {
            prefs.putString("note_id_$appWidgetId", noteId)
        } else {
            prefs.remove("note_id_$appWidgetId")
        }
        prefs.apply()

        val manager = AppWidgetManager.getInstance(this)
        ZettelwerkWidgetProvider.updateWidget(this, manager, appWidgetId)

        val result = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
        setResult(RESULT_OK, result)
        finish()
    }
}
