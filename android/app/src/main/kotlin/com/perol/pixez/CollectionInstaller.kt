package com.perol.pixez

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

@Suppress("DEPRECATION")
internal object CollectionInstaller {
    private fun signers(info: PackageInfo) = if (Build.VERSION.SDK_INT >= 28) {
        info.signingInfo?.apkContentsSigners?.toSet().orEmpty()
    } else {
        info.signatures?.toSet().orEmpty()
    }

    private fun version(info: PackageInfo): Long = if (Build.VERSION.SDK_INT >= 28) {
        info.longVersionCode
    } else {
        info.versionCode.toLong()
    }

    private fun valid(activity: Activity, apk: File, expected: Int): Boolean {
        val pm = activity.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else PackageManager.GET_SIGNATURES

        val current = pm.getPackageInfo(activity.packageName, flags)
        val next = pm.getPackageArchiveInfo(apk.path, flags) ?: return false
        val certificates = signers(current)
        return next.packageName == current.packageName &&
            next.versionName?.endsWith(" Collections $expected") == true &&
            version(next) > version(current) &&
            certificates.isNotEmpty() && certificates == signers(next)
    }

    fun register(activity: Activity, messenger: BinaryMessenger) {
        if (activity.packageName != "com.perol.pixez.library.debug") return
        MethodChannel(messenger, "pixez/collections/update").setMethodCallHandler { call, result ->
            val expected = call.arguments as? Int
            if (call.method != "install" || expected == null) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val apk = File(activity.cacheDir, "collection-updates/update.apk")
            thread(name = "verify-collection-update") {
                val verified = runCatching { valid(activity, apk, expected) }.getOrDefault(false)
                activity.runOnUiThread {
                    if (!verified) {
                        result.error("invalid_apk", "Package verification failed", null)
                    } else try {
                        val uri = FileProvider.getUriForFile(
                            activity, activity.packageName + ".flutter_inappwebview.fileprovider", apk
                        )
                        val intent = Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        activity.startActivity(intent)
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("installer_unavailable", "Cannot open installer", null)
                    }
                }
            }
        }
    }
}
