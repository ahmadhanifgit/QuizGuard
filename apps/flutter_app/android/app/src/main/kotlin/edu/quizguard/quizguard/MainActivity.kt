package edu.quizguard.quizguard

import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var exportResult: MethodChannel.Result? = null
    private var csv: String? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (requestCode != 7407) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val callback = exportResult ?: return
        val text = csv
        exportResult = null
        csv = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null || text == null) {
            callback.success(false)
            return
        }
        Thread {
            val ok = runCatching {
                requireNotNull(contentResolver.openOutputStream(uri)).use { it.write(text.toByteArray()) }
            }.isSuccess
            runOnUiThread {
                if (ok) callback.success(true) else callback.error("export", "Write failed", null)
            }
        }.start()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "quizguard/results")
            .setMethodCallHandler { call, result ->
                if (call.method != "save" || exportResult != null || call.arguments !is String) {
                    result.notImplemented()
                } else {
                    exportResult = result
                    csv = call.arguments as String
                    val intent = android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(android.content.Intent.CATEGORY_OPENABLE)
                        .setType("text/csv")
                        .putExtra(android.content.Intent.EXTRA_TITLE, "quiz-results.csv")
                    try {
                        startActivityForResult(intent, 7407)
                    } catch (e: android.content.ActivityNotFoundException) {
                        exportResult = null
                        csv = null
                        result.error("export", "No document picker", null)
                    }
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "quizguard/assessment")
            .setMethodCallHandler { call, result ->
                if (call.method != "secure" || call.arguments !is Boolean) {
                    result.notImplemented()
                } else {
                    val flag = WindowManager.LayoutParams.FLAG_SECURE
                    if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                    result.success(null)
                }
            }
    }
}
