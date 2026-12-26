package com.paperfactory.erp.drive_auth_android

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import com.google.android.gms.auth.api.identity.AuthorizationClient
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Scope
import com.google.android.gms.tasks.Tasks
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Google Identity Services bridge registered on every FlutterEngine.
 *
 * Silent calls use [Context] and never launch an Activity. Interactive consent
 * is only started when an Activity is attached and in the foreground.
 */
class DriveAuthAndroidPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    ActivityAware {

    companion object {
        private const val CHANNEL = "paperfactory/drive_auth"
        private const val DRIVE_FILE_SCOPE =
            "https://www.googleapis.com/auth/drive.file"
        private const val AUTHORIZATION_REQUEST_CODE = 0x5A17
        private const val TIMEOUT_SECONDS = 15L
        private const val TOKEN_LIFETIME_SECONDS = 3600

        private const val AUTH_REQUIRED = "AUTH_REQUIRED"
        private const val AUTH_CANCELLED = "AUTH_CANCELLED"
        private const val AUTH_TIMEOUT = "AUTH_TIMEOUT"
        private const val AUTH_UNAVAILABLE = "AUTH_UNAVAILABLE"
        private const val AUTHORIZATION_FAILED = "AUTHORIZATION_FAILED"
        private const val FOREGROUND_REQUIRED = "FOREGROUND_REQUIRED"
        private const val AUTH_IN_PROGRESS = "AUTH_IN_PROGRESS"
    }

    private class ChannelException(val errorCode: String, message: String) :
        Exception(message)

    private lateinit var channel: MethodChannel
    private var applicationContext: Context? = null
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingConnectResult: MethodChannel.Result? = null

