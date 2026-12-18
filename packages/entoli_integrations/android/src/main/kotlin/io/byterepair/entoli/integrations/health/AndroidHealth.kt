package io.byterepair.entoli.integrations.health

import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.aggregate.AggregateMetric
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.ActiveCaloriesBurnedRecord
import androidx.health.connect.client.records.BloodGlucoseRecord
import androidx.health.connect.client.records.BloodPressureRecord
import androidx.health.connect.client.records.BodyFatRecord
import androidx.health.connect.client.records.BodyTemperatureRecord
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.FloorsClimbedRecord
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.HeightRecord
import androidx.health.connect.client.records.HydrationRecord
import androidx.health.connect.client.records.NutritionRecord
import androidx.health.connect.client.records.OxygenSaturationRecord
import androidx.health.connect.client.records.Record
import androidx.health.connect.client.records.RespiratoryRateRecord
import androidx.health.connect.client.records.RestingHeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.records.WeightRecord
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.request.AggregateGroupByPeriodRequest
import androidx.health.connect.client.request.AggregateRequest
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import androidx.health.connect.client.units.BloodGlucose
import androidx.health.connect.client.units.Energy
import androidx.health.connect.client.units.Length
import androidx.health.connect.client.units.Mass
import androidx.health.connect.client.units.Percentage
import androidx.health.connect.client.units.Pressure
import androidx.health.connect.client.units.Temperature
import androidx.health.connect.client.units.Volume
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import java.time.Instant
import java.time.LocalDateTime
import java.time.Period
import java.time.ZoneId
import java.time.ZoneOffset
import kotlin.reflect.KClass
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

// The health integration over Health Connect. Its permissions are asked
// through Health Connect's own screen, an activity result rather than a
// runtime prompt, and its calls are suspending: each runs on the main
// scope and answers there.
class AndroidHealth(private val context: Context) : HealthApi, PluginRegistry.ActivityResultListener {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var activity: ActivityPluginBinding? = null
    private var asking: ((Result<HealthAccessMessage>) -> Unit)? = null
    private val contract = PermissionController.createRequestPermissionResultContract()

    private val client: HealthConnectClient by lazy { HealthConnectClient.getOrCreate(context) }

    fun attach(binding: ActivityPluginBinding) {
        activity = binding
        binding.addActivityResultListener(this)
    }

    // A screen the activity took with it never answers: it is said as not
    // asked, or the next request would be refused as busy for good.
    fun detach() {
        activity?.removeActivityResultListener(this)
        activity = null
        asking?.invoke(Result.success(HealthAccessMessage.NOT_ASKED))
        asking = null
    }

    override fun available(): Boolean =
        HealthConnectClient.getSdkStatus(context) == HealthConnectClient.SDK_AVAILABLE

    override fun access(callback: (Result<HealthAccessMessage>) -> Unit) {
        scope.launch {
            callback(runCatching { if (anyGranted()) HealthAccessMessage.GRANTED else HealthAccessMessage.NOT_ASKED })
        }
    }

