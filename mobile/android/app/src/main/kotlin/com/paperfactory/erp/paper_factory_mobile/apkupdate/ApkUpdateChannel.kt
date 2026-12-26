package com.paperfactory.erp.paper_factory_mobile.apkupdate

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Runtime app identity and user-confirmed APK installation handoff.
 *
 * Only the app's own cache directory can be exposed to the package installer,
 * never arbitrary files. Installation is never silent: Android's Package
 * Installer asks the user and enforces signing compatibility.
 */
class ApkUpdateChannel(private val activity: Activity) {
    companion object {
        const val CHANNEL = "paperfactory/app_update"
    }

    private var channel: MethodChannel? = null

    fun register(engine: FlutterEngine) {
        val methodChannel =
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "appInfo" -> result.success(appInfo())
                "canInstall" -> result.success(canInstall())
                "openInstallSettings" -> result.success(openInstallSettings())
                "install" -> install(call.argument<String>("path"), result)
                else -> result.notImplemented()
            }
        }
        channel = methodChannel
    }

    fun dispose() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun appInfo(): Map<String, Any> {
        val info = activity.packageManager.getPackageInfo(activity.packageName, 0)
        @Suppress("DEPRECATION")
        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
        return mapOf(
            "packageName" to activity.packageName,
            "versionName" to (info.versionName ?: ""),
            "versionCode" to versionCode,
        )
    }

    private fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            activity.packageManager.canRequestPackageInstalls()

    private fun openInstallSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val intent =
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${activity.packageName}"),
            )
        return try {
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun install(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.error("invalid_path", "APK path is required.", null)
            return
        }
        try {
            val file = File(path).canonicalFile
            val cacheRoot = activity.cacheDir.canonicalFile
            if (!file.toPath().startsWith(cacheRoot.toPath())) {
                result.error("invalid_path", "APK must be inside the app cache.", null)
                return
            }
            val uri =
                FileProvider.getUriForFile(
                    activity,
                    "${activity.packageName}.apk_provider",
                    file,
                )
            val intent =
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            activity.startActivity(intent)
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.error("installer_unavailable", "No package installer is available.", null)
        } catch (error: Exception) {
            result.error("install_failed", error.message, null)
        }
    }
}