    private val executor: ExecutorService =
        Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "drive-auth-authorization")
        }
    private val mainHandler = Handler(Looper.getMainLooper())

    private val authorizationRequest = AuthorizationRequest.Builder()
        .setRequestedScopes(listOf(Scope(DRIVE_FILE_SCOPE)))
        .build()

    private val activityResultListener =
        PluginRegistry.ActivityResultListener { requestCode, resultCode, data ->
            if (requestCode != AUTHORIZATION_REQUEST_CODE) {
                false
            } else {
                val pending = pendingConnectResult
                if (pending == null) {
                    false
                } else {
                    pendingConnectResult = null
                    when {
                        resultCode == Activity.RESULT_CANCELED ->
                            postError(
                                pending,
                                ChannelException(
                                    AUTH_CANCELLED,
                                    "Google Drive authorization was cancelled.",
                                ),
                            )

                        data == null ->
                            postError(
                                pending,
                                ChannelException(
                                    AUTH_REQUIRED,
                                    "Google Drive authorization did not return a result.",
                                ),
                            )

                        else -> executor.execute {
                            try {
                                val client = Identity.getAuthorizationClient(
                                    activity ?: requireApplicationContext(),
                                )
                                val result = client.getAuthorizationResultFromIntent(data)
                                postSuccess(pending, tokenPayload(result))
                            } catch (error: Throwable) {
                                postError(pending, toChannelException(error))
                            }
                        }
                    }
                    true
                }
            }
        }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        applicationContext = null
        executor.shutdownNow()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addActivityResultListener(activityResultListener)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        clearActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        clearActivity()
        activity = binding.activity
        activityBinding = binding
        binding.addActivityResultListener(activityResultListener)
    }

    override fun onDetachedFromActivity() {
        clearActivity()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "silentToken" -> runAsync(result) {
                val client = Identity.getAuthorizationClient(requireApplicationContext())
                tokenPayload(awaitAuthorization(client))
            }

            "connect" -> connect(result)

            "clearToken" -> {
                val token = call.argument<String>("token")
                if (token.isNullOrEmpty()) {
                    result.success(null)
                } else {
                    runAsync(result) {
                        val client =
                            Identity.getAuthorizationClient(requireApplicationContext())
                        val request = com.google.android.gms.auth.api.identity.ClearTokenRequest
                            .builder()
                            .setToken(token)
                            .build()
                        awaitVoid(client.clearToken(request))
                        null
                    }
                }
            }

            "revokeAccess" -> runAsync(result) {
                val client = Identity.getAuthorizationClient(requireApplicationContext())
                val request = com.google.android.gms.auth.api.identity.RevokeAccessRequest
                    .builder()
                    .setScopes(listOf(Scope(DRIVE_FILE_SCOPE)))
                    .build()
                awaitVoid(client.revokeAccess(request))
                null
            }

            else -> result.notImplemented()
        }
    }

    private fun connect(result: MethodChannel.Result) {
        val currentActivity = activity
        if (!isForeground(currentActivity)) {
            result.error(
                FOREGROUND_REQUIRED,
                "Open the app in the foreground to connect Google Drive.",
                null,
            )
            return
        }
        if (pendingConnectResult != null) {
            result.error(
                AUTH_IN_PROGRESS,
                "A Google Drive authorization is already in progress.",
                null,
            )
            return
        }
        pendingConnectResult = result

        executor.execute {
            val pending = pendingConnectResult ?: return@execute
            try {
                val client = Identity.getAuthorizationClient(currentActivity!!)
                val authorization = awaitAuthorization(client)
                if (!authorization.hasResolution()) {
                    pendingConnectResult = null
                    postSuccess(pending, tokenPayload(authorization))
                    return@execute
                }
                val pendingIntent = authorization.pendingIntent
                    ?: throw ChannelException(
                        AUTH_REQUIRED,
                        "Google Drive authorization requires user consent.",
                    )
                mainHandler.post {
                    val pending = pendingConnectResult
                    if (pending == null ||
                        activity !== currentActivity ||
                        !isForeground(currentActivity)
                    ) {
                        pending?.let {
                            postError(
                                it,
                                ChannelException(
                                    FOREGROUND_REQUIRED,
                                    "Google Drive authorization must stay in the foreground.",
                                ),
                            )
                        }
                        return@post
                    }
                    try {
                        currentActivity.startIntentSenderForResult(
                            pendingIntent.intentSender,
                            AUTHORIZATION_REQUEST_CODE,
                            null,
                            0,
                            0,
                            0,
                            null,
                        )
                    } catch (error: Throwable) {
                        pendingConnectResult = null
                        postError(pending, toChannelException(error))
                    }
                }
            } catch (error: Throwable) {
                pendingConnectResult = null
                postError(pending, toChannelException(error))
            }
        }
    }

    private fun awaitAuthorization(client: AuthorizationClient): com.google.android.gms.auth.api.identity.AuthorizationResult {
        return try {
            Tasks.await(
                client.authorize(authorizationRequest),
                TIMEOUT_SECONDS,
                TimeUnit.SECONDS,
            ) ?: throw ChannelException(
                AUTH_REQUIRED,
                "Google Drive authorization did not return a result.",
            )
        } catch (error: Throwable) {
            throw toChannelException(error)
        }
    }

    private fun awaitVoid(task: com.google.android.gms.tasks.Task<Void>) {
        try {
            Tasks.await(task, TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } catch (error: Throwable) {
            throw toChannelException(error)
        }
    }

    private fun tokenPayload(
        result: com.google.android.gms.auth.api.identity.AuthorizationResult,
    ): Map<String, Any?> {
        val token = result.accessToken
        if (result.hasResolution() || token.isNullOrEmpty()) {
            throw ChannelException(
                AUTH_REQUIRED,
                "Google Drive authorization is required. Open the app to consent.",
            )
        }
        return mapOf(
            "accessToken" to token,
            "expiresInSeconds" to TOKEN_LIFETIME_SECONDS,
        )
    }

    private fun runAsync(
        result: MethodChannel.Result,
        block: () -> Any?,
    ) {
        executor.execute {
            try {
                postSuccess(result, block())
            } catch (error: Throwable) {
                postError(result, toChannelException(error))
            }
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, error: ChannelException) {
        mainHandler.post { result.error(error.errorCode, error.message, null) }
    }

    private fun requireApplicationContext(): Context =
        applicationContext
            ?: throw ChannelException(
                AUTH_UNAVAILABLE,
                "The Android application context is unavailable.",
            )

    private fun isForeground(candidate: Activity?): Boolean {
        val current = candidate ?: return false
        if (current.isFinishing || current.isDestroyed) return false
        val owner = current as? LifecycleOwner ?: return current.hasWindowFocus()
        return owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
    }

    private fun clearActivity() {
        activityBinding?.removeActivityResultListener(activityResultListener)
        activityBinding = null
        activity = null
        pendingConnectResult?.let {
            postError(
                it,
                ChannelException(
                    FOREGROUND_REQUIRED,
                    "Google Drive authorization was interrupted.",
                ),
            )
        }
        pendingConnectResult = null
    }

    private fun toChannelException(error: Throwable): ChannelException {
        if (error is ChannelException) return error
        return when (error) {
            is ExecutionException ->
                toChannelException(error.cause ?: error)

            is TimeoutException ->
                ChannelException(
                    AUTH_TIMEOUT,
                    "Google Drive authorization timed out.",
                )

            is InterruptedException -> {
                Thread.currentThread().interrupt()
                ChannelException(
                    AUTH_UNAVAILABLE,
                    "Google Drive authorization was interrupted.",
                )
            }

            is ApiException ->
                if (error.statusCode == CommonStatusCodes.CANCELED) {
                    ChannelException(
                        AUTH_CANCELLED,
                        "Google Drive authorization was cancelled.",
                    )
                } else {
                    ChannelException(
                        AUTHORIZATION_FAILED,
                        "Google authorization failed (${error.statusCode}).",
                    )
                }

            is SecurityException ->
                ChannelException(
                    AUTH_REQUIRED,
                    "Google Drive authorization is not available on this device.",
                )

            else ->
                ChannelException(
                    AUTHORIZATION_FAILED,
                    error.message ?: "Google Drive authorization failed.",
                )
        }
    }
}
