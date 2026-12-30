package com.bifu.app

import android.Manifest
import android.app.Activity
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.util.Rational
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val cookieChannel = "bifu/cookies"
    private val mediaChannel = "bifu/media"
    private val browserChannel = "bifu/browser"
    private val deepLinkEventChannel = "bifu/deeplink"
    private val shareChannel = "bifu/share"
    private val schedulerChannel = "bifu/scheduler"
    private val updateChannel = "bifu/update"
    private val predictiveBackChannel = "bifu/predictive_back"
    private val playerChannel = "bifu/player"
    private val networkChannel = "bifu/network"
    private val backupChannel = "bifu/backup"
    private val storageRequestCode = 0x4d45
    private val createDocRequestCode = 0x4d46
    private val openDocRequestCode = 0x4d47
    private var pendingPlayerChannel: MethodChannel? = null
    private var pendingBackupContent: String? = null
    private var pendingBackupResult: MethodChannel.Result? = null

    private val predictiveBackEdgeCompat: Boolean by lazy { isDomesticRom() }
    private var predictiveBackEnabled = true
    private var predictiveBackCanPop = false
    private var predictiveBackArmed = true
    private var predictiveBackNativeUsable = false
    private var predictiveBackTouchY = -1f
    private var nativeBackProgressDetected = false
    private var exclusionLayoutListener: View.OnLayoutChangeListener? = null

    private var pendingSave: (() -> Unit)? = null
    private var pendingSaveFailure: ((String) -> Unit)? = null
    private var initialDeepLink: String? = null
    private var deepLinkSink: EventChannel.EventSink? = null

    private val cookieUrls = linkedMapOf(
        "https://www.zhihu.com" to ".zhihu.com",
        "https://zhuanlan.zhihu.com" to ".zhihu.com",
        "https://api.zhihu.com" to ".zhihu.com",
    )

    /**
     * 系统只允许单侧申报 200dp 的排除区，不能一次覆盖整屏。手指按下时记下
     * 它的纵向位置，把合法的排除窗口移到那里；下一次从该高度边缘起手，
     * Flutter 的整屏兜底识别器就能接到跟手事件（#33）。
     */
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN &&
            predictiveBackEdgeCompat &&
            predictiveBackEnabled &&
            predictiveBackCanPop &&
            predictiveBackArmed &&
            !predictiveBackNativeUsable
        ) {
            val height = window?.decorView?.height ?: 0
            if (height > 0) {
                val y = ev.y.coerceIn(0f, height.toFloat())
                if (predictiveBackTouchY < 0f || kotlin.math.abs(y - predictiveBackTouchY) >= 1f) {
                    predictiveBackTouchY = y
                    updatePredictiveBackExclusion()
                }
            }
        }
        return super.dispatchTouchEvent(ev)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = intent.dataString?.takeIf { it.isNotBlank() } ?: return
        val sink = deepLinkSink
        if (sink != null) {
            runOnUiThread { sink.success(link) }
        } else {
            initialDeepLink = link
        }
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

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, deepLinkEventChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    deepLinkSink = events
                }

                override fun onCancel(arguments: Any?) {
                    deepLinkSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareText" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val subject = call.argument<String>("subject")
                        result.success(shareText(text, subject))
                    }
                    "shareImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val name = call.argument<String>("name") ?: defaultName("jpg")
                        if (bytes == null || bytes.isEmpty()) {
                            result.success(false)
                        } else {
                            result.success(shareImage(bytes, name))
                        }
                    }
                    "shareImages" -> {
                        val raw = call.argument<List<Map<String, Any?>>>("images").orEmpty()
                        val subject = call.argument<String>("subject")
                        result.success(shareImages(raw, subject))
                    }
                    "shareContent" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val raw = call.argument<List<Map<String, Any?>>>("images").orEmpty()
                        val subject = call.argument<String>("subject")
                        result.success(shareContent(text, raw, subject))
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
                        "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("update_failed", t.message ?: "安装流程异常", null)
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, predictiveBackChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "probe" -> {
                        result.success(
                            mapOf(
                                "domestic" to predictiveBackEdgeCompat,
                                "nativeUsable" to predictiveBackNativeUsable,
                                "sdk" to Build.VERSION.SDK_INT,
                            ),
                        )
                    }
                    "setState" -> {
                        predictiveBackEnabled = call.argument<Boolean>("enabled") ?: true
                        predictiveBackCanPop = call.argument<Boolean>("canPop") ?: false
                        predictiveBackArmed = call.argument<Boolean>("armed") ?: true
                        predictiveBackNativeUsable =
                            call.argument<Boolean>("nativeUsable") ?: false
                        updatePredictiveBackExclusion()
                        result.success(null)
                    }
                    "nativeProgressDetected" -> {
                        nativeBackProgressDetected = true
                        updatePredictiveBackExclusion()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        installPredictiveBackLayoutListener()

        val playerMc = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, playerChannel)
        pendingPlayerChannel = playerMc
        playerMc.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "setKeepScreenOn" -> {
                        val keep = call.argument<Boolean>("on") ?: false
                        runOnUiThread {
                            if (keep) {
                                window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        }
                        result.success(true)
                    }
                    "getBrightness" -> {
                        val raw = window?.attributes?.screenBrightness ?: -1f
                        val value = if (raw < 0f) {
                            try {
                                Settings.System.getInt(
                                    contentResolver,
                                    Settings.System.SCREEN_BRIGHTNESS,
                                ) / 255.0
                            } catch (_: Throwable) {
                                0.5
                            }
                        } else {
                            raw.toDouble()
                        }
                        result.success(value.coerceIn(0.0, 1.0))
                    }
                    "setBrightness" -> {
                        val value = call.argument<Double>("value") ?: -1.0
                        runOnUiThread {
                            val attrs = window?.attributes ?: return@runOnUiThread
                            attrs.screenBrightness = if (value < 0.0) {
                                WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                            } else {
                                value.toFloat().coerceIn(0.01f, 1.0f)
                            }
                            window?.attributes = attrs
                        }
                        result.success(true)
                    }
                    "getVolume" -> {
                        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                        val cur = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
                        result.success((cur.toDouble() / max.toDouble()).coerceIn(0.0, 1.0))
                    }
                    "setVolume" -> {
                        val value = (call.argument<Double>("value") ?: 0.5).coerceIn(0.0, 1.0)
                        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                        val target = (value * max).toInt().coerceIn(0, max)
                        audio.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
                        result.success(true)
                    }
                    "enterPip" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                        ) {
                            val w = (call.argument<Int>("width") ?: 16).coerceAtLeast(1)
                            val h = (call.argument<Int>("height") ?: 9).coerceAtLeast(1)
                            val aspect = (w.toFloat() / h.toFloat()).coerceIn(0.42f, 2.39f)
                            val rational = Rational((aspect * 1000).toInt(), 1000)
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(rational)
                                .build()
                            result.success(enterPictureInPictureMode(params))
                        } else {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (t: Throwable) {
                result.error("player_failed", t.message, null)
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bifu/image_tiler")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "probeSize" -> {
                        val path = call.argument<String>("path").orEmpty()
                        result.success(probeImageSize(path))
                    }
                    "decodeRegion" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val left = call.argument<Number>("left")?.toInt() ?: 0
                        val top = call.argument<Number>("top")?.toInt() ?: 0
                        val width = call.argument<Number>("width")?.toInt() ?: 0
                        val height = call.argument<Number>("height")?.toInt() ?: 0
                        val targetWidth = call.argument<Number>("targetWidth")?.toInt() ?: 1080
                        Thread {
                            val bytes = decodeImageRegionPng(path, left, top, width, height, targetWidth)
                            runOnUiThread { result.success(bytes) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, networkChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isMetered" -> {
                        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                        result.success(cm?.isActiveNetworkMetered ?: false)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backupChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "exportJson" -> {
                        val content = call.argument<String>("content").orEmpty()
                        val fileName = call.argument<String>("fileName") ?: "bifu_backup.json"
                        if (pendingBackupResult != null) {
                            result.error("busy", "已有文件操作进行中", null)
                            return@setMethodCallHandler
                        }
                        pendingBackupContent = content
                        pendingBackupResult = result
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/json"
                            putExtra(Intent.EXTRA_TITLE, fileName)
                        }
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, createDocRequestCode)
                        } catch (t: Throwable) {
                            pendingBackupContent = null
                            pendingBackupResult = null
                            result.error("export_failed", t.message ?: "无法打开文件保存器", null)
                        }
                    }
                    "importJson" -> {
                        if (pendingBackupResult != null) {
                            result.error("busy", "已有文件操作进行中", null)
                            return@setMethodCallHandler
                        }
                        pendingBackupResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/plain"))
                        }
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, openDocRequestCode)
                        } catch (t: Throwable) {
                            pendingBackupResult = null
                            result.error("import_failed", t.message ?: "无法打开文件选择器", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pendingPlayerChannel?.invokeMethod("onPipChanged", isInPictureInPictureMode)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == createDocRequestCode || requestCode == openDocRequestCode) {
            val callback = pendingBackupResult
            val contentToWrite = pendingBackupContent
            pendingBackupResult = null
            pendingBackupContent = null
            if (callback == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                callback.success(null)
                return
            }
            val uri = data.data!!
            try {
                if (requestCode == createDocRequestCode) {
                    contentResolver.openOutputStream(uri)?.use { out ->
                        out.write((contentToWrite ?: "").toByteArray(Charsets.UTF_8))
                    } ?: throw IllegalStateException("无法写入目标文件")
                    callback.success(uri.toString())
                } else {
                    val text = contentResolver.openInputStream(uri)?.use { input ->
                        input.bufferedReader(Charsets.UTF_8).readText()
                    } ?: throw IllegalStateException("无法读取所选文件")
                    callback.success(text)
                }
            } catch (t: Throwable) {
                callback.error("backup_io_failed", t.message ?: "文件读写失败", null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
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

    private fun shareImage(bytes: ByteArray, name: String): Boolean {
        return try {
            val dir = File(cacheDir, "shared_images").apply { mkdirs() }
            val safeName = name.replace(Regex("[^a-zA-Z0-9._-]"), "_")
            val file = File(dir, safeName)
            file.writeBytes(bytes)
            val ext = safeName.substringAfterLast('.', "jpg").lowercase(Locale.US)
            val mime = when (ext) {
                "png" -> "image/png"
                "webp" -> "image/webp"
                "gif" -> "image/gif"
                else -> "image/jpeg"
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = mime
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                clipData = ClipData.newRawUri("image", uri)
            }
            startActivity(Intent.createChooser(intent, "分享图片"))
            true
        } catch (_: Throwable) {
            false
        }
    }

    private data class SharedImage(val uri: Uri, val mime: String)

    /// 把 Dart 侧传来的图片写到 cache/shared_images 并换成 content:// URI。
    private fun writeSharedImages(raw: List<Map<String, Any?>>): List<SharedImage> {
        val dir = File(cacheDir, "shared_images").apply { mkdirs() }
        val stamp = System.currentTimeMillis()
        val out = mutableListOf<SharedImage>()
        raw.forEachIndexed { index, item ->
            val bytes = item["bytes"] as? ByteArray
            if (bytes == null || bytes.isEmpty()) return@forEachIndexed
            val rawName = (item["name"] as? String)?.takeIf { it.isNotBlank() }
                ?: "bifu_share_$index.jpg"
            val safeName = rawName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
            val file = File(dir, "${stamp}_${index}_$safeName")
            file.writeBytes(bytes)
            val ext = safeName.substringAfterLast('.', "jpg").lowercase(Locale.US)
            val mime = when (ext) {
                "png" -> "image/png"
                "webp" -> "image/webp"
                "gif" -> "image/gif"
                else -> "image/jpeg"
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            out.add(SharedImage(uri, mime))
        }
        return out
    }

    private fun applyImageIntent(intent: Intent, images: List<SharedImage>) {
        // 用 */* 作为统一类型：同时携带 EXTRA_TEXT 与 EXTRA_STREAM 时，
        // 接收方（如 Obsidian 的分享入口）才能按 text/* 或 image/* 都匹配到。
        intent.type = "*/*"
        val uris = ArrayList(images.map { it.uri })
        if (images.size == 1) {
            intent.putExtra(Intent.EXTRA_STREAM, uris[0])
        } else {
            intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        }
        val clip = ClipData.newUri(contentResolver, "image", uris[0])
        for (i in 1 until uris.size) {
            clip.addItem(ClipData.Item(uris[i]))
        }
        intent.clipData = clip
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    private fun shareImages(raw: List<Map<String, Any?>>, subject: String?): Boolean {
        return try {
            val images = writeSharedImages(raw)
            if (images.isEmpty()) return false
            val action = if (images.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE
            val intent = Intent(action)
            applyImageIntent(intent, images)
            if (!subject.isNullOrBlank()) intent.putExtra(Intent.EXTRA_SUBJECT, subject)
            startActivity(Intent.createChooser(intent, "分享图片"))
            true
        } catch (_: Throwable) {
            false
        }
    }

    /// 文字 + 图片一起分享。图片为空时退化为纯文字分享；文字为空时退化为纯图片分享。
    private fun shareContent(
        text: String,
        raw: List<Map<String, Any?>>,
        subject: String?,
    ): Boolean {
        if (raw.isEmpty()) return shareText(text, subject)
        return try {
            val images = writeSharedImages(raw)
            if (images.isEmpty()) return shareText(text, subject)
            val action = if (images.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE
            val intent = Intent(action)
            applyImageIntent(intent, images)
            if (text.isNotBlank()) {
                intent.putExtra(Intent.EXTRA_TEXT, text)
            }
            if (!subject.isNullOrBlank()) {
                intent.putExtra(Intent.EXTRA_SUBJECT, subject)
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

    // ---- Android 14+ 预测性返回：国产 ROM 拇指区双缘手势避让 ----

    private fun isDomesticRom(): Boolean {
        val manufacturer = Build.MANUFACTURER.lowercase(Locale.US)
        val brand = Build.BRAND.lowercase(Locale.US)
        val display = Build.DISPLAY.lowercase(Locale.US)
        val tokens = listOf(
            "oppo", "oneplus", "realme", "coloros", "oxygenos",
            "xiaomi", "redmi", "poco", "hyperos", "miui",
            "vivo", "iqoo", "originos", "funtouch",
            "honor", "magicos", "huawei", "emui", "harmony",
            "meizu", "flyme", "nubia", "zte",
        )
        return tokens.any { token ->
            manufacturer.contains(token) || brand.contains(token) || display.contains(token)
        }
    }

    private fun installPredictiveBackLayoutListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val decor = window?.decorView ?: return
        if (exclusionLayoutListener == null) {
            val listener = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                updatePredictiveBackExclusion()
            }
            exclusionLayoutListener = listener
            decor.addOnLayoutChangeListener(listener)
        }
        decor.post { updatePredictiveBackExclusion() }
    }

    private fun updatePredictiveBackExclusion() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val decor = window?.decorView ?: return
        if (!predictiveBackEdgeCompat ||
            !predictiveBackEnabled ||
            !predictiveBackCanPop ||
            !predictiveBackArmed ||
            predictiveBackNativeUsable
        ) {
            decor.systemGestureExclusionRects = emptyList()
            return
        }
        val width = decor.width
        val height = decor.height
        if (width <= 0 || height <= 0) return
        val density = resources.displayMetrics.density
        val stripWidth = (24f * density).toInt().coerceAtMost(width)
        val maxExcludeHeight = (200f * density).toInt()
        val rectHeight = maxExcludeHeight.coerceAtMost(height)
        val focusY = if (predictiveBackTouchY >= 0f) {
            predictiveBackTouchY
        } else {
            height * 0.62f
        }
        val top = (focusY - rectHeight / 2f).toInt()
            .coerceIn(0, (height - rectHeight).coerceAtLeast(0))
        // 左右两缘都留：左手模式、RTL 与右缘左滑返回同样能拿到跟手。
        val rects = arrayListOf(Rect(0, top, stripWidth, top + rectHeight))
        if (width > stripWidth * 2) {
            rects.add(Rect(width - stripWidth, top, width, top + rectHeight))
        }
        decor.systemGestureExclusionRects = rects
    }

    // ---- 超长图分块解码（bifu/image_tiler） ----

    private fun probeImageSize(path: String): Map<String, Int>? {
        val file = File(path)
        if (!file.isFile) return null
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, opts)
        if (opts.outWidth <= 0 || opts.outHeight <= 0) return null
        return mapOf("width" to opts.outWidth, "height" to opts.outHeight)
    }

    private fun decodeImageRegionPng(
        path: String,
        left: Int,
        top: Int,
        width: Int,
        height: Int,
        targetWidth: Int,
    ): ByteArray? {
        if (width <= 0 || height <= 0 || !File(path).isFile) return null
        var decoder: BitmapRegionDecoder? = null
        return try {
            decoder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                BitmapRegionDecoder.newInstance(path)
            } else {
                @Suppress("DEPRECATION")
                BitmapRegionDecoder.newInstance(path, false)
            }
            val sample = if (targetWidth > 0 && width > targetWidth) {
                var s = 1
                while (width / (s * 2) >= targetWidth) s *= 2
                s
            } else {
                1
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            val rect = Rect(left, top, left + width, top + height)
            val bitmap = decoder.decodeRegion(rect, opts) ?: return null
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 90, out)
            bitmap.recycle()
            out.toByteArray()
        } catch (_: Throwable) {
            null
        } finally {
            decoder?.recycle()
        }
    }
}
