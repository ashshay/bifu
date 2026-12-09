package com.bifu.app

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val cookieChannel = "bifu/cookies"
    private val mediaChannel = "bifu/media"
    private val browserChannel = "bifu/browser"
    private val shareChannel = "bifu/share"
    private val schedulerChannel = "bifu/scheduler"
    private val updateChannel = "bifu/update"
    private val storageRequestCode = 0x4d45

    private var pendingSave: (() -> Unit)? = null
    private var pendingSaveFailure: ((String) -> Unit)? = null
    private var initialDeepLink: String? = null

    private val cookieUrls = linkedMapOf(
        "https://www.zhihu.com" to ".zhihu.com",
        "https://zhuanlan.zhihu.com" to ".zhihu.com",
        "https://api.zhihu.com" to ".zhihu.com",
    )

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.dataString?.let { initialDeepLink = it }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        intent?.dataString?.let { initialDeepLink = it }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, cookieChannel)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "read" -> result.success(readCookies())
                        "inject" -> {
                            @Suppress("UNCHECKED_CAST")
                            val cookies = call.argument<Map<String, String>>("cookies").orEmpty()
                            plantCookies(cookies)
                            result.success(null)
                        }
                        "clear" -> {
                            val manager = CookieManager.getInstance()
                            manager.removeSessionCookies {
                                manager.removeAllCookies {
                                    manager.flush()
                                    try {
                                        WebStorage.getInstance().deleteAllData()
                                    } catch (_: Throwable) {
                                    }
                                    result.success(null)
                                }
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("cookie_failed", t.message, null)
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val name = call.argument<String>("name") ?: defaultName("jpg")
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("save_failed", "图片内容为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) { insertImage(bytes, name) }
                    }
                    "saveVideo" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val name = call.argument<String>("name") ?: defaultName("mp4")
                        val mime = call.argument<String>("mime") ?: "video/mp4"
                        if (path.isEmpty()) {
                            result.error("save_failed", "视频路径为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) { insertVideo(File(path), name, mime) }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, browserChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "open" -> {
                        val url = call.argument<String>("url").orEmpty()
                        result.success(openInBrowser(url))
                    }
                    "initialLink" -> {
                        val link = initialDeepLink
                        initialDeepLink = null
                        result.success(link)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareText" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val subject = call.argument<String>("subject")
                        result.success(shareText(text, subject))
                    }
                    else -> result.notImplemented()
                }
            }

        // 通知中心的后台周期检查计划：间隔为 0 表示取消。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, schedulerChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "syncNoticeCheck" -> {
                        val minutes = call.argument<Int>("intervalMinutes") ?: 0
                        result.success(
                            BifuScheduleManager.syncNoticeCheck(applicationContext, minutes),
                        )
                    }
                    else -> result.notImplemented()
                }
            }

        // 应用内更新：把内置下载器下好的 APK 交给系统安装器。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updateChannel)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "install" -> {
                            installApk(call.argument<String>("path").orEmpty(), result)
                        }
                        "canInstall" -> result.success(canInstallPackages())
                        "openInstallSettings" -> result.success(openInstallSettings())
                        "inspect" -> result.success(
                            inspectApk(call.argument<String>("path").orEmpty()),
                        )
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("update_failed", t.message ?: "安装流程异常", null)
                }
            }
    }

    private fun readCookies(): Map<String, String> {
        val manager = CookieManager.getInstance()
        manager.flush()
        val merged = linkedMapOf<String, String>()
        for (url in cookieUrls.keys) {
            val raw = manager.getCookie(url) ?: continue
            for (part in raw.split(';')) {
                val trimmed = part.trim()
                val idx = trimmed.indexOf('=')
                if (idx <= 0) continue
                val key = trimmed.substring(0, idx).trim()
                val value = trimmed.substring(idx + 1).trim()
                if (key.isNotEmpty() && value.isNotEmpty()) {
                    merged[key] = value
                }
            }
        }
        return merged
    }

    private fun plantCookies(cookies: Map<String, String>) {
        val manager = CookieManager.getInstance()
        manager.setAcceptCookie(true)
        for ((key, value) in cookies) {
            if (key.isBlank() || value.isBlank()) continue
            manager.setCookie("https://www.zhihu.com", "$key=$value; Domain=.zhihu.com; Path=/")
        }
        manager.flush()
    }

    private fun openInBrowser(url: String): Boolean {
        if (url.isBlank()) return false
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: Throwable) {
            false
        }
    }

    private fun shareText(text: String, subject: String?): Boolean {
        if (text.isBlank()) return false
        return try {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
                if (!subject.isNullOrBlank()) {
                    putExtra(Intent.EXTRA_SUBJECT, subject)
                }
            }
            startActivity(Intent.createChooser(intent, "分享"))
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun saveToGallery(result: MethodChannel.Result, action: () -> String) {
        val runAction = {
            try {
                result.success(action())
            } catch (t: Throwable) {
                result.error("save_failed", t.message ?: "保存失败", null)
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            runAction()
            return
        }
        if (checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED) {
            runAction()
            return
        }
        pendingSave = runAction
        pendingSaveFailure = { msg -> result.error("permission_denied", msg, null) }
        requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), storageRequestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != storageRequestCode) return
        val action = pendingSave
        val fail = pendingSaveFailure
        pendingSave = null
        pendingSaveFailure = null
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            action?.invoke()
        } else {
            fail?.invoke("未授予存储权限")
        }
    }

    private fun insertImage(bytes: ByteArray, name: String): String {
        val ext = name.substringAfterLast('.', "jpg").lowercase()
        val mime = when (ext) {
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            else -> "image/jpeg"
        }
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Bifu")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val resolver = contentResolver
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("无法写入系统相册")
        resolver.openOutputStream(uri)?.use { it.write(bytes) }
            ?: throw IllegalStateException("无法打开相册输出流")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun insertVideo(file: File, name: String, mime: String): String {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, name)
            put(MediaStore.Video.Media.MIME_TYPE, mime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/Bifu")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
        }
        val resolver = contentResolver
        val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("无法写入系统相册")
        resolver.openOutputStream(uri)?.use { out ->
            file.inputStream().use { it.copyTo(out) }
        } ?: throw IllegalStateException("无法打开视频输出流")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Video.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun defaultName(ext: String): String = "bifu_${System.currentTimeMillis()}.$ext"

    // ---- 应用内更新：APK 安装 / 权限 / 解析 ----

    private fun status(status: String, message: String = ""): Map<String, Any?> =
        mapOf("status" to status, "message" to message)

    /// 是否已经允许本应用安装未知来源的包（Android 8.0 以下没有这个开关，恒为 true）。
    private fun canInstallPackages(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    /// 把内置下载器下好的 APK 交给系统安装器。
    ///
    /// 只认 FileProvider 暴露过的目录（`cache/updates`），顺带核对包名与版本号：
    /// 装到别的包、或者拿一个比当前还旧的包去覆盖，都直接拦在应用内。
    private fun installApk(path: String, result: MethodChannel.Result) {
        val file = File(path)
        if (path.isBlank() || !file.isFile || file.length() <= 0L) {
            result.success(status("missing", "安装包不存在，请重新下载"))
            return
        }
        if (!canInstallPackages()) {
            result.success(status("permission_required", "需要允许 Bifu 安装未知应用"))
            return
        }
        val archive = readArchive(file)
        if (archive != null) {
            if (archive.packageName != packageName) {
                result.success(status("failed", "安装包不是 Bifu，已拦截"))
                return
            }
            val current = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0L))
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.getPackageInfo(packageName, 0)
                }
            } catch (t: Throwable) {
                null
            }
            if (current != null && versionCodeOf(archive) < versionCodeOf(current)) {
                result.success(status("older", "安装包版本比当前版本低，已拦截"))
                return
            }
        }
        val uri = try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        } catch (t: Throwable) {
            result.success(status("failed", "安装包不在可共享的缓存目录里，请重新下载"))
            return
        }
        try {
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                clipData = ClipData.newRawUri("apk", uri)
            }
            startActivity(intent)
            result.success(status("started"))
        } catch (t: Throwable) {
            result.success(status("failed", t.message ?: "没有找到系统安装器"))
        }
    }

    /// 拉起「安装未知应用」授权页；个别 ROM 没有这个页面时退回应用详情页。
    private fun openInstallSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val attempts = listOf(
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ),
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName"),
            ),
        )
        for (intent in attempts) {
            try {
                startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Throwable) {
                // 试下一个入口
            }
        }
        return false
    }

    /// 解析 APK 的包名与版本（系统 PackageManager，不依赖任何第三方库）。
    private fun inspectApk(path: String): Map<String, Any?>? {
        if (path.isBlank()) return null
        val archive = readArchive(File(path)) ?: return null
        return mapOf(
            "packageName" to archive.packageName,
            "versionName" to (archive.versionName ?: ""),
            "versionCode" to versionCodeOf(archive),
        )
    }

    private fun readArchive(file: File): android.content.pm.PackageInfo? {
        if (!file.isFile) return null
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageArchiveInfo(
                    file.path,
                    PackageManager.PackageInfoFlags.of(0L),
                )
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageArchiveInfo(file.path, 0)
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun versionCodeOf(info: android.content.pm.PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
}
