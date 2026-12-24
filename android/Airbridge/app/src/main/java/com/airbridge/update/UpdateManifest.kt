package com.airbridge.update

import com.airbridge.security.Ed25519
import org.json.JSONObject
import java.util.Base64

/**
 * The update manifest published by release.sh. The signature covers the RAW
 * manifest bytes — always call [verifySignature] before [parse].
 */
data class UpdateManifest(
    val version: String,
    val versionCode: Int,
    val publishedAt: String,
    val android: Asset,
    val changelogPl: List<String>,
    val changelogEn: List<String>
) {
    data class Asset(val url: String, val sha256: String, val size: Long)

    fun isNewerThan(installedVersionCode: Int): Boolean = versionCode > installedVersionCode

    companion object {
        fun parse(json: String): UpdateManifest {
            val o = JSONObject(json)
            val a = o.getJSONObject("android")
            val ch = o.getJSONObject("changelog")
            fun list(key: String): List<String> {
                val arr = ch.getJSONArray(key)
                return (0 until arr.length()).map { arr.getString(it) }
            }
            return UpdateManifest(
                version = o.getString("version"),
                versionCode = o.getInt("versionCode"),
                publishedAt = o.getString("publishedAt"),
                android = Asset(a.getString("url"), a.getString("sha256"), a.getLong("size")),
                changelogPl = list("pl"),
                changelogEn = list("en")
            )
        }

        fun verifySignature(
            manifestBytes: ByteArray,
            signatureBase64: String,
            publicKeyRawBase64: String
        ): Boolean = try {
            val decoder = Base64.getDecoder()
            Ed25519.verify(decoder.decode(publicKeyRawBase64), manifestBytes, decoder.decode(signatureBase64))
        } catch (_: Exception) {
            false
        }
    }
}
