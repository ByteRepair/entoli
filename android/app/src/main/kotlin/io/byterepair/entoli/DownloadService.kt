package io.byterepair.entoli

import android.app.Notification
import android.content.Intent
import android.content.pm.ServiceInfo

// A voice model being fetched; its label comes from Dart, since the catalog is
// the Dart side's.
class DownloadService : ForegroundWork() {
    override val job = "download"
    override val channelId = "downloads"
    override val channelLabel = "Downloads"
    override val notificationId = 3
    override val serviceType = ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC

    override fun describe(intent: Intent, builder: Notification.Builder) {
        val label = intent.getStringExtra(EXTRA_LABEL) ?: "voice model"
        val received = intent.getLongExtra(EXTRA_RECEIVED, 0)
        val total = intent.getLongExtra(EXTRA_TOTAL, 0)
        builder.setContentText("Downloading $label")
        // Kilobytes: the bar takes an Int, and a 358 MB model is more bytes
        // than one holds.
        if (total > 0) {
            builder.setProgress((total / 1024).toInt(), (received / 1024).toInt(), false)
        } else {
            builder.setProgress(0, 0, true)
        }
    }

    companion object {
        const val EXTRA_LABEL = "label"
        const val EXTRA_RECEIVED = "received"
        const val EXTRA_TOTAL = "total"
    }
}
