package io.byterepair.entoli

import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// The system's assistant gesture. Held in `pending` until Dart asks, since the
// gesture usually starts the app; see "Assistant registration" in AGENTS.md.
object AssistantChannel {
    private var channel: MethodChannel? = null

    private var pending = false

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "agent_chat/assistant").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeLaunch" -> result.success(pending.also { pending = false })
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun receive(intent: Intent?) {
        if (intent?.action != Intent.ACTION_ASSIST) return
        // Consumed, so an activity recreated from the same intent does not open
        // a second chat.
        intent.action = Intent.ACTION_MAIN
        pending = true
        channel?.invokeMethod("assist", null)
    }
}
