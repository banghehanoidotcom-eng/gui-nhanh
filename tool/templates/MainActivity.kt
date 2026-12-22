package __PACKAGE__

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Gửi Nhanh - phần Android:
 *  - giữ MulticastLock để nhận được gói tìm thiết bị (UDP multicast)
 *  - xin quyền ghi bộ nhớ trên Android 10 trở xuống
 *  - nhận tệp/văn bản từ menu "Chia sẻ" của ứng dụng khác (Thư viện ảnh, Zalo, Chrome...)
 *  - báo cho Thư viện quét ảnh/video vừa nhận (scanMedia)
 */
class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    private var channel: MethodChannel? = null
    private var dartReady = false
    private var pendingShare: Map<String, Any?>? = null
    private val io: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticastLock" -> {
                    acquireMulticastLock()
                    result.success(true)
                }
                "releaseMulticastLock" -> {
                    releaseMulticastLock()
                    result.success(true)
                }
                "ensureStoragePermission" -> ensureStoragePermission(result)
                "scanMedia" -> {
                    // Báo cho Thư viện biết có ảnh/video mới (bắt buộc trên Android 10 trở xuống).
                    val path = call.argument<String>("path")
                    val mime = call.argument<String>("mime")
                    if (path == null) {
                        result.success(false)
                    } else {
                        MediaScannerConnection.scanFile(
                            applicationContext,
                            arrayOf(path),
                            if (mime != null) arrayOf(mime) else null,
                            null
                        )
                        result.success(true)
                    }
                }
                "getInitialShare" -> {
                    // Dart đã sẵn sàng: từ giờ chia sẻ mới được đẩy thẳng qua "onShare".
                    dartReady = true
                    result.success(pendingShare)
                    pendingShare = null
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) handleShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
    }

    // ------------------------------------------------------------------ Chia sẻ

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        val uris = ArrayList<Uri>()
        if (action == Intent.ACTION_SEND) {
            streamExtra(intent)?.let { uris.add(it) }
        } else {
            streamListExtra(intent)?.let { uris.addAll(it) }
        }
        if (uris.isEmpty()) {
            // Một số ứng dụng chỉ đưa tệp qua ClipData.
            val clip = intent.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i).uri?.let { uris.add(it) }
                }
            }
        }
        // Có tệp thì bỏ qua chữ đi kèm (thường là chú thích/đường link của ứng dụng nguồn).
        val text = if (uris.isEmpty()) intent.getStringExtra(Intent.EXTRA_TEXT) else null

        // Đánh dấu đã xử lý để không nhận lại lần nữa.
        intent.action = Intent.ACTION_MAIN

        if (uris.isEmpty() && text.isNullOrBlank()) return
        if (uris.isEmpty()) {
            deliver(mapOf("files" to emptyList<Map<String, Any?>>(), "text" to text))
            return
        }

        if (dartReady) channel?.invokeMethod("onShareLoading", uris.size)
        io.execute {
            val files = ArrayList<Map<String, Any?>>()
            val dir = prepareShareDir()
            for ((index, uri) in uris.withIndex()) {
                try {
                    copyUri(uri, dir, index)?.let { files.add(it) }
                } catch (e: Exception) {
                    // Bỏ qua tệp không đọc được.
                }
            }
            val payload = mapOf<String, Any?>("files" to files, "text" to null)
            mainHandler.post { deliver(payload) }
        }
    }

    private fun deliver(payload: Map<String, Any?>) {
        val ch = channel
        if (dartReady && ch != null) {
            ch.invokeMethod("onShare", payload)
        } else {
            pendingShare = payload
        }
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 34) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        }

    @Suppress("DEPRECATION")
    private fun streamListExtra(intent: Intent): List<Uri>? =
        if (Build.VERSION.SDK_INT >= 34) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
        }

    /** Thư mục tạm cho lượt chia sẻ này; dọn các lượt cũ hơn 1 ngày. */
    private fun prepareShareDir(): File {
        val root = File(cacheDir, "shared")
        val now = System.currentTimeMillis()
        root.listFiles()?.forEach { old ->
            if (now - old.lastModified() > DAY_MS) old.deleteRecursively()
        }
        val dir = File(root, now.toString())
        dir.mkdirs()
        return dir
    }

    /** Chép một tệp content:// vào bộ nhớ đệm để phần Dart đọc được. */
    private fun copyUri(uri: Uri, dir: File, index: Int): Map<String, Any?>? {
        var name: String? = null
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val col = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (col >= 0) name = c.getString(col)
                }
            }
        } catch (e: Exception) {
            // Một số nguồn không hỗ trợ truy vấn tên.
        }
        if (name.isNullOrBlank()) name = uri.lastPathSegment?.substringAfterLast('/')

        var safe = (name ?: "").replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "_").trim()
        if (safe.isEmpty()) safe = "tep_${index + 1}"
        if (!safe.contains('.')) {
            val mime = try { contentResolver.getType(uri) } catch (e: Exception) { null }
            val ext = if (mime != null) MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) else null
            if (!ext.isNullOrEmpty()) safe = "$safe.$ext"
        }

        var dest = File(dir, safe)
        var n = 1
        while (dest.exists()) {
            val dot = safe.lastIndexOf('.')
            dest = if (dot > 0) {
                File(dir, "${safe.substring(0, dot)} ($n)${safe.substring(dot)}")
            } else {
                File(dir, "$safe ($n)")
            }
            n++
        }

        val input = contentResolver.openInputStream(uri) ?: return null
        input.use { inp ->
            FileOutputStream(dest).use { out -> inp.copyTo(out, 256 * 1024) }
        }
        return mapOf("path" to dest.absolutePath, "name" to dest.name, "size" to dest.length())
    }

    // --------------------------------------------------------------- Multicast

    private fun acquireMulticastLock() {
        if (multicastLock?.isHeld == true) return
        try {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
            val lock = wifi.createMulticastLock("gui_nhanh")
            lock.setReferenceCounted(false)
            lock.acquire()
            multicastLock = lock
        } catch (e: Exception) {
            // Thiết bị không có Wi-Fi hoặc thiếu quyền: bỏ qua, vẫn còn cách quét IP.
        }
    }

    private fun releaseMulticastLock() {
        try {
            multicastLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
        }
        multicastLock = null
    }

    // ------------------------------------------------------------ Quyền lưu trữ

    private fun ensureStoragePermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Build.VERSION.SDK_INT > Build.VERSION_CODES.Q) {
            result.success(true)
            return
        }
        if (checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), STORAGE_REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == STORAGE_REQUEST_CODE) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    override fun onDestroy() {
        releaseMulticastLock()
        io.shutdown()
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "gui_nhanh/native"
        private const val STORAGE_REQUEST_CODE = 4317
        private const val DAY_MS = 24L * 60 * 60 * 1000
    }
}
