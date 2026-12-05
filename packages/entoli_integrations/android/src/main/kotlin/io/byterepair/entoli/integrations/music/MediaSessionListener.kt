package io.byterepair.entoli.integrations.music

import android.service.notification.NotificationListenerService

// Declared so the user can give Entoli notification access, which is what
// hands an app the other apps' media sessions. It reads no notification.
class MediaSessionListener : NotificationListenerService()
