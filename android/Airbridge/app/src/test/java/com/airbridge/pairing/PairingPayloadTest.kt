package com.airbridge.pairing

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PairingPayloadTest {
    private val key = "PUAXw+hDiVqStwqnTRt+vJyYLM8uxJaMwM1V8Sr0Zgw="

    private fun qr(port: String = "8765", publicKey: String = key, extra: String = ""","cert_fingerprint":"ab"""") =
        """{"host":"192.168.1.10","port":$port,"public_key":"$publicKey","pairing_token":"t","protocol_version":2$extra}"""

    @Test fun `reads the Mac's code`() = assertEquals(
        PairingPayload("192.168.1.10", 8765, key, "t", 2, "ab"),
        PairingPayload.parse(qr())
    )

    @Test fun `a code from a Mac app without TLS is read, so its age can be reported`() =
        assertEquals("", PairingPayload.parse(qr(extra = ""))?.certFingerprint)

    @Test fun `passes over other codes`() {
        listOf(
            "https://example.com", "", "{}", "WIFI:S:net;T:WPA;P:x;;",
            qr(port = "0"), qr(port = "70000"), qr(publicKey = "c2hvcnQ="), qr(publicKey = "not base64!")
        ).forEach { assertNull(it, PairingPayload.parse(it)) }
    }
}
