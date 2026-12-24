package com.airbridge.security

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec

/** The JDK stands in for the system providers that wrote the keys of existing pairings. */
class Ed25519Test {
    private fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private val message = "1766600000000".toByteArray()

    @Test fun `matches RFC 8032 test 2`() {
        val seed = hex("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb")
        val public = hex("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")
        val signature = hex(
            "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da" +
                "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"
        )
        assertArrayEquals(public, Ed25519.publicKeyOf(seed))
        assertArrayEquals(signature, Ed25519.sign(seed, hex("72")))
        assertTrue(Ed25519.verify(public, hex("72"), signature))
    }

    @Test fun `a key stored by the system provider keeps signing`() {
        val stored = KeyPairGenerator.getInstance("Ed25519").generateKeyPair()
        val seed = Ed25519.seedFromPkcs8(stored.private.encoded)
        assertArrayEquals(Ed25519.rawPublicKey(stored.public.encoded), Ed25519.publicKeyOf(seed))
        assertTrue(Signature.getInstance("Ed25519").run {
            initVerify(stored.public)
            update(message)
            verify(Ed25519.sign(seed, message))
        })
    }

    @Test fun `a new key is stored in the encodings the system reads`() {
        val seed = Ed25519.generateSeed()
        val factory = KeyFactory.getInstance("Ed25519")
        val private = factory.generatePrivate(PKCS8EncodedKeySpec(Ed25519.pkcs8(seed)))
        val public = factory.generatePublic(X509EncodedKeySpec(Ed25519.x509(Ed25519.publicKeyOf(seed))))
        val signature = Signature.getInstance("Ed25519").run { initSign(private); update(message); sign() }
        assertTrue(Ed25519.verify(Ed25519.rawPublicKey(public.encoded), message, signature))
        assertArrayEquals(seed, Ed25519.seedFromPkcs8(Ed25519.pkcs8(seed)))
        assertFalse(seed.contentEquals(Ed25519.generateSeed()))
    }

    @Test fun `rejects what is not a valid signature or key`() {
        val seed = Ed25519.generateSeed()
        val public = Ed25519.publicKeyOf(seed)
        val signature = Ed25519.sign(seed, message)
        assertFalse(Ed25519.verify(public, message + 0, signature))
        assertFalse(Ed25519.verify(public, message, signature.copyOf(63)))
        assertFalse(Ed25519.verify(public.copyOf(31), message, signature))
        assertFalse(Ed25519.verify(ByteArray(32) { -1 }, message, signature))
        assertThrows(IllegalArgumentException::class.java) { Ed25519.seedFromPkcs8(ByteArray(48)) }
        assertThrows(IllegalArgumentException::class.java) { Ed25519.rawPublicKey(public) }
    }
}
