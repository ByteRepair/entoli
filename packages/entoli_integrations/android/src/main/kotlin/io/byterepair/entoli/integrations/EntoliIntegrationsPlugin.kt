package io.byterepair.entoli.integrations

import io.byterepair.entoli.integrations.location.AndroidLocation
import io.byterepair.entoli.integrations.location.AndroidLocationApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding

// Sets up each integration's contract, and hands each the activity while
// there is one: a permission is asked through it. The engine outlives the
// activity (see AppEngine), so an integration lives with the engine and the
// activity comes and goes under it.
class EntoliIntegrationsPlugin : FlutterPlugin, ActivityAware {
    private var location: AndroidLocation? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val location = AndroidLocation(binding.applicationContext)
        AndroidLocationApi.setUp(binding.binaryMessenger, location)
        this.location = location
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        AndroidLocationApi.setUp(binding.binaryMessenger, null)
        location = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        location?.attach(binding)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        location?.attach(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        location?.detach()
    }

    override fun onDetachedFromActivity() {
        location?.detach()
    }
}
