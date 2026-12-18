package io.byterepair.entoli.integrations

import io.byterepair.entoli.integrations.calendar.AndroidCalendar
import io.byterepair.entoli.integrations.calendar.AndroidCalendarApi
import io.byterepair.entoli.integrations.clock.AndroidClock
import io.byterepair.entoli.integrations.clock.AndroidClockApi
import io.byterepair.entoli.integrations.compose.AndroidCompose
import io.byterepair.entoli.integrations.compose.AndroidComposeApi
import io.byterepair.entoli.integrations.files.ExternalFiles
import io.byterepair.entoli.integrations.files.ExternalFilesApi
import io.byterepair.entoli.integrations.health.AndroidHealth
import io.byterepair.entoli.integrations.health.HealthApi
import io.byterepair.entoli.integrations.location.AndroidLocation
import io.byterepair.entoli.integrations.location.AndroidLocationApi
import io.byterepair.entoli.integrations.music.AndroidMusic
import io.byterepair.entoli.integrations.music.AndroidMusicApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding

// Sets up each integration's contract, and hands the ones that ask for a
// permission, or show a picker, the activity while there is one: both are
// asked through it. The engine outlives the activity (see AppEngine), so an integration
// lives with the engine and the activity comes and goes under it.
class EntoliIntegrationsPlugin : FlutterPlugin, ActivityAware {
    private var location: AndroidLocation? = null
    private var calendar: AndroidCalendar? = null
    private var files: ExternalFiles? = null
    private var health: AndroidHealth? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        val messenger = binding.binaryMessenger
        location = AndroidLocation(context).also { AndroidLocationApi.setUp(messenger, it) }
        calendar = AndroidCalendar(context).also { AndroidCalendarApi.setUp(messenger, it) }
        AndroidClockApi.setUp(messenger, AndroidClock(context))
        AndroidMusicApi.setUp(messenger, AndroidMusic(context))
        AndroidComposeApi.setUp(messenger, AndroidCompose(context))
        files = ExternalFiles(context).also { ExternalFilesApi.setUp(messenger, it) }
        health = AndroidHealth(context).also { HealthApi.setUp(messenger, it) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        AndroidLocationApi.setUp(messenger, null)
        AndroidCalendarApi.setUp(messenger, null)
        AndroidClockApi.setUp(messenger, null)
        AndroidMusicApi.setUp(messenger, null)
        AndroidComposeApi.setUp(messenger, null)
        ExternalFilesApi.setUp(messenger, null)
        HealthApi.setUp(messenger, null)
        location = null
        calendar = null
        files = null
        health = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = attach(binding)

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = attach(binding)

    override fun onDetachedFromActivityForConfigChanges() = detach(forConfigChange = true)

    override fun onDetachedFromActivity() = detach()

    private fun attach(binding: ActivityPluginBinding) {
        location?.attach(binding)
        calendar?.attach(binding)
        files?.attach(binding)
        health?.attach(binding)
    }

    private fun detach(forConfigChange: Boolean = false) {
        location?.detach(forConfigChange)
        calendar?.detach(forConfigChange)
        files?.detach(forConfigChange)
        health?.detach(forConfigChange)
    }
}
