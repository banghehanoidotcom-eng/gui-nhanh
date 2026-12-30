package __PACKAGE__

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.MediaScannerConnection
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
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
 *  - giữ app chạy khi tắt màn hình trong lúc truyền tệp (TransferKeepAlive + TransferService)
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
                "startTransfer", "updateTransfer" -> {
                    TransferKeepAlive.show(
                        this,
                        call.argument<String>("title") ?: "Gửi Nhanh",
                        call.argument<String>("text") ?: "",
                        call.argument<Int>("percent") ?: -1,
                        call.argument<Boolean>("upload") ?: false
                    )
                    result.success(true)
                }
                "stopTransfer" -> {
                    TransferKeepAlive.stop(this)
                    result.success(true)
                }
                "moveToBackground" -> {
                    moveTaskToBack(true)
                    result.success(true)
                }
                "ensureNotificationPermission" -> {
                    if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED
                    ) {
                        requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), NOTIFICATION_REQUEST_CODE)
                    }
                    result.success(true)
                }
                "isIgnoringBatteryOptimizations" -> {
                    val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                    result.success(pm?.isIgnoringBatteryOptimizations(packageName) ?: true)
                }
                "requestIgnoreBatteryOptimizations" -> result.success(requestIgnoreBatteryOptimizations())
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

    /** Mở hộp thoại "Bỏ tối ưu pin" cho Gửi Nhanh (hoặc danh sách tối ưu pin nếu không mở được). */
    private fun requestIgnoreBatteryOptimizations(): Boolean {
        return try {
            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            true
        } catch (e: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                true
            } catch (e2: Exception) {
                false
            }
        }
    }

    override fun onStop() {
        Log.i(TransferKeepAlive.TAG, "MainActivity.onStop")
        super.onStop()
    }

    override fun onDestroy() {
        Log.i(TransferKeepAlive.TAG, "MainActivity.onDestroy (finishing=$isFinishing)")
        releaseMulticastLock()
        // Giao diện (và phần Dart) bị đóng hẳn -> không còn gì đang truyền.
        TransferKeepAlive.stop(this)
        io.shutdown()
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "gui_nhanh/native"
        private const val STORAGE_REQUEST_CODE = 4317
        private const val NOTIFICATION_REQUEST_CODE = 4319
        private const val DAY_MS = 24L * 60 * 60 * 1000
    }
}

/**
 * Giữ Gửi Nhanh chạy khi tắt màn hình trong lúc gửi/nhận tệp:
 *  - dịch vụ nền (foreground service, loại dataSync) kèm thông báo tiến trình: Android không tắt app
 *    và vẫn cho dùng mạng khi máy vào chế độ Doze;
 *  - wake lock: CPU không ngủ khi tắt màn hình;
 *  - Wi-Fi lock: Wi-Fi không chuyển sang chế độ tiết kiệm pin.
 */
object TransferKeepAlive {
    const val TAG = "GuiNhanhKeepAlive"
    const val CHANNEL_ID = "gui_nhanh_transfer"
    const val NOTIFICATION_ID = 4318

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var lowLatencyLock: WifiManager.WifiLock? = null
    private var serviceStarted = false
    private var lastStartFailure = 0L
    private var current: Notification? = null

