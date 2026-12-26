package com.paperfactory.erp.paper_factory_mobile.devicekey

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import java.math.BigInteger
import java.security.InvalidKeyException
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.KeyStoreException
import java.security.NoSuchAlgorithmException
import java.security.NoSuchProviderException
import java.security.UnrecoverableKeyException
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec

/**
 * A controlled failure from the native device-key boundary.
 *
 * [code] is one of the stable error codes exposed over the
 * `paperfactory/device_key` MethodChannel. The private key is never part of
 * any message or argument.
 */
class DeviceKeyException(
    val code: String,
    override val message: String,
    cause: Throwable? = null,
) : Exception(message, cause)

/**
 * Android Keystore identity for the licensing architecture.
 *
 * The key is an ECDSA P-256 (secp256r1) key pair generated inside the Android
 * Keystore, used with `SHA256withECDSA`. The private key is non-exportable: it
 * is never returned to Dart, written to files, SharedPreferences, SQLite, or
 * backups. Only the X.509 SubjectPublicKeyInfo (PEM) and the uncompressed
 * 65-byte public point leave this class.
 *
 * StrongBox is requested on API 28+ and transparently falls back to the
 * strongest available provider when the device does not offer it. The reported
 * security level is derived from Android's own [KeyInfo]; a hardware-backed
 * claim is never invented.
 */
class DeviceKeyManager(private val alias: String = ALIAS) {

    companion object {
        const val CHANNEL = "paperfactory/device_key"
        const val ALIAS = "license_device_key_v1"
        const val ALGORITHM = "ECDSA-P256-SHA256"
        const val SIGNATURE_ENCODING = "DER"

        const val ERROR_KEY_NOT_FOUND = "KEY_NOT_FOUND"
        const val ERROR_KEY_INVALIDATED = "KEY_INVALIDATED"
        const val ERROR_STRONGBOX_UNAVAILABLE = "STRONGBOX_UNAVAILABLE"
        const val ERROR_SIGN_FAILED = "SIGN_FAILED"
        const val ERROR_KEYGEN_FAILED = "KEYGEN_FAILED"
        const val ERROR_UNSUPPORTED_DEVICE = "UNSUPPORTED_DEVICE"

        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val CURVE = "secp256r1"
        private const val SIGNATURE_ALGORITHM = "SHA256withECDSA"
    }

    private data class KeyInfoSnapshot(
        val securityLevel: String,
        val strongBoxUsed: Boolean,
        val insideSecureHardware: Boolean,
    )

    /**
     * Creates the key if it is absent, then returns the public material and the
     * actual provider security level.
     *
     * Repeated calls reuse the existing key; the key is never regenerated
     * silently.
     */
    @Synchronized
    fun ensureKey(): Map<String, Any> {
        val store = openStore()
        if (!store.containsAlias(alias)) {
            generateKey(store)
        }
        val entry = privateKeyEntry(store)
        val publicKey = entry.certificate.publicKey as? ECPublicKey
            ?: throw DeviceKeyException(
                ERROR_UNSUPPORTED_DEVICE,
                "The device key is not an EC public key.",
            )
        val encoded = publicKey.encoded
            ?: throw DeviceKeyException(
                ERROR_KEYGEN_FAILED,
                "The device public key has no X.509 encoding.",
            )
        val point = DeviceKeyEncoding.uncompressedPoint(publicKey)
        val info = readKeyInfo(entry)

        return mapOf(
            "publicKeyPem" to DeviceKeyEncoding.pem(encoded),
            "publicKeyPointB64" to DeviceKeyEncoding.base64(point),
            "algorithm" to ALGORITHM,
            "securityLevel" to info.securityLevel,
            "strongBoxRequested" to strongBoxRequested(),
            "strongBoxUsed" to info.strongBoxUsed,
        )
    }

