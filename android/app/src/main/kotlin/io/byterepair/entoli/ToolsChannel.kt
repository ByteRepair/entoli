package io.byterepair.entoli

import android.app.ActivityManager
import android.content.Context
import android.net.ConnectivityManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// Where the bundled tools were extracted to, and which architecture for: the
// path carries an install-specific segment, and the ABI decides which rootfs a
// download fetches. See "Bundled tools" in packages/entoli_shell/lib/AGENTS.md.
object ToolsChannel {
    fun register(context: Context, messenger: BinaryMessenger) {
        val appContext = context.applicationContext
        MethodChannel(messenger, "agent_chat/tools").setMethodCallHandler { call, result ->
            when (call.method) {
                "nativeLibraryDir" -> result.success(appContext.applicationInfo.nativeLibraryDir)
                // The first is the one the app was installed for: a 64-bit
                // device lists its 32-bit ABIs after it.
                "abi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull())
                "dnsServers" -> result.success(dnsServers(appContext))
                "totalMemory" -> result.success(totalMemory(appContext))
                else -> result.notImplemented()
            }
        }
    }

    // The RAM the device has, which bounds the models it is offered: llama.cpp
    // reads the weights into it whichever processor runs them.
    private fun totalMemory(context: Context): Long? {
        val manager = context.getSystemService(ActivityManager::class.java) ?: return null
        return ActivityManager.MemoryInfo().also { manager.getMemoryInfo(it) }.totalMem
    }

    // What the network resolves names with: Android answers through its own
    // resolver, not /etc/resolv.conf, the file every guest program reads.
    private fun dnsServers(context: Context): List<String> {
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return emptyList()
        val network = manager.activeNetwork ?: return emptyList()
        val properties = manager.getLinkProperties(network) ?: return emptyList()
        return properties.dnsServers.mapNotNull { it.hostAddress }
    }
}
