package com.crudoc.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * What the home-screen widgets draw, as the app last handed it over.
 *
 * It holds patient names, so it is encrypted with a key that never leaves the
 * Android Keystore, in a folder that is never backed up. Anything that goes
 * wrong reading it means "no data": the widgets then ask to sign in.
 */
object CruWidgetStore {
    private const val FILE = "widgets.bin"
    private const val KEY = "crudoc_widgets"
    private const val CIPHER = "AES/GCM/NoPadding"
    private const val IV_BYTES = 12

    private fun file(ctx: Context) = File(ctx.noBackupFilesDir, FILE)

    /** Written beside the real file and renamed, so a reader never sees half. */
    fun write(ctx: Context, json: String) {
        try {
            val cipher = Cipher.getInstance(CIPHER)
            cipher.init(Cipher.ENCRYPT_MODE, key())
            val tmp = File(ctx.noBackupFilesDir, "$FILE.tmp")
            tmp.writeBytes(cipher.iv + cipher.doFinal(json.toByteArray()))
            if (!tmp.renameTo(file(ctx))) delete(ctx)
        } catch (e: Exception) {
            // Old numbers must not outlive a failed update.
            delete(ctx)
        }
    }

    fun delete(ctx: Context) {
        file(ctx).delete()
        File(ctx.noBackupFilesDir, "$FILE.tmp").delete()
    }

    fun read(ctx: Context): WidgetData? = try {
        val bytes = file(ctx).readBytes()
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV_BYTES))
        WidgetData.parse(String(cipher.doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES)))
    } catch (e: Exception) {
        null
    }

    @Synchronized
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEY, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(KEY, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return generator.generateKey()
    }
}

/** One visit in the schedule. */
data class WidgetRow(
    val id: String,
    val at: Long,
    val name: String,
    val detail: String?,
    /** now, waiting, booked, skipped, done or missed. */
    val state: String,
    val since: Long?,
    val patientId: String?,
    val phone: String?,
    val maps: String?,
) {
    val open get() = state == "now" || state == "waiting" || state == "booked" || state == "skipped"
}

/** Money collected on [day], with the seven days ending there. */
data class WidgetMoney(
    val day: String,
    val today: Double,
    val lastWeek: Double,
    val days: List<Pair<String, Double>>,
)

data class WidgetData(
    val updatedAt: Long,
    val schedule: Boolean,
    val money: WidgetMoney?,
    val nextId: String?,
    val rows: List<WidgetRow>,
    /** (id, label) pairs. */
    val actions: List<Pair<String, String>>,
) {
    companion object {
        fun parse(json: String): WidgetData {
            val o = JSONObject(json)
            return WidgetData(
                updatedAt = o.optLong("updatedAt"),
                schedule = o.optBoolean("schedule"),
                money = o.optJSONObject("money")?.let { m ->
                    WidgetMoney(
                        day = m.getString("day"),
                        today = m.optDouble("today", 0.0),
                        lastWeek = m.optDouble("lastWeek", 0.0),
                        days = objects(m.optJSONArray("days")).map { it.getString("day") to it.optDouble("amount", 0.0) },
                    )
                },
                nextId = o.text("nextId"),
                rows = objects(o.optJSONArray("rows")).map {
                    WidgetRow(
                        id = it.getString("id"),
                        at = it.getLong("at"),
                        name = it.optString("name"),
                        detail = it.text("detail"),
                        state = it.optString("state"),
                        since = if (it.isNull("since")) null else it.getLong("since"),
                        patientId = it.text("patientId"),
                        phone = it.text("phone"),
                        maps = it.text("maps"),
                    )
                },
                actions = objects(o.optJSONArray("actions")).map { it.getString("id") to it.getString("label") },
            )
        }

        private fun objects(a: JSONArray?): List<JSONObject> =
            if (a == null) emptyList() else List(a.length()) { a.getJSONObject(it) }

        /** org.json turns a JSON null into the word "null"; this does not. */
        private fun JSONObject.text(key: String): String? =
            if (isNull(key)) null else optString(key).ifBlank { null }
    }
}
