package io.byterepair.entoli.integrations.permission

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry

// One integration's runtime permission: asking through the activity while
// there is one, and telling a refusal Android will still prompt for from one
// only its settings undo. Every call arrives on the main looper.
class RuntimePermission(
    private val context: Context,
    private val permissions: Array<String>,
    // Location is granted by either of its two; the calendar needs both.
    private val needsAll: Boolean,
    // Which permission's rationale flag tells a first refusal from a second.
    private val rationale: String,
    private val requestCode: Int,
    private val refusedKey: String,
) : PluginRegistry.RequestPermissionsResultListener {

    enum class Access { GRANTED, NOT_ASKED, DENIED }

    private var activity: ActivityPluginBinding? = null

    // Null where the activity went before the user answered.
    private val waiters = mutableListOf<(Access?) -> Unit>()

    fun attach(binding: ActivityPluginBinding) {
        activity = binding
        binding.addRequestPermissionsResultListener(this)
    }

    // A prompt the activity took with it never answers: its waiters are told,
    // or the next request would queue behind them for good. A rotation
    // brings the activity back, and the answer reaches the new one.
    fun detach(forConfigChange: Boolean) {
        activity?.removeRequestPermissionsResultListener(this)
        activity = null
        if (!forConfigChange) answer(null)
    }

    fun granted(): Boolean {
        val held = { p: String -> context.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED }
        return if (needsAll) permissions.all(held) else permissions.any(held)
    }

    // Android cannot say "denied for good" without asking: a request it will
    // no longer show answers at once, and onRequestPermissionsResult tells.
    fun access(): Access = if (granted()) Access.GRANTED else Access.NOT_ASKED

    // Answers null where Entoli is not on screen to ask.
    fun request(callback: (Access?) -> Unit) {
        if (granted()) return callback(Access.GRANTED)
        val activity = activity?.activity ?: return callback(null)
        waiters += callback
        if (waiters.size == 1) activity.requestPermissions(permissions, requestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != this.requestCode) return false
        answer(answerTo(grantResults))
        return true
    }

    // A first refusal leaves the prompt askable, which the rationale flag
    // says; a second is the system's settings to undo. A prompt dismissed
    // without a choice reads the same as the second, so the first refusal
    // is remembered to tell the two apart.
    private fun answerTo(grantResults: IntArray): Access {
        if (granted()) return Access.GRANTED
        if (grantResults.isEmpty()) return Access.NOT_ASKED
        val askable = activity?.activity?.shouldShowRequestPermissionRationale(rationale) == true
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (askable) {
            prefs.edit().putBoolean(refusedKey, true).apply()
            return Access.NOT_ASKED
        }
        return if (prefs.getBoolean(refusedKey, false)) Access.DENIED else Access.NOT_ASKED
    }

    private fun answer(access: Access?) {
        val waiting = waiters.toList()
        waiters.clear()
        waiting.forEach { it(access) }
    }

    companion object {
        const val PREFS = "entoli_integrations"

        fun openAppSettings(context: Context) {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", context.packageName, null),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
        }
    }
}
