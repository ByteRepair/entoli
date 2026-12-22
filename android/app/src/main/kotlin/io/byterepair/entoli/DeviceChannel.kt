package io.byterepair.entoli

import android.content.Context
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// The sync device name's default: `Settings.Global device_name`, since
// `Platform.localHostname` answers "localhost" on Android.
object DeviceChannel {
    fun register(context: Context, messenger: BinaryMessenger) {
        val appContext = context.applicationContext
        MethodChannel(messenger, "agent_chat/device").setMethodCallHandler { call, result ->
            if (call.method != "name") return@setMethodCallHandler result.notImplemented()
            val name = Settings.Global.getString(appContext.contentResolver, "device_name")
            result.success(name?.takeIf { it.isNotBlank() } ?: Build.MODEL)
        }
    }
}
