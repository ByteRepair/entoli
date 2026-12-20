package io.byterepair.entoli.links

import android.app.Activity
import android.content.ActivityNotFoundException
import android.net.Uri
import android.widget.RemoteViews
import androidx.browser.customtabs.CustomTabsIntent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding

class EntoliLinksPlugin : FlutterPlugin, ActivityAware, NativeSignInBrowser {
    private var activity: Activity? = null

    // A Custom Tab's own bar takes the page's title and no other, so the
    // app's goes in the bar under the page.
    override fun open(url: String, title: String): Boolean {
        val activity = activity ?: return false
        val bar = RemoteViews(activity.packageName, R.layout.sign_in_title)
        bar.setTextViewText(R.id.sign_in_title, title)
        val tab = CustomTabsIntent.Builder()
            .setShowTitle(true)
            .setSecondaryToolbarViews(bar, null, null)
            .build()
        return try {
            tab.launchUrl(activity, Uri.parse(url))
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    // Nothing outside a Custom Tab may close it.
    override fun close() = Unit

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) =
        NativeSignInBrowser.setUp(binding.binaryMessenger, this)

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) =
        NativeSignInBrowser.setUp(binding.binaryMessenger, null)

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
}
