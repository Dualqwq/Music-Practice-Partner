package cn.xianyin.xianyin

import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executor

class ReleaseInstall(private val activity: MainActivity, messenger: BinaryMessenger, private val files: Executor) {
    private val directory get() = File(activity.cacheDir, "updates")
    private var pending: Pair<File, MethodChannel.Result>? = null

    init {
        MethodChannel(messenger, "cn.xianyin/update").setMethodCallHandler { call, reply ->
            try {
                when (call.method) {
                    "directory" -> reply.success(directory.absolutePath)
                    "install" -> {
                        check(pending == null) { "请先完成系统安装授权" }
                        val file = File(requireNotNull(call.argument<String>("path"))).canonicalFile
                        require(file.parentFile == directory.canonicalFile && file.extension == "apk" && file.isFile) {
                            "更新安装包不存在，请重新检查更新"
                        }
                        if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
                            val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
                            activity.startActivityForResult(intent, REQUEST_SOURCE)
                            pending = file to reply
                        } else {
                            install(file, reply)
                        }
                    }
                    else -> reply.notImplemented()
                }
            } catch (e: Exception) { reply.error("update", e.message, null) }
        }
    }

    fun onActivityResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST_SOURCE) return false
        val (file, reply) = pending ?: return true
        pending = null
        try {
            check(Build.VERSION.SDK_INT < 26 || activity.packageManager.canRequestPackageInstalls()) {
                "需要允许琴搭子安装应用更新，可稍后重试"
            }
            install(file, reply)
        } catch (e: Exception) { reply.error("update", e.message, null) }
        return true
    }

    @Suppress("DEPRECATION")
    private fun verify(file: File) {
        val pm = activity.packageManager
        val candidate = pm.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNATURES)
        val current = pm.getPackageInfo(activity.packageName, PackageManager.GET_SIGNATURES)
        require(candidate != null && candidate.packageName == activity.packageName &&
            candidate.signatures?.isNotEmpty() == true &&
            candidate.signatures?.toSet() == current.signatures?.toSet() &&
            version(candidate) > version(current)) { "安装包的应用标识、签名或版本与本机不符" }
    }

    private fun install(file: File, reply: MethodChannel.Result) {
        files.execute {
            val verified = runCatching { verify(file) }
            activity.runOnUiThread {
                try {
                    verified.getOrThrow()
                    check(!activity.isFinishing && !activity.isDestroyed) { "请回到琴搭子重试安装" }
                    val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", file)
                    activity.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                    reply.success(null)
                } catch (e: Exception) { reply.error("update", e.message, null) }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun version(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    companion object { private const val REQUEST_SOURCE = 145 }
}
