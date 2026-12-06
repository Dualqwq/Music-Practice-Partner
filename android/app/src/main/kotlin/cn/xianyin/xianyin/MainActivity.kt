package cn.xianyin.xianyin

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.OpenableColumns
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var saveSource: String? = null
    private val files = Executors.newSingleThreadExecutor()
    private lateinit var releaseInstall: ReleaseInstall

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        files.execute { UpgradeCache.refresh(applicationContext) }
        CredentialCipher.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        releaseInstall = ReleaseInstall(this, flutterEngine.dartExecutor.binaryMessenger, files)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cn.xianyin/files")
            .setMethodCallHandler { call, result ->
                if (call.method == "analysisAwake") {
                    if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                    return@setMethodCallHandler
                }
                val opensDialog = call.method in listOf("pick", "pickImages", "save") ||
                    (call.method == "microphone" && checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED)
                if (pending != null && opensDialog) {
                    result.error("busy", "请先完成已打开的对话框", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "settingsDir" -> result.success(filesDir.path)
                    "analysisHeadroom" -> {
                        val memory = ActivityManager.MemoryInfo()
                        (getSystemService(ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
                        val usable = (memory.availMem - memory.threshold).coerceAtLeast(0L)
                        result.success((usable / (1024 * 1024)).toInt())
                    }
                    "models" -> {
                        val names = call.argument<List<String>>("names").orEmpty()
                        val sizes = call.argument<List<Int>>("sizes").orEmpty()
                        files.execute {
                            try {
                                check(UpgradeCache.refresh(applicationContext)) { "上版模型缓存暂时无法清理" }
                                val dir = File(cacheDir, "xianyin-models-1").also { it.mkdirs() }
                                for ((i, name) in names.withIndex()) {
                                    require(name.matches(Regex("[a-z0-9-]+")))
                                    val target = File(dir, "$name.onnx")
                                    if (target.length() == sizes[i].toLong()) continue
                                    val partial = File(dir, "$name.partial")
                                    assets.open("flutter_assets/assets/models/$name.onnx").use { input ->
                                        partial.outputStream().use { input.copyTo(it, 64 * 1024) }
                                    }
                                    check(partial.length() == sizes[i].toLong() && partial.renameTo(target)) {
                                        "模型缓存写入失败，请检查可用空间"
                                    }
                                }
                                runOnUiThread { result.success(dir.path) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("models", e.message, null) }
                            }
                        }
                    }
                    "microphone" -> {
                        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
                            result.success(true)
                        else {
                            pending = result
                            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 41)
                        }
                    }
                    "pick", "pickImages", "save" -> {
                        val save = call.method == "save"
                        val multi = call.method == "pickImages"
                        val book = save && call.argument<Boolean>("scoreBook") == true
                        val exportType = if (save) when (call.argument<String>("format")) {
                            "png" -> "image/png"
                            "pdf" -> "application/pdf"
                            "zip" -> "application/zip"
                            else -> null
                        } else null
                        saveSource = if (save) call.argument<String>("path") else null
                        val intent = Intent(if (save) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                        intent.addCategory(Intent.CATEGORY_OPENABLE)
                        intent.type = if (exportType != null) exportType else if (multi) "image/*" else if (book) "text/plain" else if (save) "audio/wav" else when (call.argument<Int>("kind")) {
                            0 -> "audio/*"
                            1 -> "image/*"
                            else -> "text/*"
                        }
                        if (save) intent.putExtra(Intent.EXTRA_TITLE, if (exportType != null) call.argument<String>("name") else if (book) "琴搭子-谱本.xianpu.txt" else "琴搭子-练习.wav")
                        if (multi) intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                        pending = result
                        try { startActivityForResult(intent, if (save) 43 else if (multi) 44 else 42) }
                        catch (e: Exception) { pending = null; result.error("picker", e.message, null) }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 41) {
            pending?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            pending = null
        }
    }

    @Deprecated("Activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (::releaseInstall.isInitialized && releaseInstall.onActivityResult(requestCode)) return
        if (requestCode !in 42..44) return
        val reply = pending ?: return
        val uri = data?.data
        val uris = data?.clipData?.let { clip -> (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri } }
            ?.takeIf { it.isNotEmpty() } ?: listOfNotNull(uri)
        if (resultCode != Activity.RESULT_OK || uris.isEmpty()) {
            pending = null
            reply.success(null)
            return
        }
        val source = saveSource
        files.execute {
            val created = mutableListOf<File>()
            try {
                val value = if (requestCode == 43) {
                    val output = contentResolver.openOutputStream(uris.first(), "wt") ?: error("无法写入所选位置")
                    output.use { dst -> File(requireNotNull(source)).inputStream().use { it.copyTo(dst) } }
                    displayName(uris.first())
                } else {
                    val dir = File(cacheDir, "xianyin-imports").also { it.mkdirs() }
                    val entries = uris.distinct().map { item ->
                        val target = File.createTempFile("score-", ".input", dir)
                        created.add(target)
                        val input = contentResolver.openInputStream(item) ?: error("无法打开文件")
                        input.use { src -> target.outputStream().use { src.copyTo(it) } }
                        mapOf("path" to target.path, "name" to displayName(item))
                    }
                    if (requestCode == 44) entries else entries.first()
                }
                runOnUiThread { pending = null; reply.success(value) }
            } catch (e: Exception) {
                created.forEach { it.delete() }
                runOnUiThread { pending = null; reply.error("file", e.message, null) }
            }
        }
    }
    private fun displayName(uri: Uri): String {
        return contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        } ?: "所选文件"
    }
}
