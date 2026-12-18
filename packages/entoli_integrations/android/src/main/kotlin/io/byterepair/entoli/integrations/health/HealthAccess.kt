package io.byterepair.entoli.integrations.health

import android.content.Context
import android.content.Intent
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.HealthPermission
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

// Health Connect's permissions, asked on its own screen: an activity result
// rather than a runtime prompt, through the activity while there is one.
class HealthAccess(
    private val context: Context,
    private val client: () -> HealthConnectClient,
) : PluginRegistry.ActivityResultListener {

    private var activity: ActivityPluginBinding? = null

    // Null where the activity went before the user answered.
    private var waiting: ((Set<String>?) -> Unit)? = null
    private val contract = PermissionController.createRequestPermissionResultContract()

    fun attach(binding: ActivityPluginBinding) {
        activity = binding
        binding.addActivityResultListener(this)
    }

    // A screen the activity took with it never answers: its waiter is told,
    // or the next request would be refused as busy for good.
    fun detach() {
        activity?.removeActivityResultListener(this)
        activity = null
        answer(null)
    }

    suspend fun current(): HealthAccessMessage =
        if (anyGranted()) HealthAccessMessage.GRANTED else HealthAccessMessage.NOT_ASKED

    suspend fun request(): HealthAccessMessage {
        val activity = activity?.activity
            ?: throw HealthError("no-activity", "Entoli is not on screen to ask.")
        if (waiting != null) throw HealthError("busy", "Health Connect is already asking.")
        val wanted = wanted()
        val granted = suspendCancellableCoroutine { asked ->
            waiting = { asked.resume(it) }
            activity.startActivityForResult(contract.createIntent(activity, wanted), REQUEST)
        } ?: return HealthAccessMessage.NOT_ASKED
        return answerTo(granted)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        answer(contract.parseResult(resultCode, data))
        return true
    }

    private fun answer(granted: Set<String>?) {
        val waiter = waiting ?: return
        waiting = null
        waiter(granted)
    }

    // Health Connect stops showing its screen after two refusals, which only
    // its settings undo; a first refusal is remembered to tell the two apart.
    private suspend fun answerTo(granted: Set<String>): HealthAccessMessage {
        if (granted.isNotEmpty() || anyGranted()) return HealthAccessMessage.GRANTED
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean(REFUSED_KEY, false)) return HealthAccessMessage.DENIED
        prefs.edit().putBoolean(REFUSED_KEY, true).apply()
        return HealthAccessMessage.NOT_ASKED
    }

    private suspend fun anyGranted(): Boolean {
        val wanted = wanted()
        return client().permissionController.getGrantedPermissions().any { it in wanted }
    }

    // Every type both ways, and the history past the 30 days before the
    // first grant where this Health Connect has it.
    private suspend fun wanted(): Set<String> = buildSet {
        HealthKind.ALL.forEach { addAll(it.permissions) }
        val history = client().features.getFeatureStatus(HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_HISTORY)
        if (history == HealthConnectFeatures.FEATURE_STATUS_AVAILABLE) {
            add(HealthPermission.PERMISSION_READ_HEALTH_DATA_HISTORY)
        }
    }

    private companion object {
        const val PREFS = "entoli_integrations"
        const val REFUSED_KEY = "health_refused_once"

        // Apart from the other integrations' request codes.
        const val REQUEST = 0x4EA1
    }
}
