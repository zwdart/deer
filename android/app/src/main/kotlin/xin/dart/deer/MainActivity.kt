package xin.dart.deer

import android.app.DownloadManager
import android.content.ClipboardManager
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

private const val APK_MIME = "application/vnd.android.package-archive"
private const val DOWNLOAD_SUBDIR = "xin.dart.deer"

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "xin.dart.deer/mobile",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticast" -> {
                    try {
                        if (multicastLock == null) {
                            val wifi = applicationContext.getSystemService(
                                Context.WIFI_SERVICE,
                            ) as WifiManager
                            multicastLock = wifi.createMulticastLock("deer-multicast").apply {
                                setReferenceCounted(false)
                            }
                        }
                        val lock = multicastLock
                        if (lock != null && !lock.isHeld) lock.acquire()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("multicast", e.message, null)
                    }
                }

                "releaseMulticast" -> {
                    try {
                        multicastLock?.let { if (it.isHeld) it.release() }
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("multicast", e.message, null)
                    }
                }

                "getClipboardImage" -> result.success(readClipboardImage())

                "saveToPublicDownloads" -> {
                    val path = call.argument<String>("path").orEmpty()
                    val name = call.argument<String>("name").orEmpty()
                    val mime = call.argument<String>("mime").orEmpty()
                    Thread {
                        try {
                            val saved = saveToPublicDownloads(path, name, mime)
                            runOnUiThread { result.success(saved) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("save", e.message, null) }
                        }
                    }.start()
                }

                "openUrlWithChooser" -> {
                    val raw = call.argument<String>("url").orEmpty()
                    val uri = try {
                        Uri.parse(raw)
                    } catch (_: Exception) {
                        null
                    }
                    if (uri == null ||
                        (uri.scheme != "http" && uri.scheme != "https")
                    ) {
                        result.success(false)
                    } else {
                        val view = Intent(Intent.ACTION_VIEW, uri)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        val hasHandler = try {
                            packageManager.queryIntentActivities(view, 0).isNotEmpty()
                        } catch (_: Exception) {
                            false
                        }
                        if (!hasHandler) {
                            result.success(false)
                        } else {
                            val chooser = Intent.createChooser(view, null)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            try {
                                startActivity(chooser)
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        }
                    }
                }

                "openFolder" -> {
                    try {
                        val uri = DocumentsContract.buildDocumentUri(
                            "com.android.externalstorage.documents",
                            "primary:Download/$DOWNLOAD_SUBDIR",
                        )
                        startActivity(
                            Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR)
                                addFlags(
                                    Intent.FLAG_ACTIVITY_NEW_TASK or
                                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                                )
                            },
                        )
                        result.success(true)
                    } catch (_: Exception) {
                        try {
                            startActivity(
                                Intent(DownloadManager.ACTION_VIEW_DOWNLOADS)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                }

                "canInstallUnknownApps" -> {
                    result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            packageManager.canRequestPackageInstalls(),
                    )
                }

                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.success(false)
                    } else {
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName"),
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("installSettings", e.message, null)
                        }
                    }
                }

                "installApk" -> {
                    val path = call.argument<String>("path").orEmpty()
                    val outcome = try {
                        installApk(path)
                    } catch (e: Exception) {
                        mapOf("status" to "error", "detail" to (e.message ?: "exception"))
                    }
                    result.success(outcome)
                }

                "deviceLabel" -> {
                    val manufacturer = Build.MANUFACTURER.orEmpty().trim()
                    val model = Build.MODEL.orEmpty().trim()
                    val label = when {
                        manufacturer.isEmpty() -> model
                        model.startsWith(manufacturer, ignoreCase = true) -> model
                        else -> "$manufacturer $model"
                    }
                    result.success(label.ifEmpty { "Android" })
                }

                else -> result.notImplemented()
            }
        }
    }

    /// 把 APK 交给系统软件包安装程序。
    ///
    /// 新版 Android 的安装校验要求：
    /// 1. Android 8+ 必须由用户对本应用授予「安装未知应用」权限；
    /// 2. 安装程序必须能通过 content:// URI 读取文件，file:// 与私有目录直传会被拒绝；
    /// 3. MIME 必须是 application/vnd.android.package-archive。
    ///
    /// URI 优先取公共 Download/xin.dart.deer 下 MediaStore 的 content://（与文件管理器一致，
    /// 系统可长期读取），退回本应用 FileProvider；找不到安装程序时返回 no_installer。
    private fun installApk(path: String): Map<String, String> {
        val source = File(path)
        if (path.isEmpty() || !source.exists()) {
            return mapOf("status" to "missing")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            val settingsOpened = try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                true
            } catch (_: Exception) {
                false
            }
            return mapOf(
                "status" to "permission",
                "settingsOpened" to settingsOpened.toString(),
            )
        }

        val uri = resolveInstallUri(source)
            ?: return mapOf("status" to "error", "detail" to "no readable uri")
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, APK_MIME)
            addCategory(Intent.CATEGORY_DEFAULT)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val handlers = try {
            packageManager.queryIntentActivities(intent, 0)
        } catch (_: Exception) {
            emptyList()
        }
        if (handlers.isEmpty()) {
            return mapOf("status" to "no_installer")
        }
        return try {
            startActivity(intent)
            mapOf("status" to "ok")
        } catch (e: Exception) {
            mapOf("status" to "error", "detail" to (e.message ?: "start failed"))
        }
    }

    /// 优先从 MediaStore 记录取 content:// URI（与文件管理器一致，系统可长期读取），
    /// 找不到再退回本应用 FileProvider（覆盖应用私有目录里的文件）。
    private fun resolveInstallUri(source: File): Uri? {
        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Downloads.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Files.getContentUri("external")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/$DOWNLOAD_SUBDIR/"
            queryMediaStoreUri(
                collection,
                "${MediaStore.MediaColumns.RELATIVE_PATH}=? AND ${MediaStore.MediaColumns.DISPLAY_NAME}=?",
                arrayOf(relativePath, source.name),
            )?.let { return it }
        }
        queryMediaStoreUri(
            collection,
            "${MediaStore.MediaColumns.DATA}=?",
            arrayOf(source.absolutePath),
        )?.let { return it }
        return try {
            FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                source,
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun queryMediaStoreUri(
        collection: Uri,
        selection: String,
        selectionArgs: Array<String>,
    ): Uri? {
        return try {
            contentResolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                selection,
                selectionArgs,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val id = cursor.getLong(
                        cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID),
                    )
                    ContentUris.withAppendedId(collection, id)
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun saveToPublicDownloads(path: String, name: String, mime: String): String? {
        val source = File(path)
        if (!source.exists()) return null
        val displayName = name.ifBlank { source.name }
        // 接收方拿到的 mime 可能为空或被对端写成 octet-stream；
        // APK 必须写成标准 MIME，否则 MediaStore 里的记录会被「打开方式」错配，
        // 安装程序也可能拒绝解析。
        val type = if (displayName.lowercase(Locale.ROOT).endsWith(".apk")) {
            APK_MIME
        } else {
            mime.ifBlank { "application/octet-stream" }
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                put(MediaStore.MediaColumns.MIME_TYPE, type)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$DOWNLOAD_SUBDIR")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return null
            try {
                val out = resolver.openOutputStream(uri) ?: run {
                    resolver.delete(uri, null, null)
                    return null
                }
                out.use { target ->
                    source.inputStream().use { it.copyTo(target) }
                }
                resolver.update(
                    uri,
                    ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                    null,
                    null,
                )
                var savedName = displayName
                resolver.query(
                    uri,
                    arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        savedName = cursor.getString(0) ?: displayName
                    }
                }
                "Download/$DOWNLOAD_SUBDIR/$savedName"
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                DOWNLOAD_SUBDIR,
            )
            if (!dir.exists() && !dir.mkdirs()) return null
            var target = File(dir, displayName)
            if (target.exists()) {
                val base = displayName.substringBeforeLast('.', displayName)
                val ext = displayName.substringAfterLast('.', "")
                var index = 1
                while (target.exists()) {
                    val candidate =
                        if (ext.isEmpty()) "$base ($index)" else "$base ($index).$ext"
                    target = File(dir, candidate)
                    index++
                }
            }
            source.copyTo(target)
            target.absolutePath
        }
    }

    private fun readClipboardImage(): ByteArray? {
        val clipboard = getSystemService(
            Context.CLIPBOARD_SERVICE,
        ) as? ClipboardManager ?: return null
        val clip = clipboard.primaryClip ?: return null
        for (i in 0 until clip.itemCount) {
            val item = clip.getItemAt(i)
            val uri = item.uri ?: item.text?.toString()?.let { raw ->
                if (raw.startsWith("content://") || raw.startsWith("file://")) {
                    Uri.parse(raw)
                } else {
                    null
                }
            } ?: continue
            try {
                val mime = contentResolver.getType(uri)
                    ?: clip.description?.getMimeType(i)
                if (mime != null && !mime.startsWith("image/")) continue
                val bytes = if (uri.scheme == "file") {
                    val path = uri.path ?: continue
                    File(path).readBytes()
                } else {
                    contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: continue
                }
                if (bytes.isNotEmpty()) return bytes
            } catch (_: Exception) {
            }
        }
        return null
    }

    override fun onDestroy() {
        try {
            multicastLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
        multicastLock = null
        super.onDestroy()
    }
}
