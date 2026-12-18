package io.byterepair.entoli.integrations.health

import androidx.health.connect.client.HealthConnectClient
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
import java.time.Instant
import java.time.LocalDateTime
import java.time.Period
import java.time.ZoneId
import java.time.ZoneOffset
import kotlin.reflect.KClass

// One type the core names, as Health Connect holds it: its record, and what
// logging an entry of it writes. How it reads is its subclass's, a total
// being summed by the store and everything else read record by record.
// Adding a type is one entry in ALL.
internal sealed class HealthKind<R : Record>(val id: String, val record: KClass<R>) {

    val permissions: List<String> =
        listOf(HealthPermission.getReadPermission(record), HealthPermission.getWritePermission(record))

    abstract fun write(entry: HealthSampleMessage): List<Record>

    companion object {
        val ALL: List<HealthKind<*>> by lazy {
            listOf(
                TotalKind("steps", StepsRecord::class, StepsRecord.COUNT_TOTAL, Long::toDouble) { span, steps ->
                    StepsRecord(span.start, span.startZone, span.end, span.endZone, steps.toLong(), manual())
                },
                DISTANCE,
                ACTIVE_ENERGY,
                TotalKind("dietary_energy", NutritionRecord::class, NutritionRecord.ENERGY_TOTAL, Energy::inKilocalories) { span, kcal ->
                    NutritionRecord(
                        span.start, span.startZone, span.end, span.endZone, manual(), energy = Energy.kilocalories(kcal),
                    )
                },
                TotalKind("water", HydrationRecord::class, HydrationRecord.VOLUME_TOTAL, Volume::inLiters) { span, l ->
                    HydrationRecord(span.start, span.startZone, span.end, span.endZone, Volume.liters(l), manual())
                },
                TotalKind("floors", FloorsClimbedRecord::class, FloorsClimbedRecord.FLOORS_CLIMBED_TOTAL, { it }) { span, n ->
                    FloorsClimbedRecord(span.start, span.startZone, span.end, span.endZone, n, manual())
                },
                HeartRateKind,
                MeasuredKind("resting_heart_rate", RestingHeartRateRecord::class, { it.time to it.beatsPerMinute.toDouble() }) { at, zone, bpm ->
                    RestingHeartRateRecord(at, zone, bpm.toLong(), manual())
                },
                MeasuredKind("oxygen_saturation", OxygenSaturationRecord::class, { it.time to it.percentage.value }) { at, zone, p ->
                    OxygenSaturationRecord(at, zone, Percentage(p), manual())
                },
                MeasuredKind("respiratory_rate", RespiratoryRateRecord::class, { it.time to it.rate }) { at, zone, rate ->
                    RespiratoryRateRecord(at, zone, rate, manual())
                },
                MeasuredKind("body_temperature", BodyTemperatureRecord::class, { it.time to it.temperature.inCelsius }) { at, zone, c ->
                    BodyTemperatureRecord(at, zone, manual(), Temperature.celsius(c))
                },
                MeasuredKind("blood_glucose", BloodGlucoseRecord::class, { it.time to it.level.inMillimolesPerLiter }) { at, zone, mmol ->
                    BloodGlucoseRecord(at, zone, manual(), BloodGlucose.millimolesPerLiter(mmol))
                },
                MeasuredKind("weight", WeightRecord::class, { it.time to it.weight.inKilograms }) { at, zone, kg ->
                    WeightRecord(at, zone, Mass.kilograms(kg), manual())
                },
                MeasuredKind("height", HeightRecord::class, { it.time to it.height.inMeters }) { at, zone, m ->
                    HeightRecord(at, zone, Length.meters(m), manual())
                },
                MeasuredKind("body_fat", BodyFatRecord::class, { it.time to it.percentage.value }) { at, zone, p ->
                    BodyFatRecord(at, zone, Percentage(p), manual())
                },
                BloodPressureKind,
                SleepKind,
                WorkoutKind,
            )
        }

        val DISTANCE by lazy {
            TotalKind("distance", DistanceRecord::class, DistanceRecord.DISTANCE_TOTAL, Length::inMeters) { span, m ->
                DistanceRecord(span.start, span.startZone, span.end, span.endZone, Length.meters(m), manual())
            }
        }

        val ACTIVE_ENERGY by lazy {
            TotalKind(
                "active_energy",
                ActiveCaloriesBurnedRecord::class,
                ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL,
                Energy::inKilocalories,
            ) { span, kcal ->
                ActiveCaloriesBurnedRecord(
                    span.start, span.startZone, span.end, span.endZone, Energy.kilocalories(kcal), manual(),
                )
            }
        }

        fun named(id: String): HealthKind<*>? = ALL.firstOrNull { it.id == id }

        // What Entoli logs is what the user told it.
        fun manual(): Metadata = Metadata.manualEntry()
    }
}

