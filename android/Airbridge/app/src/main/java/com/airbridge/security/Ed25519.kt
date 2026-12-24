package com.airbridge.security

import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import java.security.SecureRandom

/**
 * Ed25519 carried by the app, the same on every Android version.
 *
 * `KeyPairGenerator`, `KeyFactory` and `Signature` from the system only have a
 * usable "Ed25519" from API 37, or earlier after a Google Play system update.
 * Older phones threw NoSuchAlgorithmException and could never pair, and on
 * API 35-36 `getInstance` succeeds with a provider that cannot use these keys,
 * so asking the system first is not a safe test either.
 *
 * Keys are stored in the encodings the system used (PKCS#8 and X.509), so
 * pairings made before this class existed keep working.
 */
object Ed25519 {
    const val KEY_BYTES = 32

    /** PKCS#8: version 0, algorithm 1.3.101.112, then the seed as a nested OCTET STRING. */
    private val PKCS8_PREFIX = byteArrayOf(
        0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20
    )
    private val X509_PREFIX = byteArrayOf(
        0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00
    )

    /** A new private key (the 32-byte seed). */
    fun generateSeed(): ByteArray = Ed25519PrivateKeyParameters(SecureRandom()).encoded

    fun publicKeyOf(seed: ByteArray): ByteArray =
        Ed25519PrivateKeyParameters(seed, 0).generatePublicKey().encoded

    fun sign(seed: ByteArray, data: ByteArray): ByteArray = Ed25519Signer().run {
        init(true, Ed25519PrivateKeyParameters(seed, 0))
        update(data, 0, data.size)
        generateSignature()
    }

    /** False for a wrong signature and for a malformed key or signature. */
    fun verify(rawPublicKey: ByteArray, data: ByteArray, signature: ByteArray): Boolean {
        if (rawPublicKey.size != KEY_BYTES) return false
        return try {
            Ed25519Signer().run {
                init(false, Ed25519PublicKeyParameters(rawPublicKey, 0))
                update(data, 0, data.size)
                verifySignature(signature)
            }
        } catch (_: IllegalArgumentException) {
            false // not a point on the curve
        }
    }

    fun pkcs8(seed: ByteArray): ByteArray = PKCS8_PREFIX + seed

    fun x509(rawPublicKey: ByteArray): ByteArray = X509_PREFIX + rawPublicKey

    fun seedFromPkcs8(encoded: ByteArray): ByteArray = unwrap(encoded, PKCS8_PREFIX, "private")

    fun rawPublicKey(encoded: ByteArray): ByteArray = unwrap(encoded, X509_PREFIX, "public")

    private fun unwrap(encoded: ByteArray, prefix: ByteArray, kind: String): ByteArray {
        require(encoded.size == prefix.size + KEY_BYTES && encoded.copyOf(prefix.size).contentEquals(prefix)) {
            "Not an Ed25519 $kind key (${encoded.size} bytes)"
        }
        return encoded.copyOfRange(prefix.size, encoded.size)
    }
}
