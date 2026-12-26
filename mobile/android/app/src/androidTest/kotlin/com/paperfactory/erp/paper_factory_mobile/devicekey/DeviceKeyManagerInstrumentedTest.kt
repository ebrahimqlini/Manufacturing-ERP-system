package com.paperfactory.erp.paper_factory_mobile.devicekey

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PublicKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.X509EncodedKeySpec
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * On-device verification of the real Android Keystore behavior.
 *
 * These tests use a dedicated test alias so running them never deletes a real
 * enrolled device identity. They must be executed on an emulator or physical
 * device; compiling them does not prove Keystore behavior, and an emulator
 * does not prove StrongBox or hardware backing.
 */
class DeviceKeyManagerInstrumentedTest {

    companion object {
        private const val TEST_ALIAS = "license_device_key_instrumented_test_v1"
        private const val OTHER_ALIAS = "license_device_key_instrumented_test_other"
    }

    private val manager = DeviceKeyManager(alias = TEST_ALIAS)

    @Before
    fun setUp() {
        manager.deleteKey()
        deleteAlias(OTHER_ALIAS)
    }

    @After
    fun tearDown() {
        manager.deleteKey()
        deleteAlias(OTHER_ALIAS)
    }

    @Test
    fun ensureKeyCreatesReusableP256Identity() {
        assertFalse(manager.hasKey())
        val first = manager.ensureKey()
        assertTrue(manager.hasKey())

        assertEquals(DeviceKeyManager.ALGORITHM, first["algorithm"])
        val point = Base64.decode(
            first["publicKeyPointB64"] as String,
            Base64.DEFAULT,
        )
        assertEquals(65, point.size)
        assertEquals(0x04.toByte(), point[0])

        val pem = first["publicKeyPem"] as String
        val publicKey = publicKeyFromPem(pem)
        assertEquals("EC", publicKey.algorithm.uppercase())

        val second = manager.ensureKey()
        assertEquals(pem, second["publicKeyPem"])
        assertArrayEquals(
            point,
            Base64.decode(second["publicKeyPointB64"] as String, Base64.DEFAULT),
        )
    }

    @Test
    fun signatureVerifiesWithSha256WithEcdsa() {
        val payload = "manufacturing-erp-license-challenge:v1:instrumented-test"
        val created = manager.ensureKey()
        val signed = manager.sign(payload)

        assertEquals("DER", signed["encoding"])
        assertEquals(DeviceKeyManager.ALGORITHM, signed["algorithm"])

        val der = Base64.decode(
            signed["signature"] as String,
            Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
        )
        val verifier = Signature.getInstance("SHA256withECDSA")
        verifier.initVerify(publicKeyFromPem(created["publicKeyPem"] as String))
        verifier.update(payload.toByteArray(Charsets.UTF_8))
        assertTrue(verifier.verify(der))
    }

    @Test
    fun privateKeyIsNotExportable() {
        manager.ensureKey()
        val entry = keyStore().getEntry(TEST_ALIAS, null) as KeyStore.PrivateKeyEntry
        assertNotNull(entry.privateKey)
        // Android Keystore private keys must never expose their encoding.
        assertNull(entry.privateKey.encoded)
    }

    @Test
    fun deleteKeyRemovesOnlyTheIntendedAlias() {
        manager.ensureKey()
        createOtherKey()
        assertTrue(keyStore().containsAlias(OTHER_ALIAS))

        assertTrue(manager.deleteKey())
        assertFalse(manager.hasKey())
        assertTrue(keyStore().containsAlias(OTHER_ALIAS))
    }

    @Test
    fun deleteKeyWhenAbsentReturnsFalse() {
        assertFalse(manager.deleteKey())
    }

    @Test
    fun signWithoutKeyReturnsKeyNotFound() {
        try {
            manager.sign("payload")
            fail("Expected signing without a key to fail")
        } catch (error: DeviceKeyException) {
            assertEquals(DeviceKeyManager.ERROR_KEY_NOT_FOUND, error.code)
        }
    }

    @Test
    fun keyInfoWithoutKeyReturnsKeyNotFound() {
        try {
            manager.keyInfo()
            fail("Expected key info without a key to fail")
        } catch (error: DeviceKeyException) {
            assertEquals(DeviceKeyManager.ERROR_KEY_NOT_FOUND, error.code)
        }
    }

    @Test
    fun invalidatedKeyMapsToStableErrorCode() {
        val mapped = manager.invalidatedOr(
            DeviceKeyManager.ERROR_SIGN_FAILED,
            KeyPermanentlyInvalidatedException("instrumented invalidation"),
        )
        assertEquals(DeviceKeyManager.ERROR_KEY_INVALIDATED, mapped.code)
    }

    @Test
    fun strongBoxIsReportedHonestly() {
        val created = manager.ensureKey()
        val level = created["securityLevel"] as String
        val used = created["strongBoxUsed"] as Boolean

        assertTrue(
            level in setOf(
                "STRONGBOX",
                "TRUSTED_ENVIRONMENT",
                "SOFTWARE",
                "UNKNOWN_SECURE",
                "UNKNOWN",
            ),
        )
        // StrongBox is only ever claimed when Android confirms it. On API
        // 28-30 the platform cannot distinguish StrongBox from the TEE, so a
        // false value there is expected even on StrongBox hardware.
        assertEquals(level == "STRONGBOX", used)
    }

    private fun keyStore(): KeyStore =
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun publicKeyFromPem(pem: String): PublicKey {
        val body = pem
            .replace("-----BEGIN PUBLIC KEY-----", "")
            .replace("-----END PUBLIC KEY-----", "")
            .replace(Regex("\\s"), "")
        val der = Base64.decode(body, Base64.DEFAULT)
        return KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(der))
    }

    private fun createOtherKey() {
        val spec = KeyGenParameterSpec.Builder(
            OTHER_ALIAS,
            KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY,
        )
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .build()
        val generator = KeyPairGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_EC,
            "AndroidKeyStore",
        )
        generator.initialize(spec)
        generator.generateKeyPair()
    }

    private fun deleteAlias(alias: String) {
        val store = keyStore()
        if (store.containsAlias(alias)) store.deleteEntry(alias)
    }
}