// The span an entry covers, with the zone offsets Health Connect keeps.
internal class Span(val start: Instant, val end: Instant) {
    val startZone: ZoneOffset = offsetAt(start)
    val endZone: ZoneOffset = offsetAt(end)

    companion object {
        fun of(entry: HealthSampleMessage) = Span(Instant.ofEpochMilli(entry.startMs), Instant.ofEpochMilli(entry.endMs))

        private fun offsetAt(at: Instant): ZoneOffset = ZoneId.systemDefault().rules.getOffset(at)
    }
}

// Summed over time: read as one total per local day, which the store sums
// without what two sources both counted.
internal class TotalKind<R : Record, T : Any>(
    id: String,
    record: KClass<R>,
    private val metric: AggregateMetric<T>,
    private val amount: (T) -> Double,
    private val build: (Span, Double) -> R,
) : HealthKind<R>(id, record) {

    fun record(span: Span, value: Double): R = build(span, value)

    suspend fun dailyTotals(client: HealthConnectClient, from: LocalDateTime, to: LocalDateTime): List<HealthTotalMessage> {
        val days = client.aggregateGroupByPeriod(
            AggregateGroupByPeriodRequest(setOf(metric), TimeRangeFilter.between(from, to), Period.ofDays(1)),
        )
        return days.mapNotNull { day ->
            day.result[metric]?.let { HealthTotalMessage(day.startTime.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(), amount(it)) }
        }
    }

    override fun write(entry: HealthSampleMessage) = listOf(record(Span.of(entry), requireNotNull(entry.value)))
}

// Read record by record, the newest first, a page at a time until [limit]
// entries are in hand: a record may hold many, as a heart rate series does.
internal sealed class SampledKind<R : Record>(id: String, record: KClass<R>) : HealthKind<R>(id, record) {

    protected open val pageSize = 100

    suspend fun between(client: HealthConnectClient, from: Instant, to: Instant, limit: Int): List<HealthSampleMessage> {
        val found = mutableListOf<HealthSampleMessage>()
        var page: String? = null
        do {
            val response = client.readRecords(
                ReadRecordsRequest(
                    record, TimeRangeFilter.between(from, to),
                    ascendingOrder = false, pageSize = minOf(pageSize, limit), pageToken = page,
                ),
            )
            for (it in response.records) {
                found += read(client, it)
                if (found.size >= limit) return found.take(limit)
            }
            page = response.pageToken
        } while (page != null)
        return found
    }

    protected abstract suspend fun read(client: HealthConnectClient, record: R): List<HealthSampleMessage>

    protected fun span(start: Instant, end: Instant) =
        HealthSampleMessage(startMs = start.toEpochMilli(), endMs = end.toEpochMilli())

    protected fun at(time: Instant, value: Double) = span(time, time).copy(value = value)
}

// One number at a moment. Health Connect keeps InstantaneousRecord internal,
// so the time is read per kind rather than through a bound.
internal class MeasuredKind<R : Record>(
    id: String,
    record: KClass<R>,
    private val reading: (R) -> Pair<Instant, Double>,
    private val build: (Instant, ZoneOffset, Double) -> R,
) : SampledKind<R>(id, record) {

    override suspend fun read(client: HealthConnectClient, record: R): List<HealthSampleMessage> {
        val (time, value) = reading(record)
        return listOf(at(time, value))
    }

    override fun write(entry: HealthSampleMessage): List<Record> {
        val span = Span.of(entry)
        return listOf(build(span.start, span.startZone, requireNotNull(entry.value)))
    }
}

// A series of readings in one record, each read as its own.
internal object HeartRateKind : SampledKind<HeartRateRecord>("heart_rate", HeartRateRecord::class) {
    override val pageSize = 10

    override suspend fun read(client: HealthConnectClient, record: HeartRateRecord) =
        record.samples.map { at(it.time, it.beatsPerMinute.toDouble()) }

    override fun write(entry: HealthSampleMessage): List<Record> {
        val span = Span.of(entry)
        val bpm = requireNotNull(entry.value).toLong()
        return listOf(
            HeartRateRecord(
                span.start, span.startZone, span.start, span.startZone,
                listOf(HeartRateRecord.Sample(span.start, bpm)), HealthKind.manual(),
            ),
        )
    }
}

