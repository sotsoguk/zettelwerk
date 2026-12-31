package uk.sotsog.zettelwerk

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val channelName = "uk.sotsog.zettelwerk/share"
    private var methodChannel: MethodChannel? = null
    private var pendingPayload: Map<String, String?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractSharePayload(intent)?.let { pendingPayload = it }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedPayload" -> {
                    val payload = pendingPayload
                    pendingPayload = null
                    result.success(payload)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.sotsog.zettelwerk/widget")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "refreshWidgets" -> {
                        ZettelwerkWidgetProvider.refreshAll(applicationContext)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = extractSharePayload(intent) ?: return
        if (methodChannel != null) {
            methodChannel?.invokeMethod("onSharedPayload", payload)
        } else {
            pendingPayload = payload
        }
    }

    private fun extractSharePayload(intent: Intent?): Map<String, String?>? {
        if (intent?.action != Intent.ACTION_SEND) return null
        val type = intent.type ?: return null

        if (type.startsWith("text/")) {
            val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
            val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim()
            if (text.isNullOrEmpty() && subject.isNullOrEmpty()) return null
            return mapOf(
                "text" to text,
                "subject" to subject,
                "imagePath" to null
            )
        }

        if (type.startsWith("image/")) {
            val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (uri != null) {
                val copied = copyUriToCache(uri)
                if (copied != null) {
                    return mapOf(
                        "text" to intent.getStringExtra(Intent.EXTRA_TEXT)?.trim(),
                        "subject" to intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim(),
                        "imagePath" to copied
                    )
                }
            }
        }
        return null
    }

    private fun copyUriToCache(uri: Uri): String? {
        return try {
            val outFile = File(cacheDir, "shared_${UUID.randomUUID()}.img")
            contentResolver.openInputStream(uri)?.use { input ->
                outFile.outputStream().use { output ->
                    input.copyTo(output)
                }
            }
            outFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }
}
