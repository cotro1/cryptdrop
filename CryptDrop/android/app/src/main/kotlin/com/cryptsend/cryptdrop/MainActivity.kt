package com.cryptsend.cryptdrop

import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.cryptsend.cryptdrop/storage"
        private const val SUB_DIR = "CryptDrop"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "publishToDownloads" -> {
                        val src = call.argument<String>("sourcePath")
                        val name = call.argument<String>("displayName")
                        if (src.isNullOrEmpty() || name.isNullOrEmpty()) {
                            result.error("bad_args", "缺少 sourcePath / displayName", null)
                        } else {
                            try {
                                result.success(publishToDownloads(File(src), sanitizeFileName(name)))
                            } catch (e: Exception) {
                                result.error("publish_failed", e.message ?: e.javaClass.simpleName, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** 把已校验通过的临时文件写入用户可见的公共「下载/CryptDrop/」目录，返回展示路径。 */
    private fun publishToDownloads(src: File, name: String): String {
        if (!src.isFile) throw IllegalStateException("临时文件不存在")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return publishMediaStore(src, name)
        }
        return publishLegacy(src, name)
    }

    /** Android 10+ 走 MediaStore.Downloads，无需存储权限，文件出现在文件管理器的「下载」里。 */
    private fun publishMediaStore(src: File, name: String): String {
        val resolver = applicationContext.contentResolver
        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val relPath = Environment.DIRECTORY_DOWNLOADS + "/" + SUB_DIR + "/"
        val existing = HashSet<String>()
        try {
            resolver.query(
                collection,
                arrayOf(MediaStore.Downloads.DISPLAY_NAME),
                MediaStore.Downloads.RELATIVE_PATH + " LIKE ?",
                arrayOf("$relPath%"),
                null,
            )?.use { c ->
                val idx = c.getColumnIndex(MediaStore.Downloads.DISPLAY_NAME)
                while (c.moveToNext()) {
                    if (idx >= 0) c.getString(idx)?.let { existing.add(it) }
                }
            }
        } catch (_: Exception) {
            // 查询不到其他应用的同名文件时按无冲突处理，MediaStore 会自行处理重名
        }
        val finalName = uniqueName(name, existing)
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, finalName)
            put(MediaStore.Downloads.MIME_TYPE, mimeTypeOf(finalName))
            put(MediaStore.Downloads.RELATIVE_PATH, relPath)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values)
            ?: throw IllegalStateException("无法在系统下载目录创建文件")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                src.inputStream().use { input -> input.copyTo(out) }
            } ?: throw IllegalStateException("无法打开系统下载目录输出流")
            val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
            resolver.update(uri, done, null, null)
        } catch (e: Exception) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Exception) {
            }
            throw e
        }
        return "下载/" + SUB_DIR + "/" + finalName
    }

    /** Android 9 及以下：直接写公共下载目录。 */
    @Suppress("DEPRECATION")
    private fun publishLegacy(src: File, name: String): String {
        val base = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val dir = File(base, SUB_DIR)
        if (!dir.isDirectory && !dir.mkdirs()) {
            throw IllegalStateException("无法创建保存目录 ${dir.absolutePath}")
        }
        val target = uniqueFile(dir, name)
        src.inputStream().use { input -> target.outputStream().use { output -> input.copyTo(output) } }
        return "下载/" + SUB_DIR + "/" + target.name
    }

    private fun sanitizeFileName(name: String): String {
        var n = name.replace('/', '_').replace('\\', '_').replace("\u0000", "_").trim()
        if (n.isEmpty() || n == "." || n == "..") n = "cryptdrop_file"
        if (n.length > 180) {
            val dot = n.lastIndexOf('.')
            n = if (dot > 0 && n.length - dot <= 16) n.substring(0, 180) + n.substring(dot) else n.substring(0, 180)
        }
        return n
    }

    private fun uniqueName(name: String, used: Set<String>): String {
        if (name !in used) return name
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (true) {
            val cand = "$base ($i)$ext"
            if (cand !in used) return cand
            i++
        }
    }

    private fun uniqueFile(dir: File, name: String): File {
        var f = File(dir, name)
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (f.exists()) {
            f = File(dir, "$base ($i)$ext")
            i++
        }
        return f
    }

    private fun mimeTypeOf(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
        return when (ext) {
            "txt", "log", "md", "csv" -> "text/plain"
            "json" -> "application/json"
            "png" -> "image/png"
            "jpg", "jpeg" -> "image/jpeg"
            "gif" -> "image/gif"
            "webp" -> "image/webp"
            "mp4" -> "video/mp4"
            "mp3" -> "audio/mpeg"
            "pdf" -> "application/pdf"
            "zip" -> "application/zip"
            "apk" -> "application/vnd.android.package-archive"
            else -> "application/octet-stream"
        }
    }
}
