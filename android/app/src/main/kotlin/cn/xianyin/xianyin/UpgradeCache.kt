package cn.xianyin.xianyin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.io.File

class UpgradeCache : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val pending = goAsync()
        Thread {
            try { refresh(context.applicationContext) } finally { pending.finish() }
        }.start()
    }

    companion object {
        @Synchronized
        @Suppress("DEPRECATION")
        fun refresh(context: Context): Boolean {
            val stamp = context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime
            val state = context.getSharedPreferences("model-installation", Context.MODE_PRIVATE)
            if (state.getLong("updated", -1) == stamp) return true
            val models = File(context.cacheDir, "xianyin-models-1")
            if (models.exists() && !models.deleteRecursively()) return false
            return state.edit().putLong("updated", stamp).commit()
        }
    }
}
