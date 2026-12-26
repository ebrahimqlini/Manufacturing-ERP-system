package com.paperfactory.erp.paper_factory_mobile.devicekey

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Flutter bridge for [DeviceKeyManager].
 *
 * The channel is separate from the existing `paperfactory/backup_saf` SAF
 * channel and never reuses it. Keystore work (key generation, signing, key
 * inspection) runs on a single background thread; only the final success or
 * error is posted back to the main thread, as Flutter requires.
 *
 * The private key never crosses this boundary: methods receive only a UTF-8
 * payload and return only public key material, signatures, metadata, or a
 * stable error code.
 */
class DeviceKeyChannel(
    private val manager: DeviceKeyManager = DeviceKeyManager(),
) : MethodChannel.MethodCallHandler {

    private val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "paperfactory-device-key").apply { isDaemon = true }
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    /** Registers the channel on the supplied engine. */
    fun register(engine: FlutterEngine) {
        MethodChannel(
            engine.dartExecutor.binaryMessenger,
            DeviceKeyManager.CHANNEL,
        ).setMethodCallHandler(this)
    }

    /** Stops the worker thread when the Flutter engine is torn down. */
    fun dispose() {
        executor.shutdownNow()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ensureKey" -> submit(
                result,
                DeviceKeyManager.ERROR_KEYGEN_FAILED,
            ) { manager.ensureKey() }

            "sign" -> {
                val payload = call.argument<String>("payload")
                if (payload == null) {
                    result.error(
                        DeviceKeyManager.ERROR_SIGN_FAILED,
                        "The payload argument is required.",
                        null,
                    )
                    return
                }
                submit(
                    result,
                    DeviceKeyManager.ERROR_SIGN_FAILED,
                ) { manager.sign(payload) }
            }

            "hasKey" -> submit(
                result,
                DeviceKeyManager.ERROR_UNSUPPORTED_DEVICE,
            ) { mapOf("exists" to manager.hasKey()) }

            "keyInfo" -> submit(
                result,
                DeviceKeyManager.ERROR_UNSUPPORTED_DEVICE,
            ) { manager.keyInfo() }

            "deleteKey" -> submit(
                result,
                DeviceKeyManager.ERROR_UNSUPPORTED_DEVICE,
            ) { mapOf("deleted" to manager.deleteKey()) }

            else -> result.notImplemented()
        }
    }

    private fun submit(
        result: MethodChannel.Result,
        fallbackCode: String,
        block: () -> Map<String, Any>,
    ) {
        executor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (error: DeviceKeyException) {
                mainHandler.post { result.error(error.code, error.message, null) }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error(
                        fallbackCode,
                        error.message ?: "The device key operation failed.",
                        null,
                    )
                }
            }
        }
    }
}
