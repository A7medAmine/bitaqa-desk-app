package dz.bitaqa.bitaqa

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.media.ExifInterface
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** What Dart can't do, or not fast enough: cut photos, read QR codes, choose the Wi-Fi. */
class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var wifi: Network? = null
    private val net by lazy { getSystemService(ConnectivityManager::class.java) }

    private val watcher = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) { wifi = network; changed() }

        override fun onLost(network: Network) {
            if (wifi != network) return
            wifi = null
            net.bindProcessToNetwork(null)
            changed()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // No picture of an ID card in the list of recent apps.
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false)
        val anyWifi = NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build()
        net.registerNetworkCallback(anyWifi, watcher)
    }

    override fun onDestroy() {
        net.unregisterNetworkCallback(watcher)
        worker.shutdown()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bitaqa").also {
            it.setMethodCallHandler(::answer)
        }
    }

    private fun changed() { main.post { channel?.invokeMethod("network", null) } }

    private fun answer(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "photo" -> work(result) {
                photo(call.argument("path")!!, call.argument("rect"), call.argument("aspect")!!, call.argument("clear") ?: false, call.argument("margin") ?: false)
            }
            "qr" -> work(result) {
                qr(call.argument("bytes")!!, call.argument("stride")!!, call.argument("width")!!, call.argument("height")!!)
            }
            // Photos live in memory only. This removes what the camera left behind if the app was killed.
            "clean" -> work(result) {
                cacheDir.walkTopDown().filter { it.isFile && it.extension.lowercase() in PHOTOS }.forEach { it.delete() }
            }
            // Android prefers mobile data when the Wi-Fi has no internet, and the PC is only reachable over Wi-Fi.
            "route" -> result.success(net.bindProcessToNetwork(if (call.arguments == true) wifi else null))
            "allowed" -> result.success(checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
            "settings" -> {
                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun work(result: MethodChannel.Result, job: () -> Any?) = worker.execute {
        try {
            val value = job().let { if (it is Unit) null else it }
            main.post { result.success(value) }
        } catch (e: Throwable) {
            main.post { result.error(e.javaClass.simpleName, "That file is not a photo I can read", null) }
        }
    }

    /**
     * Upright JPEG of the part inside [rect] (left, top, right, bottom, as fractions of the preview), or of the whole
     * photo. [aspect] is height / width of the upright preview: photo and preview may show different widths of the scene.
     * [clear] and [margin] are for photos of the document scanner.
     */
    private fun photo(from: String, rect: List<Double>?, aspect: Double, clear: Boolean, margin: Boolean): Map<String, ByteArray> {
        val file = here(from)
        val path = file.path
        try {
            val turn = when (ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) {
                3, 4 -> 180
                5, 6 -> 90
                7, 8 -> 270
                else -> 0
            }
            val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, size)
            val (rawW, rawH) = size.outWidth to size.outHeight
            require(rawW > 0 && rawH > 0)
            val part = if (rect == null) Rect(0, 0, rawW, rawH) else {
                val (w, h) = if (turn % 180 == 0) rawW to rawH else rawH to rawW
                val wider = (h.toDouble() / w) / aspect
                val x = { v: Double -> ((.5 + (v - .5) * wider).coerceIn(0.0, 1.0) * w).roundToInt() }
                val y = { v: Double -> (v.coerceIn(0.0, 1.0) * h).roundToInt() }
                val (l, t, r, b) = listOf(x(rect[0]), y(rect[1]), x(rect[2]), y(rect[3]))
                when (turn) {
                    90 -> Rect(t, rawH - r, b, rawH - l)
                    180 -> Rect(rawW - r, rawH - b, rawW - l, rawH - t)
                    270 -> Rect(rawW - b, l, rawW - t, r)
                    else -> Rect(l, t, r, b)
                }
            }
            val long = max(part.width(), part.height())
            val how = BitmapFactory.Options().apply { inSampleSize = 1 }
            while (long / (how.inSampleSize * 2) >= LONGEST) how.inSampleSize *= 2
            val cut = if (rect == null) BitmapFactory.decodeFile(path, how)
                      else BitmapRegionDecoder.newInstance(path, false)!!.run { decodeRegion(part, how).also { recycle() } }
            val k = min(1f, LONGEST.toFloat() / max(cut!!.width, cut.height))
            val upright = Matrix().apply { postScale(k, k); postRotate(turn.toFloat()) }
            val whole = Bitmap.createBitmap(cut, 0, 0, cut.width, cut.height, upright, true)
            val out = if (clear) clearer(whole) else whole
            val small = 480f / max(out.width, out.height)
            val thumb = Bitmap.createScaledBitmap(out, (out.width * small).roundToInt(), (out.height * small).roundToInt(), true)
            return mapOf("photo" to jpeg(if (margin) onTable(out) else out, 91), "thumb" to jpeg(thumb, 80))
        } finally {
            file.delete()
        }
    }

    /** The document scanner gives an address, file:// or content://, instead of a path. */
    private fun here(from: String): File {
        val uri = Uri.parse(from)
        if (uri.scheme != "content") return File(if (uri.scheme == "file") uri.path!! else from)
        val copy = File.createTempFile("scan", ".jpg", cacheDir)
        contentResolver.openInputStream(uri)!!.use { src -> copy.outputStream().use { src.copyTo(it) } }
        return copy
    }

    /** White paper white and black ink black, the colours otherwise as they are: a grey, flat photo becomes easier to read. */
    private fun clearer(b: Bitmap): Bitmap {
        val small = Bitmap.createScaledBitmap(b, 200, max(1, 200 * b.height / b.width), true)
        val dots = IntArray(small.width * small.height)
        small.getPixels(dots, 0, small.width, 0, 0, small.width, small.height)
        val light = IntArray(dots.size) { (Color.red(dots[it]) * 299 + Color.green(dots[it]) * 587 + Color.blue(dots[it]) * 114) / 1000 }
        light.sort()
        val dark = light[light.size / 100]
        val bright = light[light.size * 98 / 100]
        val k = (233f / max(bright - dark, 1)).coerceIn(1f, 1.6f)
        val add = 245 - bright * k
        val how = ColorMatrix(floatArrayOf(k, 0f, 0f, 0f, add, 0f, k, 0f, 0f, add, 0f, 0f, k, 0f, add, 0f, 0f, 0f, 1f, 0f))
        val out = Bitmap.createBitmap(b.width, b.height, Bitmap.Config.ARGB_8888)
        Canvas(out).drawBitmap(b, 0f, 0f, Paint().apply { colorFilter = ColorMatrixColorFilter(how) })
        return out
    }

    /** A dark edge around a card that was cut out exactly: the PC finds a card by its outline too. */
    private fun onTable(b: Bitmap): Bitmap {
        val edge = max(b.width, b.height) * 4 / 100
        val out = Bitmap.createBitmap(b.width + 2 * edge, b.height + 2 * edge, Bitmap.Config.ARGB_8888)
        Canvas(out).apply { drawColor(Color.rgb(38, 40, 45)) }.drawBitmap(b, edge.toFloat(), edge.toFloat(), null)
        return out
    }

    private fun jpeg(b: Bitmap, quality: Int) =
        ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()

    private fun qr(bytes: ByteArray, stride: Int, width: Int, height: Int): String? = try {
        val light = PlanarYUVLuminanceSource(bytes, stride, height, 0, 0, width, height, false)
        QRCodeReader().decode(BinaryBitmap(HybridBinarizer(light)), HINTS).text
    } catch (e: ReaderException) {
        null
    }

    private companion object {
        const val LONGEST = 2600 // the PC reads no better with more
        val PHOTOS = setOf("jpg", "jpeg", "png", "webp", "heic")
        val HINTS = mapOf(DecodeHintType.TRY_HARDER to true, DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE))
    }
}
