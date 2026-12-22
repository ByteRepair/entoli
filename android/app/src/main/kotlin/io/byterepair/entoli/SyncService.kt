package io.byterepair.entoli

import android.app.Notification
import android.content.Intent
import android.content.pm.ServiceInfo

// The paired devices connected while the app is off screen, which is what keeps
// a WebRTC channel alive through the screen going dark. Behind the keep-alive
// setting, the cost being a wake lock and a persistent notification.
class SyncService : ForegroundWork() {
    override val job = "sync"
    override val channelId = "sync"
    override val channelLabel = "Connected devices"
    override val notificationId = 5
    override val serviceType = ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
    override val actionLabel = "Disconnect"

    // A swiped hold looks exactly like the failure this service exists to
    // prevent, and its Disconnect goes with the notification, so it is put
    // back.
    override val rePostOnSwipe = true

    override fun describe(intent: Intent, builder: Notification.Builder) {
        val names = intent.getStringArrayListExtra(EXTRA_NAMES) ?: emptyList()
        builder.setContentText(
            if (names.size == 1) "1 device is connected" else "${names.size} devices are connected"
        )
        // Every name under the count: the count is the line a lock screen
        // shows, the list is what pulling the notification down says.
        if (names.isNotEmpty()) {
            builder.setStyle(Notification.BigTextStyle().bigText(names.joinToString("\n")))
        }
    }

    companion object {
        const val EXTRA_NAMES = "names"
    }
}