    /**
     * Signs a UTF-8 payload with the keystore-resident private key.
     *
     * The returned signature is DER-encoded ECDSA P-256/SHA-256 in Base64URL
     * without padding, exactly as the license server expects.
     */
    @Synchronized
    fun sign(payload: String): Map<String, Any> {
        if (payload.isEmpty()) {
            throw DeviceKeyException(
                ERROR_SIGN_FAILED,
                "The payload to sign must not be empty.",
            )
        }
        val store = openStore()
        val entry = privateKeyEntry(store)
        val der = try {
            val signature = java.security.Signature.getInstance(SIGNATURE_ALGORITHM)
            signature.initSign(entry.privateKey)
            signature.update(payload.toByteArray(Charsets.UTF_8))
            signature.sign()
        } catch (error: KeyPermanentlyInvalidatedException) {
            throw DeviceKeyException(
                ERROR_KEY_INVALIDATED,
                "The device key was permanently invalidated by the operating system.",
                error,
            )
        } catch (error: InvalidKeyException) {
            throw invalidatedOr(ERROR_SIGN_FAILED, error)
        } catch (error: Exception) {
            throw invalidatedOr(ERROR_SIGN_FAILED, error)
        }

        return mapOf(
            "signature" to DeviceKeyEncoding.base64UrlNoPadding(der),
            "encoding" to SIGNATURE_ENCODING,
            "algorithm" to ALGORITHM,
        )
    }

    /** Returns whether the fixed device-key alias currently exists. */
    fun hasKey(): Boolean {
        return try {
            openStore().containsAlias(alias)
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Returns the actual security level reported by Android for the existing
     * key. Never assumes StrongBox or hardware backing.
     */
    @Synchronized
    fun keyInfo(): Map<String, Any> {
        val store = openStore()
        val entry = privateKeyEntry(store)
        val info = readKeyInfo(entry)
        return mapOf(
            "securityLevel" to info.securityLevel,
            "strongBoxRequested" to strongBoxRequested(),
            "strongBoxUsed" to info.strongBoxUsed,
            "insideSecureHardware" to info.insideSecureHardware,
            "algorithm" to ALGORITHM,
        )
    }

    /**
     * Deletes only [ALIAS]. Callers must reserve this for an explicit factory
     * reset or re-enrollment flow; startup, logout, and ordinary application
     * workflows must never call it automatically.
     */
    @Synchronized
    fun deleteKey(): Boolean {
        val store = openStore()
        if (!store.containsAlias(alias)) return false
        store.deleteEntry(alias)
        return !store.containsAlias(alias)
    }

    private fun openStore(): KeyStore {
        return try {
            KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        } catch (error: Exception) {
            throw DeviceKeyException(
                ERROR_UNSUPPORTED_DEVICE,
                "The Android Keystore is unavailable: ${error.message ?: error.javaClass.simpleName}",
                error,
            )
        }
    }

    private fun privateKeyEntry(store: KeyStore): KeyStore.PrivateKeyEntry {
        val entry = try {
            store.getEntry(alias, null)
        } catch (error: UnrecoverableKeyException) {
            throw invalidatedOr(ERROR_KEY_NOT_FOUND, error)
        } catch (error: KeyStoreException) {
            throw invalidatedOr(ERROR_KEY_NOT_FOUND, error)
        } catch (error: Exception) {
            throw invalidatedOr(ERROR_KEY_NOT_FOUND, error)
        }
        return entry as? KeyStore.PrivateKeyEntry
            ?: throw DeviceKeyException(
                ERROR_KEY_NOT_FOUND,
                "The device key has not been generated on this device.",
            )
    }

    private fun generateKey(store: KeyStore) {
        // Attempt StrongBox first on API 28+, falling back to the strongest
        // available provider when the device does not offer it. StrongBox is
        // an optimization, never a requirement.
        if (strongBoxSupported()) {
            try {
                generateKeyPair(requestStrongBox = true)
                return
            } catch (error: Exception) {
                if (!isStrongBoxUnavailable(error)) {
                    throw generationFailure(error)
                }
            }
        }
        try {
            generateKeyPair(requestStrongBox = false)
        } catch (error: Exception) {
            throw generationFailure(error)
        }
    }

    private fun generateKeyPair(requestStrongBox: Boolean) {
        val builder = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY,
        )
            .setAlgorithmParameterSpec(ECGenParameterSpec(CURVE))
            .setDigests(KeyProperties.DIGEST_SHA256)
            // Offline lease validation and background renewal must never
            // prompt the user; this key is purpose-bound to signing only.
            .setUserAuthenticationRequired(false)
        if (requestStrongBox) {
            builder.setIsStrongBoxBacked(true)
        }

        val generator = try {
            KeyPairGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_EC,
                ANDROID_KEYSTORE,
            )
        } catch (error: NoSuchAlgorithmException) {
            throw DeviceKeyException(
                ERROR_UNSUPPORTED_DEVICE,
                "The Android Keystore does not support EC keys.",
                error,
            )
        } catch (error: NoSuchProviderException) {
            throw DeviceKeyException(
                ERROR_UNSUPPORTED_DEVICE,
                "The Android Keystore provider is unavailable.",
                error,
            )
        }
        generator.initialize(builder.build())
        generator.generateKeyPair()
    }

