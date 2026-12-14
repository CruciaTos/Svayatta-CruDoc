package com.crudoc.app

import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import java.io.File

/** Sends a picture and text straight into one WhatsApp chat. */
object WhatsAppShare {
    fun shareImageToChat(context: Context, path: String, phone: String, text: String): Boolean {
        val file = File(path)
        if (!file.exists()) return false
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.waqr", file)
        for (pkg in listOf("com.whatsapp", "com.whatsapp.w4b")) {
            try {
                context.packageManager.getPackageInfo(pkg, 0)
            } catch (e: Exception) {
                continue
            }
            return try {
                val intent = Intent(Intent.ACTION_SEND)
                    .setType("image/png")
                    .putExtra(Intent.EXTRA_STREAM, uri)
                    .putExtra(Intent.EXTRA_TEXT, text)
                    .putExtra("jid", "$phone@s.whatsapp.net")
                    .setPackage(pkg)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
                true
            } catch (e: Exception) {
                false
            }
        }
        return false
    }
}
