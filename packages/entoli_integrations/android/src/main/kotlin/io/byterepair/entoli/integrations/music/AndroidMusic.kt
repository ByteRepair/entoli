package io.byterepair.entoli.integrations.music

import android.app.NotificationManager
import android.app.SearchManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.Settings

// The music integration over whatever app is playing, through its media
// session. Android hands an app the sessions only with notification access,
// which the user gives in the system's settings. The framework's transport
// has no shuffle; playing by name is the session's play-from-search, or the
// intent of the same name where nothing is playing.
class AndroidMusic(private val context: Context) : AndroidMusicApi {

    private val listener = ComponentName(context, MediaSessionListener::class.java)

    override fun granted(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            return context.getSystemService(NotificationManager::class.java)
                .isNotificationListenerAccessGranted(listener)
        }
        val enabled = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
        return enabled?.split(":")?.contains(listener.flattenToString()) == true
    }

    override fun openSystemSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, listener.flattenToString())
        } else {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
        }
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    override fun nowPlaying(): AndroidNowPlaying? {
        val session = session() ?: return null
        val metadata = session.metadata
        val playback = session.playbackState
        val state = when (playback?.state) {
            PlaybackState.STATE_PLAYING, PlaybackState.STATE_BUFFERING,
            PlaybackState.STATE_FAST_FORWARDING, PlaybackState.STATE_REWINDING -> AndroidMusicState.PLAYING
            PlaybackState.STATE_PAUSED -> AndroidMusicState.PAUSED
            else -> AndroidMusicState.STOPPED
        }
        val packages = context.packageManager
        val player = try {
            packages.getApplicationLabel(packages.getApplicationInfo(session.packageName, 0)).toString()
        } catch (e: Exception) {
            session.packageName
        }
        return AndroidNowPlaying(
            player = player,
            title = metadata?.getString(MediaMetadata.METADATA_KEY_TITLE),
            artist = metadata?.getString(MediaMetadata.METADATA_KEY_ARTIST),
            album = metadata?.getString(MediaMetadata.METADATA_KEY_ALBUM),
            state = state,
            positionMs = playback?.position?.takeIf { it >= 0 },
            durationMs = metadata?.getLong(MediaMetadata.METADATA_KEY_DURATION)?.takeIf { it > 0 },
        )
    }

    override fun command(command: AndroidMusicCommand, positionMs: Long?, on: Boolean?) {
        val controls = (session() ?: fail("No app is playing music.")).transportControls
        when (command) {
            AndroidMusicCommand.PLAY -> controls.play()
            AndroidMusicCommand.PAUSE -> controls.pause()
            AndroidMusicCommand.NEXT -> controls.skipToNext()
            AndroidMusicCommand.PREVIOUS -> controls.skipToPrevious()
            AndroidMusicCommand.SEEK -> controls.seekTo(positionMs ?: 0)
            AndroidMusicCommand.SHUFFLE -> fail("Android does not let Entoli switch the player's shuffle.")
        }
    }

    override fun playQuery(query: String) {
        session()?.let {
            it.transportControls.playFromSearch(query, Bundle())
            return
        }
        val intent = Intent(MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH)
            .putExtra(MediaStore.EXTRA_MEDIA_FOCUS, "vnd.android.cursor.item/*")
            .putExtra(SearchManager.QUERY, query)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (intent.resolveActivity(context.packageManager) == null) fail("No music app takes a search.")
        context.startActivity(intent)
    }

    // The session playing, or the most recent one.
    private fun session(): MediaController? {
        if (!granted()) fail("Notification access is off for Entoli.")
        val sessions = context.getSystemService(MediaSessionManager::class.java).getActiveSessions(listener)
        return sessions.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING }
            ?: sessions.firstOrNull()
    }

    private fun fail(message: String): Nothing = throw AndroidMusicError("music", message)
}