    private fun readKeyInfo(entry: KeyStore.PrivateKeyEntry): KeyInfoSnapshot {
        val info = try {
            val factory = KeyFactory.getInstance(entry.privateKey.algorithm, ANDROID_KEYSTORE)
            factory.getKeySpec(entry.privateKey, KeyInfo::class.java) as KeyInfo
        } catch (error: UnrecoverableKeyException) {
            throw invalidatedOr(ERROR_KEY_INVALIDATED, error)
        } catch (_: Exception) {
            // Some providers/migrated keys cannot materialize KeyInfo. Report
            // UNKNOWN rather than inventing a hardware-backed claim.
            return KeyInfoSnapshot(
                securityLevel = "UNKNOWN",
                strongBoxUsed = false,
                insideSecureHardware = false,
            )
        }

        val level = securityLevel(info)
        return KeyInfoSnapshot(
            securityLevel = level,
            strongBoxUsed = level == "STRONGBOX",
            insideSecureHardware = insideSecureHardware(info),
        )
    }

    private fun securityLevel(info: KeyInfo): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return when (info.securityLevel) {
                KeyProperties.SECURITY_LEVEL_STRONGBOX -> "STRONGBOX"
                KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT -> "TRUSTED_ENVIRONMENT"
                KeyProperties.SECURITY_LEVEL_SOFTWARE -> "SOFTWARE"
                KeyProperties.SECURITY_LEVEL_UNKNOWN_SECURE -> "UNKNOWN_SECURE"
                else -> "UNKNOWN"
            }
        }
        // Before API 31 Android cannot distinguish StrongBox from the normal
        // TEE, so report TEE at best and never claim StrongBox.
        return if (insideSecureHardware(info)) "TRUSTED_ENVIRONMENT" else "SOFTWARE"
    }

    @Suppress("DEPRECATION")
    private fun insideSecureHardware(info: KeyInfo): Boolean {
        return info.isInsideSecureHardware
    }

    private fun strongBoxSupported(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
    }

    private fun strongBoxRequested(): Boolean = strongBoxSupported()

    private fun isStrongBoxUnavailable(error: Throwable): Boolean {
        var cause: Throwable? = error
        while (cause != null) {
            if (cause is StrongBoxUnavailableException) return true
            cause = cause.cause
        }
        val message = error.message
        return message != null && message.contains("StrongBox", ignoreCase = true)
    }

    private fun generationFailure(error: Throwable): DeviceKeyException {
        if (error is DeviceKeyException) return error
        var cause: Throwable? = error
        while (cause != null) {
            if (cause is KeyPermanentlyInvalidatedException) {
                return DeviceKeyException(
                    ERROR_KEY_INVALIDATED,
                    "The device key was permanently invalidated by the operating system.",
                    error,
                )
            }
            cause = cause.cause
        }
        return DeviceKeyException(
            ERROR_KEYGEN_FAILED,
            error.message ?: "The device key could not be generated.",
            error,
        )
    }

    internal fun invalidatedOr(
        fallbackCode: String,
        error: Throwable,
    ): DeviceKeyException {
        var cause: Throwable? = error
        while (cause != null) {
            if (cause is KeyPermanentlyInvalidatedException) {
                return DeviceKeyException(
                    ERROR_KEY_INVALIDATED,
                    "The device key was permanently invalidated by the operating system.",
                    error,
                )
            }
            cause = cause.cause
        }
        return DeviceKeyException(
            fallbackCode,
            error.message ?: "The device key operation failed.",
            error,
        )
    }
}

