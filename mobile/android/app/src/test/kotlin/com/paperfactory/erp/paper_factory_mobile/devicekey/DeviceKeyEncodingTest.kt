package com.paperfactory.erp.paper_factory_mobile.devicekey

import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * JVM tests for the Android-free encoding helpers.
 *
 * These do not touch the Android Keystore; the real key lifecycle is covered
 * by [DeviceKeyManagerInstrumentedTest] on a device or emulator.
 */
class DeviceKeyEncodingTest {

    @Test
    fun base64MatchesRfc4648Vectors() {
        val vectors = mapOf(
            "" to "",
            "f" to "Zg==",
            "fo" to "Zm8=",
            "foo" to "Zm9v",
            "foob" to "Zm9vYg==",
            "fooba" to "Zm9vYmE=",
            "foobar" to "Zm9vYmFy",
        )
        for ((plain, encoded) in vectors) {
            assertEquals(encoded, DeviceKeyEncoding.base64(plain.toByteArray(Charsets.UTF_8)))
        }
    }

    @Test
    fun base64UrlUsesUrlAlphabetAndDropsPadding() {
        val bytes = byteArrayOf(0xFB.toByte(), 0xFF.toByte())
        assertEquals("+/8=", DeviceKeyEncoding.base64(bytes))
        assertEquals("-_8", DeviceKeyEncoding.base64UrlNoPadding(bytes))
    }

    @Test
    fun pemWrapsBodyAtSixtyFourCharactersAndRoundTrips() {
        val der = ByteArray(150) { (it and 0xFF).toByte() }
        val pem = DeviceKeyEncoding.pem(der)

        assertTrue(pem.startsWith("-----BEGIN PUBLIC KEY-----\n"))
        assertTrue(pem.endsWith("-----END PUBLIC KEY-----"))

        val lines = pem.lines()
        val body = lines.subList(1, lines.size - 1)
        assertTrue(body.isNotEmpty())
        assertTrue(body.all { it.length <= 64 })
        assertTrue(body.all { it.isNotEmpty() })

        val decoded = Base64.getDecoder().decode(body.joinToString(""))
        assertArrayEquals(der, decoded)
    }

    @Test
    fun uncompressedPointIsSixtyFiveBytesStartingWithZeroFour() {
        val publicKey = generateP256PublicKey()
        val point = DeviceKeyEncoding.uncompressedPoint(publicKey)

        assertEquals(65, point.size)
        assertEquals(0x04.toByte(), point[0])

        val x = BigInteger(1, point.copyOfRange(1, 33))
        val y = BigInteger(1, point.copyOfRange(33, 65))
        assertEquals(publicKey.w.affineX, x)
        assertEquals(publicKey.w.affineY, y)
    }

    @Test
    fun fixedLengthPadsShortValuesAndDropsSignByte() {
        val padded = DeviceKeyEncoding.fixedLength(BigInteger.ONE, 32)
        assertEquals(32, padded.size)
        assertEquals(0x01.toByte(), padded[31])
        assertTrue(padded.copyOfRange(0, 31).all { it == 0.toByte() })

        // 2^255 serializes to 33 bytes with a leading 0x00 sign byte.
        val highBit = BigInteger.ONE.shiftLeft(255)
        val normalized = DeviceKeyEncoding.fixedLength(highBit, 32)
        assertEquals(32, normalized.size)
        assertEquals(0x80.toByte(), normalized[0])
        assertTrue(normalized.drop(1).all { it == 0.toByte() })
    }

    @Test
    fun uncompressedPointRejectsNonP256Curves() {
        val generator = KeyPairGenerator.getInstance("EC")
        generator.initialize(ECGenParameterSpec("secp384r1"))
        val publicKey = generator.generateKeyPair().public as ECPublicKey

        try {
            DeviceKeyEncoding.uncompressedPoint(publicKey)
            fail("Expected a non-P-256 curve to be rejected")
        } catch (error: DeviceKeyException) {
            assertEquals(DeviceKeyManager.ERROR_UNSUPPORTED_DEVICE, error.code)
        }
    }

    private fun generateP256PublicKey(): ECPublicKey {
        val generator = KeyPairGenerator.getInstance("EC")
        generator.initialize(ECGenParameterSpec("secp256r1"))
        return generator.generateKeyPair().public as ECPublicKey
    }
}
