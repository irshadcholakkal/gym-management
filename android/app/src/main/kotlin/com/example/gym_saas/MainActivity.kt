package com.example.gym_saas

import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gympro/whatsapp")
            .setMethodCallHandler { call, result ->
                if (call.method != "sendFile") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                result.success(
                    try {
                        sendFileToWhatsApp(
                            call.argument<String>("path") ?: "",
                            call.argument<String>("phone") ?: "",
                            call.argument<String>("text") ?: "",
                        )
                    } catch (_: Exception) {
                        false
                    }
                )
            }
    }

    /**
     * Opens the member's chat in WhatsApp (or WhatsApp Business) with the PDF
     * attached and [text] as its caption, skipping the share sheet and the
     * contact picker. Returns false when neither app is installed.
     */
    private fun sendFileToWhatsApp(path: String, phone: String, text: String): Boolean {
        val file = File(path)
        if (!file.isFile || phone.isEmpty()) return false
        val uri = FileProvider.getUriForFile(this, "$packageName.documents", file)
        for (app in listOf("com.whatsapp", "com.whatsapp.w4b")) {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "application/pdf"
                setPackage(app)
                putExtra(Intent.EXTRA_STREAM, uri)
                if (text.isNotEmpty()) putExtra(Intent.EXTRA_TEXT, text)
                // WhatsApp opens this chat directly instead of its contact picker.
                putExtra("jid", "$phone@s.whatsapp.net")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (intent.resolveActivity(packageManager) != null) {
                startActivity(intent)
                return true
            }
        }
        return false
    }
}
