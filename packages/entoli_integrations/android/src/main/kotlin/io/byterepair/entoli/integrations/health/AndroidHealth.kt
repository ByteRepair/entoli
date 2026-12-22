package io.byterepair.entoli.integrations.health

import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.health.connect.client.HealthConnectClient
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

// The health integration over Health Connect: each call finds the type's
// HealthKind and hands it the work. Health Connect's calls are suspending, and
// each runs on the main scope and answers there.
class AndroidHealth(private val context: Context) : HealthApi {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val client: HealthConnectClient by lazy { HealthConnectClient.getOrCreate(context) }
    private val permissions = HealthAccess(context) { client }

    fun attach(binding: ActivityPluginBinding) = permissions.attach(binding)

    fun detach(forConfigChange: Boolean) = permissions.detach(forConfigChange)

    override fun available(): Boolean =
        HealthConnectClient.getSdkStatus(context) == HealthConnectClient.SDK_AVAILABLE

    override fun access(callback: (Result<HealthAccessMessage>) -> Unit) = answer(callback) { permissions.current() }

    override fun requestAccess(callback: (Result<HealthAccessMessage>) -> Unit) =
        answer(callback) { permissions.request() }

    override fun openSystemSettings() {
        context.startActivity(
            HealthConnectClient.getHealthConnectManageDataIntent(context).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }

    override fun samples(
        type: String,
        fromMs: Long,
        toMs: Long,
        limit: Long,
        callback: (Result<List<HealthSampleMessage>>) -> Unit,
    ) = answer(callback, "read $type") {
        kind<SampledKind<*>>(type).between(client, Instant.ofEpochMilli(fromMs), Instant.ofEpochMilli(toMs), limit.toInt())
    }

    override fun dailyTotals(
        type: String,
        fromMs: Long,
        toMs: Long,
        callback: (Result<List<HealthTotalMessage>>) -> Unit,
    ) = answer(callback, "read $type") {
        kind<TotalKind<*, *>>(type).dailyTotals(client, local(fromMs), local(toMs))
    }

    override fun log(type: String, sample: HealthSampleMessage, callback: (Result<Unit>) -> Unit) =
        answer(callback, "log $type") {
            client.insertRecords(kind<HealthKind<*>>(type).write(sample))
            Unit
        }

    private inline fun <reified K : HealthKind<*>> kind(id: String): K =
        HealthKind.named(id) as? K ?: throw HealthError("unknown", "do that with $id")

    // A refusal crosses as a code and what was being done; the adapter words it.
    private fun <T> answer(callback: (Result<T>) -> Unit, doing: String? = null, work: suspend () -> T) {
        scope.launch {
            val result = try {
                Result.success(work())
            } catch (e: SecurityException) {
                Result.failure(HealthError("denied", doing))
            } catch (e: Exception) {
                Log.w(TAG, "${doing ?: "access"} failed: ${e.javaClass.simpleName}")
                Result.failure(e)
            }
            callback(result)
        }
    }

    private companion object {
        const val TAG = "health"

        fun local(ms: Long): LocalDateTime = LocalDateTime.ofInstant(Instant.ofEpochMilli(ms), ZoneId.systemDefault())
    }
}
