package com.airbridge.security

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.edit
import java.security.KeyStore
import java.util.UUID
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

class KeyManager(context: Context) {

    companion object {
        /** Several KeyManagers exist at once (service, pairing, screen sharing); one key pair. */
        private val keyLock = Any()

        private const val MASTER_KEY_ALIAS = "airbridge_master_key"
        private const val PREF_ENC = "private_key_enc"
        private const val PREF_PLAINTEXT = "private_key_base64" // legacy

        /** SHA-256 hex fingerprint of a base64-encoded raw public key. */
        fun fingerprintOf(publicKeyBase64: String): String {
            val keyBytes = Base64.decode(publicKeyBase64, Base64.NO_WRAP)
            val digest = java.security.MessageDigest.getInstance("SHA-256")
            return digest.digest(keyBytes).joinToString("") { "%02x".format(it) }
        }
    }

    private val prefs: SharedPreferences =
        context.getSharedPreferences("airbridge_keys", Context.MODE_PRIVATE)

    fun getOrCreateDeviceId(): String {
        val existing = prefs.getString("device_id", null)
        if (existing != null) return existing
        val newId = UUID.randomUUID().toString()
        prefs.edit { putString("device_id", newId) }
        return newId
    }

    fun getOrCreatePublicKey(): String = synchronized(keyLock) {
        prefs.getString("public_key_base64", null) ?: generateKeyPair()
    }

    fun getRawPublicKeyBytes(): ByteArray =
        Ed25519.rawPublicKey(Base64.decode(getOrCreatePublicKey(), Base64.NO_WRAP))

    fun getRawPublicKeyBase64(): String {
        return Base64.encodeToString(getRawPublicKeyBytes(), Base64.NO_WRAP)
    }

    fun getPublicKeyFingerprint(): String = fingerprintOf(getRawPublicKeyBase64())

    fun sign(data: ByteArray): String {
        val seed = Ed25519.seedFromPkcs8(loadPrivateKeyBytes())
        return Base64.encodeToString(Ed25519.sign(seed, data), Base64.NO_WRAP)
    }

    private fun masterKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getEntry(MASTER_KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                MASTER_KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    /** One-time migration: encrypt a legacy plaintext private key, drop the plaintext. */
    private fun migratePrivateKeyIfNeeded(masterKey: SecretKey) {
        val plaintext = prefs.getString(PREF_PLAINTEXT, null) ?: return
        val blob = KeyCrypto.encrypt(masterKey, Base64.decode(plaintext, Base64.NO_WRAP))
        prefs.edit {
            putString(PREF_ENC, Base64.encodeToString(blob, Base64.NO_WRAP))
            remove(PREF_PLAINTEXT)
        }
    }

    private fun loadPrivateKeyBytes(): ByteArray {
        val mk = masterKey()
        migratePrivateKeyIfNeeded(mk)
        val enc = prefs.getString(PREF_ENC, null) ?: throw IllegalStateException("No private key")
        return try {
            KeyCrypto.decrypt(mk, Base64.decode(enc, Base64.NO_WRAP))
        } catch (e: javax.crypto.AEADBadTagException) {
            throw IllegalStateException("Private key blob corrupted or master key changed", e)
        }
    }

    /** Creates and stores the key pair; returns the public key as stored (X.509, base64). */
    private fun generateKeyPair(): String {
        val seed = Ed25519.generateSeed()
        val pubBase64 = Base64.encodeToString(Ed25519.x509(Ed25519.publicKeyOf(seed)), Base64.NO_WRAP)
        val privBlob = KeyCrypto.encrypt(masterKey(), Ed25519.pkcs8(seed))
        prefs.edit {
            putString("public_key_base64", pubBase64)
            putString(PREF_ENC, Base64.encodeToString(privBlob, Base64.NO_WRAP))
        }
        return pubBase64
    }
}