internal object BloodPressureKind : SampledKind<BloodPressureRecord>("blood_pressure", BloodPressureRecord::class) {
    override suspend fun read(client: HealthConnectClient, record: BloodPressureRecord) = listOf(
        at(record.time, record.systolic.inMillimetersOfMercury).copy(diastolic = record.diastolic.inMillimetersOfMercury),
    )

    override fun write(entry: HealthSampleMessage): List<Record> {
        val span = Span.of(entry)
        return listOf(
            BloodPressureRecord(
                span.start, span.startZone, HealthKind.manual(),
                systolic = Pressure.millimetersOfMercury(requireNotNull(entry.value)),
                diastolic = Pressure.millimetersOfMercury(requireNotNull(entry.diastolic)),
            ),
        )
    }
}

// A session read as its stages, or whole as asleep where it has none.
internal object SleepKind : SampledKind<SleepSessionRecord>("sleep", SleepSessionRecord::class) {
    override suspend fun read(client: HealthConnectClient, record: SleepSessionRecord) =
        if (record.stages.isEmpty()) {
            listOf(span(record.startTime, record.endTime).copy(label = "asleep"))
        } else {
            record.stages.map { span(it.startTime, it.endTime).copy(label = stageOf(it.stage)) }
        }

    override fun write(entry: HealthSampleMessage): List<Record> {
        val span = Span.of(entry)
        return listOf(SleepSessionRecord(span.start, span.startZone, span.end, span.endZone, HealthKind.manual()))
    }

    // The core's names: Apple's "core" is Health Connect's light.
    private fun stageOf(stage: Int): String = when (stage) {
        SleepSessionRecord.STAGE_TYPE_AWAKE, SleepSessionRecord.STAGE_TYPE_OUT_OF_BED -> "awake"
        SleepSessionRecord.STAGE_TYPE_AWAKE_IN_BED -> "in_bed"
        SleepSessionRecord.STAGE_TYPE_LIGHT -> "light"
        SleepSessionRecord.STAGE_TYPE_DEEP -> "deep"
        SleepSessionRecord.STAGE_TYPE_REM -> "rem"
        else -> "asleep"
    }
}

// A session holds no totals of its own: what was burned and covered are
// records over its span, written beside it and read back from what the
// store has there.
internal object WorkoutKind : SampledKind<ExerciseSessionRecord>("workouts", ExerciseSessionRecord::class) {
    override suspend fun read(client: HealthConnectClient, record: ExerciseSessionRecord): List<HealthSampleMessage> {
        val totals = try {
            client.aggregate(
                AggregateRequest(
                    setOf(ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL, DistanceRecord.DISTANCE_TOTAL),
                    TimeRangeFilter.between(record.startTime, record.endTime),
                ),
            )
        } catch (e: SecurityException) {
            null // Entoli may read workouts but not what they burned.
        }
        return listOf(
            span(record.startTime, record.endTime).copy(
                label = activityOf(record.exerciseType),
                energyKcal = totals?.get(ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL)?.inKilocalories,
                distanceM = totals?.get(DistanceRecord.DISTANCE_TOTAL)?.inMeters,
            ),
        )
    }

    override fun write(entry: HealthSampleMessage): List<Record> {
        val span = Span.of(entry)
        val session = ExerciseSessionRecord(
            span.start, span.startZone, span.end, span.endZone, HealthKind.manual(), exerciseTypeOf(entry.label),
        )
        return listOfNotNull(
            session,
            entry.energyKcal?.let { HealthKind.ACTIVE_ENERGY.record(span, it) },
            entry.distanceM?.let { HealthKind.DISTANCE.record(span, it) },
        )
    }

    // The core's activity names, each with the types it reads from; the
    // first is the one it is logged as.
    private val ACTIVITIES: List<Pair<String, List<Int>>> = listOf(
        "running" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_RUNNING, ExerciseSessionRecord.EXERCISE_TYPE_RUNNING_TREADMILL),
        "walking" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_WALKING),
        "hiking" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_HIKING),
        "cycling" to listOf(ExerciseSessionRecord.EXERCISE_TYPE_BIKING, ExerciseSessionRecord.EXERCISE_TYPE_BIKING_STATIONARY),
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

    private fun activityOf(type: Int): String = ACTIVITIES.firstOrNull { type in it.second }?.first ?: "other"

    private fun exerciseTypeOf(activity: String?): Int =
        ACTIVITIES.firstOrNull { it.first == activity }?.second?.first()
            ?: ExerciseSessionRecord.EXERCISE_TYPE_OTHER_WORKOUT
}