    fun show(context: Context, title: String, text: String, percent: Int, upload: Boolean) {
        val app = context.applicationContext
        acquireLocks(app)
        val notification = build(app, title, text, percent, upload)
        current = notification
        // Không mở được dịch vụ (app đang ở nền trên Android 12+, hoặc hết hạn mức 6 giờ/ngày của Android 15):
        // đợi 30 giây rồi mới thử lại, vẫn giữ wake lock + Wi-Fi lock trong lúc đó.
        if (!serviceStarted && System.currentTimeMillis() - lastStartFailure > 30_000L) {
            try {
                val intent = Intent(app, TransferService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
                serviceStarted = true
                Log.i(TAG, "start service")
            } catch (e: Exception) {
                lastStartFailure = System.currentTimeMillis()
                Log.w(TAG, "start service failed: $e")
            }
        } else if (serviceStarted) {
            try {
                (app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                    .notify(NOTIFICATION_ID, notification)
            } catch (e: Exception) {
            }
        }
    }

    fun stop(context: Context) {
        Log.i(TAG, "stop (service=$serviceStarted)")
        val app = context.applicationContext
        if (serviceStarted) {
            serviceStarted = false
            try {
                app.stopService(Intent(app, TransferService::class.java))
            } catch (e: Exception) {
            }
        }
        current = null
        releaseLocks()
    }

    fun currentNotification(context: Context): Notification =
        current ?: build(context.applicationContext, "Gửi Nhanh", "Đang truyền tệp…", -1, false)

    fun onServiceStopped() {
        serviceStarted = false
    }

    @Suppress("DEPRECATION")
    private fun acquireLocks(context: Context) {
        try {
            if (wakeLock?.isHeld != true) {
                val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
                val lock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "GuiNhanh:transfer")
                lock.setReferenceCounted(false)
                lock.acquire(6 * 60 * 60 * 1000L) // tự nhả sau tối đa 6 giờ
                wakeLock = lock
            }
        } catch (e: Exception) {
        }
        // HIGH_PERF: Wi-Fi không vào chế độ tiết kiệm pin kể cả khi tắt màn hình (Android 13 trở xuống;
        // từ Android 14 hệ thống tự đổi thành LOW_LATENCY). LOW_LATENCY: độ trễ thấp khi app đang mở.
        // Giữ cả hai theo đúng hướng dẫn của Android.
        val wifi = context.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        if (wifi != null) {
            try {
                if (wifiLock?.isHeld != true) {
                    val lock = wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "GuiNhanh:transfer")
                    lock.setReferenceCounted(false)
                    lock.acquire()
                    wifiLock = lock
                }
            } catch (e: Exception) {
                Log.w(TAG, "wifi lock failed: $e")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try {
                    if (lowLatencyLock?.isHeld != true) {
                        val lock = wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "GuiNhanh:transfer-ll")
                        lock.setReferenceCounted(false)
                        lock.acquire()
                        lowLatencyLock = lock
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "low latency lock failed: $e")
                }
            }
        }
    }

    private fun releaseLocks() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
        }
        wakeLock = null
        try {
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
        }
        wifiLock = null
        try {
            lowLatencyLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
        }
        lowLatencyLock = null
    }

    @Suppress("DEPRECATION")
    private fun build(context: Context, title: String, text: String, percent: Int, upload: Boolean): Notification {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(CHANNEL_ID, "Truyền tệp", NotificationManager.IMPORTANCE_LOW)
            channel.description = "Tiến trình gửi và nhận tệp của Gửi Nhanh"
            manager.createNotificationChannel(channel)
        }
        val open = Intent(context, MainActivity::class.java)
        open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntent.getActivity(
            context, 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            Notification.Builder(context)
        }
        builder.setSmallIcon(if (upload) android.R.drawable.stat_sys_upload else android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pending)
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (percent in 0..100) {
            builder.setProgress(100, percent, false)
        } else {
            builder.setProgress(0, 0, true)
        }
        return builder.build()
    }
}

/** Dịch vụ nền trong lúc truyền tệp (khai báo foregroundServiceType="dataSync" trong manifest). */
class TransferService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = TransferKeepAlive.currentNotification(this)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    TransferKeepAlive.NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                startForeground(TransferKeepAlive.NOTIFICATION_ID, notification)
            }
            Log.i(TransferKeepAlive.TAG, "startForeground ok")
        } catch (e: Exception) {
            Log.w(TransferKeepAlive.TAG, "startForeground failed: $e")
            TransferKeepAlive.onServiceStopped()
            stopSelf()
        }
        return START_NOT_STICKY
    }

    // Android 15+: dịch vụ dataSync bị giới hạn 6 giờ mỗi ngày -> tự dừng khi hết hạn mức.
    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.w(TransferKeepAlive.TAG, "service timeout")
        TransferKeepAlive.onServiceStopped()
        stopSelf()
    }

    override fun onDestroy() {
        Log.i(TransferKeepAlive.TAG, "TransferService.onDestroy")
        TransferKeepAlive.onServiceStopped()
        super.onDestroy()
    }
}
