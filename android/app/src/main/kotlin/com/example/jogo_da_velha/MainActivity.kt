package com.example.jogo_da_velha

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val CHANNEL = "com.example.jogo_da_velha/update"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "installApk") {
                val filePath = call.argument<String>("filePath")
                if (filePath == null) {
                    result.error("FILE_NOT_FOUND", "Arquivo não encontrado", null)
                } else {
                    installApk(filePath, result)
                }
            } else {
                result.notImplemented()
            }
        }
    }

    private fun installApk(filePath: String, result: MethodChannel.Result) {
        val file = java.io.File(filePath)
        if (!file.exists()) {
            result.error("FILE_NOT_FOUND", "Arquivo não encontrado: $filePath", null)
            return
        }

        val apkUri: Uri = FileProvider.getUriForFile(
            this@MainActivity,
            "com.example.jogo_da_velha.fileprovider",
            file
        )

        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_NEW_TASK
        }

        if (intent.resolveActivity(packageManager) != null) {
            startActivity(intent)
            result.success(true)
        } else {
            result.error("NO_INSTALLER", "Nenhum instalador de aplicativos encontrado", null)
        }
    }
}
