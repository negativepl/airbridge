package com.airbridge.pairing

import org.json.JSONException
import org.json.JSONObject
import java.util.Base64

/** What the Mac's pairing QR code carries. */
data class PairingPayload(
    val host: String,
    val port: Int,
    val publicKey: String,
    val pairingToken: String,
    val protocolVersion: Int,
    /** SHA-256 hex of the Mac's TLS certificate DER. Empty = Mac app too old
     *  (no TLS support) — pairing is refused; both apps must ship together. */
    val certFingerprint: String
) {
    companion object {
        /** Null when [raw] is some other QR code, which the scanner passes over. */
        fun parse(raw: String): PairingPayload? = try {
            val json = JSONObject(raw)
            PairingPayload(
                host = json.getString("host"),
                port = json.getInt("port"),
                publicKey = json.getString("public_key"),
                pairingToken = json.getString("pairing_token"),
                protocolVersion = json.getInt("protocol_version"),
                certFingerprint = json.optString("cert_fingerprint", "")
            ).takeIf { it.port in 1..65535 && Base64.getDecoder().decode(it.publicKey).size == 32 }
        } catch (_: JSONException) {
            null
        } catch (_: IllegalArgumentException) {
            null // the key is not base64
        }
    }
}