/**
 * Pure encoding helpers for the device public key.
 *
 * Kept free of Android types so they can be unit-tested on the JVM. The
 * fingerprint itself is deliberately computed later in Dart over the raw
 * 65-byte point; PEM and SPKI DER are never fingerprinted.
 */
object DeviceKeyEncoding {
    private const val ALPHABET =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

    /** Standard Base64 with padding. */
    fun base64(bytes: ByteArray): String {
        if (bytes.isEmpty()) return ""
        val output = StringBuilder(((bytes.size + 2) / 3) * 4)
        var index = 0
        while (index < bytes.size) {
            val first = bytes[index].toInt() and 0xFF
            val second = if (index + 1 < bytes.size) bytes[index + 1].toInt() and 0xFF else -1
            val third = if (index + 2 < bytes.size) bytes[index + 2].toInt() and 0xFF else -1

            output.append(ALPHABET[first shr 2])
            output.append(
                ALPHABET[((first and 0x03) shl 4) or (if (second >= 0) second shr 4 else 0)],
            )
            if (second >= 0) {
                output.append(
                    ALPHABET[((second and 0x0F) shl 2) or (if (third >= 0) third shr 6 else 0)],
                )
            } else {
                output.append('=')
            }
            if (third >= 0) {
                output.append(ALPHABET[third and 0x3F])
            } else {
                output.append('=')
            }
            index += 3
        }
        return output.toString()
    }

    /** Base64URL without padding, matching the server's signature encoding. */
    fun base64UrlNoPadding(bytes: ByteArray): String =
        base64(bytes).trimEnd('=').replace('+', '-').replace('/', '_')

    /** PEM with 64-character Base64 lines and a trailing newline-free footer. */
    fun pem(der: ByteArray, label: String = "PUBLIC KEY"): String {
        val body = base64(der)
        val output = StringBuilder(body.length + 64)
        output.append("-----BEGIN ").append(label).append("-----\n")
        var index = 0
        while (index < body.length) {
            val end = minOf(index + 64, body.length)
            output.append(body, index, end).append('\n')
            index = end
        }
        output.append("-----END ").append(label).append("-----")
        return output.toString()
    }

    /**
     * Returns `0x04 || X(32) || Y(32)` for a P-256 public key.
     *
     * The coordinate length is fixed; Java's BigInteger encoding may add a
     * leading sign byte or drop leading zeroes.
     */
    fun uncompressedPoint(key: ECPublicKey): ByteArray {
        val fieldSize = key.params.curve.field.fieldSize
        if (fieldSize != 256) {
            throw DeviceKeyException(
                DeviceKeyManager.ERROR_UNSUPPORTED_DEVICE,
                "Expected a P-256 key but found a $fieldSize-bit curve.",
            )
        }
        val x = fixedLength(key.w.affineX, 32)
        val y = fixedLength(key.w.affineY, 32)
        val point = ByteArray(65)
        point[0] = 0x04
        System.arraycopy(x, 0, point, 1, x.size)
        System.arraycopy(y, 0, point, 33, y.size)
        return point
    }

    /** Big-endian fixed-width encoding of a non-negative BigInteger. */
    fun fixedLength(value: BigInteger, length: Int): ByteArray {
        require(length > 0) { "length must be positive" }
        if (value.signum() < 0) {
            throw DeviceKeyException(
                DeviceKeyManager.ERROR_UNSUPPORTED_DEVICE,
                "EC coordinates must be non-negative.",
            )
        }
        val bytes = value.toByteArray()
        val result = ByteArray(length)
        when {
            bytes.size == length -> System.arraycopy(bytes, 0, result, 0, length)
            bytes.size > length -> System.arraycopy(bytes, bytes.size - length, result, 0, length)
            else -> System.arraycopy(bytes, 0, result, length - bytes.size, bytes.size)
        }
        return result
    }
}
