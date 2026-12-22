package io.byterepair.entoli

import android.app.Notification
import android.content.Intent
import android.content.pm.ServiceInfo

// Voice mode. A type of its own rather than dataSync beside the turns: from
// Android 14 a service that holds the microphone has to say so and hold
// RECORD_AUDIO.
//
// Its Stop leaves voice mode and leaves a running turn alone — the turn has a
// Stop of its own, and stopping the wrong one is worse than pressing twice.
class VoiceService : ForegroundWork() {
    override val job = "voice"
    override val channelId = "voice"
    override val channelLabel = "Voice mode"
    override val notificationId = 2
    override val serviceType = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE

    override fun describe(intent: Intent, builder: Notification.Builder) {
        builder.setContentText("Voice mode is running")
    }
}