    override fun requestAccess(callback: (Result<HealthAccessMessage>) -> Unit) {
        if (asking != null) return callback(Result.failure(HealthError("busy", "Health Connect is already asking.")))
        val activity = activity?.activity
            ?: return callback(Result.failure(HealthError("no-activity", "Entoli is not on screen to ask.")))
        scope.launch {
            val wanted = try {
                permissions()
            } catch (e: Exception) {
                return@launch callback(Result.failure(e))
            }
            asking = callback
            activity.startActivityForResult(contract.createIntent(activity, wanted), REQUEST)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val callback = asking ?: return true
        asking = null
        val granted = contract.parseResult(resultCode, data)
        scope.launch { callback(runCatching { answerTo(granted) }) }
        return true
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

    override fun openSystemSettings() {
        context.startActivity(
            HealthConnectClient.getHealthConnectManageDataIntent(context)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }

    override fun samples(
        type: String,
        fromMs: Long,
        toMs: Long,
        limit: Long,
        callback: (Result<List<HealthSampleMessage>>) -> Unit,
    ) {
        scope.launch {
            callback(said(type, "read") { read(type, Instant.ofEpochMilli(fromMs), Instant.ofEpochMilli(toMs), limit.toInt()) })
        }
    }

    override fun dailyTotals(
        type: String,
        fromMs: Long,
        toMs: Long,
        callback: (Result<List<HealthTotalMessage>>) -> Unit,
    ) {
        scope.launch {
            callback(said(type, "read") { totals(type, local(fromMs), local(toMs)) })
        }
    }

    override fun log(type: String, sample: HealthSampleMessage, callback: (Result<Unit>) -> Unit) {
        scope.launch {
            callback(said(type, "log") { client.insertRecords(records(type, sample)) })
        }
    }

    // A permission refused crosses as words the model can pass on.
    private suspend fun <T> said(type: String, verb: String, call: suspend () -> T): Result<T> = try {
        Result.success(call())
    } catch (e: SecurityException) {
        Result.failure(
            HealthError("denied", "Entoli may not $verb $type: the user can allow it in Health Connect's settings."),
        )
    } catch (e: Exception) {
        Log.w(TAG, "$verb $type failed: ${e.javaClass.simpleName}")
        Result.failure(e)
    }

    private suspend fun anyGranted(): Boolean =
        client.permissionController.getGrantedPermissions().any { it in permissions() }

    // Every type both ways, and the history past the 30 days before the
    // first grant where this Health Connect has it.
    private suspend fun permissions(): Set<String> = buildSet {
        for (record in RECORDS.values) {
            add(HealthPermission.getReadPermission(record))
            add(HealthPermission.getWritePermission(record))
        }
        val history = client.features.getFeatureStatus(HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_HISTORY)
        if (history == HealthConnectFeatures.FEATURE_STATUS_AVAILABLE) {
            add(HealthPermission.PERMISSION_READ_HEALTH_DATA_HISTORY)
        }
    }

    private suspend fun totals(type: String, from: LocalDateTime, to: LocalDateTime): List<HealthTotalMessage> {
        val metric: AggregateMetric<*> = when (type) {
            "steps" -> StepsRecord.COUNT_TOTAL
            "distance" -> DistanceRecord.DISTANCE_TOTAL
            "active_energy" -> ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL
            "dietary_energy" -> NutritionRecord.ENERGY_TOTAL
            "water" -> HydrationRecord.VOLUME_TOTAL
            "floors" -> FloorsClimbedRecord.FLOORS_CLIMBED_TOTAL
            else -> throw unknown(type)
        }
        val days = client.aggregateGroupByPeriod(
            AggregateGroupByPeriodRequest(
                metrics = setOf(metric),
                timeRangeFilter = TimeRangeFilter.between(from, to),
                timeRangeSlicer = Period.ofDays(1),
            ),
        )
        return days.mapNotNull { day ->
            val value = when (val total = day.result[metric]) {
                is Long -> total.toDouble()
                is Double -> total
                is Length -> total.inMeters
                is Energy -> total.inKilocalories
                is Volume -> total.inLiters
                else -> return@mapNotNull null
            }
            HealthTotalMessage(day.startTime.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(), value)
        }
    }

    private suspend fun read(type: String, from: Instant, to: Instant, limit: Int): List<HealthSampleMessage> {
        @Suppress("UNCHECKED_CAST")
        val record = RECORDS[type] as KClass<Record>? ?: throw unknown(type)
        val records = client.readRecords(
            ReadRecordsRequest(
                recordType = record,
                timeRangeFilter = TimeRangeFilter.between(from, to),
                ascendingOrder = false,
                pageSize = limit,
            ),
        ).records
        if (type == "workouts") {
            return records.map { workout(it as ExerciseSessionRecord) }
        }
        return records.flatMap(::samplesOf).take(limit)
    }

    // A session holds no totals of its own: what was burned and covered is
    // whatever the store has over its span, where Entoli may read it.
    private suspend fun workout(session: ExerciseSessionRecord): HealthSampleMessage {
        val totals = try {
            client.aggregate(
                AggregateRequest(
                    metrics = setOf(ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL, DistanceRecord.DISTANCE_TOTAL),
                    timeRangeFilter = TimeRangeFilter.between(session.startTime, session.endTime),
                ),
            )
        } catch (e: SecurityException) {
            null
        }
        return HealthSampleMessage(
            startMs = session.startTime.toEpochMilli(),
            endMs = session.endTime.toEpochMilli(),
            label = activityOf(session.exerciseType),
            energyKcal = totals?.get(ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL)?.inKilocalories,
            distanceM = totals?.get(DistanceRecord.DISTANCE_TOTAL)?.inMeters,
        )
    }

    private fun samplesOf(record: Record): List<HealthSampleMessage> = when (record) {
        is HeartRateRecord -> record.samples.map { at(it.time, it.beatsPerMinute.toDouble()) }
        is RestingHeartRateRecord -> listOf(at(record.time, record.beatsPerMinute.toDouble()))
        is OxygenSaturationRecord -> listOf(at(record.time, record.percentage.value))
        is RespiratoryRateRecord -> listOf(at(record.time, record.rate))
        is BodyTemperatureRecord -> listOf(at(record.time, record.temperature.inCelsius))
        is BloodGlucoseRecord -> listOf(at(record.time, record.level.inMillimolesPerLiter))
        is WeightRecord -> listOf(at(record.time, record.weight.inKilograms))
        is HeightRecord -> listOf(at(record.time, record.height.inMeters))
        is BodyFatRecord -> listOf(at(record.time, record.percentage.value))
        is BloodPressureRecord -> listOf(
            HealthSampleMessage(
                startMs = record.time.toEpochMilli(),
                endMs = record.time.toEpochMilli(),
                value = record.systolic.inMillimetersOfMercury,
                diastolic = record.diastolic.inMillimetersOfMercury,
            ),
        )
        is SleepSessionRecord ->
            if (record.stages.isEmpty()) {
                listOf(span(record.startTime, record.endTime, "asleep"))
            } else {
                record.stages.map { span(it.startTime, it.endTime, stageOf(it.stage)) }
            }
        else -> emptyList()
    }

    // A workout is its session, and what it burned and covered as records
    // over the same span, which is where Health Connect keeps those.
    private fun records(type: String, sample: HealthSampleMessage): List<Record> {
        if (type != "workouts") return listOf(record(type, sample))
        val start = Instant.ofEpochMilli(sample.startMs)
        val end = Instant.ofEpochMilli(sample.endMs)
        val startZone = offsetAt(start)
        val endZone = offsetAt(end)
        return buildList {
            add(
                ExerciseSessionRecord(
                    start, startZone, end, endZone,
                    metadata = Metadata.manualEntry(),
                    exerciseType = exerciseTypeOf(sample.label),
                ),
            )
            sample.energyKcal?.let {
                add(
                    ActiveCaloriesBurnedRecord(
                        start, startZone, end, endZone,
                        energy = Energy.kilocalories(it), metadata = Metadata.manualEntry(),
                    ),
                )
            }
            sample.distanceM?.let {
                add(
                    DistanceRecord(
                        start, startZone, end, endZone,
                        distance = Length.meters(it), metadata = Metadata.manualEntry(),
                    ),
                )
            }
        }
    }

    private fun record(type: String, sample: HealthSampleMessage): Record {
        val start = Instant.ofEpochMilli(sample.startMs)
        val end = Instant.ofEpochMilli(sample.endMs)
        val startZone = offsetAt(start)
        val endZone = offsetAt(end)
        val value = sample.value ?: 0.0
        val meta = Metadata.manualEntry()
        return when (type) {
            "steps" -> StepsRecord(start, startZone, end, endZone, count = value.toLong(), metadata = meta)
            "distance" -> DistanceRecord(start, startZone, end, endZone, distance = Length.meters(value), metadata = meta)
            "active_energy" -> ActiveCaloriesBurnedRecord(
                start, startZone, end, endZone, energy = Energy.kilocalories(value), metadata = meta,
            )
            "dietary_energy" -> NutritionRecord(
                start, startZone, end, endZone, metadata = meta, energy = Energy.kilocalories(value),
            )
            "water" -> HydrationRecord(start, startZone, end, endZone, volume = Volume.liters(value), metadata = meta)
            "floors" -> FloorsClimbedRecord(start, startZone, end, endZone, floors = value, metadata = meta)
            "heart_rate" -> HeartRateRecord(
                start, startZone, start, startZone,
                samples = listOf(HeartRateRecord.Sample(start, value.toLong())), metadata = meta,
            )
            "resting_heart_rate" -> RestingHeartRateRecord(start, startZone, value.toLong(), meta)
            "oxygen_saturation" -> OxygenSaturationRecord(start, startZone, Percentage(value), meta)
            "respiratory_rate" -> RespiratoryRateRecord(start, startZone, value, meta)
            "body_temperature" -> BodyTemperatureRecord(start, startZone, meta, Temperature.celsius(value))
            "blood_pressure" -> BloodPressureRecord(
                start, startZone, meta,
                systolic = Pressure.millimetersOfMercury(value),
                diastolic = Pressure.millimetersOfMercury(sample.diastolic ?: 0.0),
            )
            "blood_glucose" -> BloodGlucoseRecord(start, startZone, meta, BloodGlucose.millimolesPerLiter(value))
            "weight" -> WeightRecord(start, startZone, Mass.kilograms(value), meta)
            "height" -> HeightRecord(start, startZone, Length.meters(value), meta)
            "body_fat" -> BodyFatRecord(start, startZone, Percentage(value), meta)
            "sleep" -> SleepSessionRecord(start, startZone, end, endZone, meta)
            else -> throw unknown(type)
        }
    }

    private fun unknown(type: String) = HealthError("unknown", "This device cannot do that with $type.")

    private companion object {
        const val TAG = "health"
        const val PREFS = "entoli_integrations"
        const val REFUSED_KEY = "health_refused_once"

        // Apart from the other integrations' request codes.
        const val REQUEST = 0x4EA1

        // Each type the core names, by its record.
        val RECORDS: Map<String, KClass<out Record>> = mapOf(
            "steps" to StepsRecord::class,
            "distance" to DistanceRecord::class,
            "active_energy" to ActiveCaloriesBurnedRecord::class,
            "dietary_energy" to NutritionRecord::class,
            "water" to HydrationRecord::class,
            "floors" to FloorsClimbedRecord::class,
            "heart_rate" to HeartRateRecord::class,
            "resting_heart_rate" to RestingHeartRateRecord::class,
            "oxygen_saturation" to OxygenSaturationRecord::class,
            "respiratory_rate" to RespiratoryRateRecord::class,
            "body_temperature" to BodyTemperatureRecord::class,
            "blood_pressure" to BloodPressureRecord::class,
            "blood_glucose" to BloodGlucoseRecord::class,
            "weight" to WeightRecord::class,
            "height" to HeightRecord::class,
            "body_fat" to BodyFatRecord::class,
            "sleep" to SleepSessionRecord::class,
            "workouts" to ExerciseSessionRecord::class,
        )

        fun local(ms: Long): LocalDateTime =
            LocalDateTime.ofInstant(Instant.ofEpochMilli(ms), ZoneId.systemDefault())

        fun offsetAt(at: Instant): ZoneOffset = ZoneId.systemDefault().rules.getOffset(at)

        fun at(time: Instant, value: Double) =
            HealthSampleMessage(startMs = time.toEpochMilli(), endMs = time.toEpochMilli(), value = value)

        fun span(start: Instant, end: Instant, label: String) =
            HealthSampleMessage(startMs = start.toEpochMilli(), endMs = end.toEpochMilli(), label = label)

        // The core's names, shared with HealthKit's: Apple's "core" is light.
        fun stageOf(stage: Int): String = when (stage) {
            SleepSessionRecord.STAGE_TYPE_AWAKE -> "awake"
            SleepSessionRecord.STAGE_TYPE_OUT_OF_BED -> "awake"
            SleepSessionRecord.STAGE_TYPE_AWAKE_IN_BED -> "in_bed"
            SleepSessionRecord.STAGE_TYPE_LIGHT -> "light"
            SleepSessionRecord.STAGE_TYPE_DEEP -> "deep"
            SleepSessionRecord.STAGE_TYPE_REM -> "rem"
            else -> "asleep"
        }

        // The core's activity names, each with the types it reads from;
        // the first is the one it is logged as.
        val ACTIVITIES: List<Pair<String, List<Int>>> = listOf(
            "running" to listOf(
                ExerciseSessionRecord.EXERCISE_TYPE_RUNNING,
                ExerciseSessionRecord.EXERCISE_TYPE_RUNNING_TREADMILL,
            ),
            "walking" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_WALKING),
            "hiking" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_HIKING),
            "cycling" to listOf(
                ExerciseSessionRecord.EXERCISE_TYPE_BIKING,
                ExerciseSessionRecord.EXERCISE_TYPE_BIKING_STATIONARY,
            ),
            "swimming" to listOf(
                ExerciseSessionRecord.EXERCISE_TYPE_SWIMMING_POOL,
                ExerciseSessionRecord.EXERCISE_TYPE_SWIMMING_OPEN_WATER,
            ),
            "strength_training" to listOf(
                ExerciseSessionRecord.EXERCISE_TYPE_STRENGTH_TRAINING,
                ExerciseSessionRecord.EXERCISE_TYPE_WEIGHTLIFTING,
            ),
            "hiit" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_HIGH_INTENSITY_INTERVAL_TRAINING),
            "yoga" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_YOGA),
            "pilates" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_PILATES),
            "rowing" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_ROWING_MACHINE),
            "elliptical" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_ELLIPTICAL),
            "stair_climbing" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_STAIR_CLIMBING),
            "dancing" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_DANCING),
            "tennis" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_TENNIS),
            "soccer" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_SOCCER),
            "basketball" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_BASKETBALL),
        )

        fun activityOf(type: Int): String =
            ACTIVITIES.firstOrNull { type in it.second }?.first ?: "other"

        fun exerciseTypeOf(activity: String?): Int =
            ACTIVITIES.firstOrNull { it.first == activity }?.second?.first()
                ?: ExerciseSessionRecord.EXERCISE_TYPE_OTHER_WORKOUT
    }
}
