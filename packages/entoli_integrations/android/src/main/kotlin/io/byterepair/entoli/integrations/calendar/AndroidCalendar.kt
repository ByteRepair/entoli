package io.byterepair.entoli.integrations.calendar

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract.Attendees
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Instances
import android.provider.CalendarContract.Reminders
import io.byterepair.entoli.integrations.permission.RuntimePermission
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import java.util.Calendar
import java.util.TimeZone
import java.util.concurrent.Executors

// The calendar integration over CalendarContract. An occurrence is named by
// its event's id and the instant it begins as the provider keeps it, which
// is what an exception to a repeating event is keyed by. Every query runs
// off the main looper and answers back on it.
class AndroidCalendar(private val context: Context) : AndroidCalendarApi {

    private val main = Handler(Looper.getMainLooper())

    // One worker, so the model's calls queue rather than each taking a thread.
    private val worker = Executors.newSingleThreadExecutor()
    private val resolver get() = context.contentResolver

    private val permission = RuntimePermission(
        context,
        arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR),
        needsAll = true,
        rationale = Manifest.permission.READ_CALENDAR,
        requestCode = 0x10C5,
        refusedKey = "calendar_refused_once",
    )

    fun attach(binding: ActivityPluginBinding) = permission.attach(binding)

    fun detach() = permission.detach()

    override fun access(): AndroidCalendarAccess = wire(permission.access())

    override fun requestAccess(callback: (Result<AndroidCalendarAccess>) -> Unit) {
        permission.request { access ->
            callback(
                if (access == null) {
                    Result.failure(AndroidCalendarError("no-activity", "Entoli is not on screen to ask."))
                } else {
                    Result.success(wire(access))
                },
            )
        }
    }

    override fun openSystemSettings() = RuntimePermission.openAppSettings(context)

    override fun calendars(callback: (Result<List<AndroidCalendarInfo>>) -> Unit) = work(callback) {
        query(
            Calendars.CONTENT_URI,
            arrayOf(Calendars._ID, Calendars.CALENDAR_DISPLAY_NAME, Calendars.ACCOUNT_NAME, Calendars.CALENDAR_ACCESS_LEVEL),
            "${Calendars.VISIBLE} = 1",
        ) { c ->
            AndroidCalendarInfo(
                id = c.getLong(0).toString(),
                title = c.getString(1) ?: "",
                account = c.getString(2),
                writable = c.getInt(3) >= Calendars.CAL_ACCESS_CONTRIBUTOR,
            )
        }
    }

    override fun events(fromMs: Long, toMs: Long, callback: (Result<List<AndroidEvent>>) -> Unit) =
        work(callback) { instances(fromMs, toMs) }

    override fun event(id: String, callback: (Result<AndroidEvent>) -> Unit) = work(callback) { find(id) }

    override fun create(fields: AndroidEventFields, callback: (Result<AndroidEvent>) -> Unit) = work(callback) {
        val calendar = fields.calendarId?.toLong() ?: defaultCalendar()
        val values = values(fields, allDay = fields.allDay ?: false, repeatingFrom = null)
        values.put(Events.CALENDAR_ID, calendar)
        if (!values.containsKey(Events.EVENT_TIMEZONE)) values.put(Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
        val uri = resolver.insert(Events.CONTENT_URI, values) ?: fail("The calendar did not take the event.")
        val eventId = ContentUris.parseId(uri)
        fields.alertMinutes?.let { setAlerts(eventId, it) }
        find("$eventId:${values.getAsLong(Events.DTSTART)}")
    }

    override fun update(
        id: String,
        fields: AndroidEventFields,
        series: Boolean,
        callback: (Result<AndroidEvent>) -> Unit,
    ) = work(callback) {
        val (eventId, begin) = parse(id)
        val row = row(eventId)
        val allDay = fields.allDay ?: row.allDay
        if (series || row.rule == null) {
            resolver.update(
                ContentUris.withAppendedId(Events.CONTENT_URI, eventId),
                values(fields, allDay, repeatingFrom = row.rule?.let { begin }),
                null,
                null,
            )
            fields.alertMinutes?.let { setAlerts(eventId, it) }
            val start = fields.startMs?.let { stored(it, allDay) }
            find("$eventId:${start ?: if (series) row.start else begin}")
        } else {
            // One occurrence of a series: an exception keyed by when it began.
            val values = values(fields, allDay, repeatingFrom = null)
            values.put(Events.ORIGINAL_INSTANCE_TIME, begin)
            val uri = resolver.insert(
                ContentUris.withAppendedId(Events.CONTENT_EXCEPTION_URI, eventId),
                values,
            ) ?: fail("The calendar did not take the change.")
            val exception = ContentUris.parseId(uri)
            fields.alertMinutes?.let { setAlerts(exception, it) }
            find("$exception:${values.getAsLong(Events.DTSTART) ?: begin}")
        }
    }

    // The answer goes on the user's own row among the attendees, which is
    // what the account's sync passes to the organizer.
    override fun respond(
        id: String,
        response: AndroidInvitation,
        series: Boolean,
        callback: (Result<AndroidEvent>) -> Unit,
    ) = work(callback) {
        val (eventId, begin) = parse(id)
        val status = when (response) {
            AndroidInvitation.ACCEPTED -> Attendees.ATTENDEE_STATUS_ACCEPTED
            AndroidInvitation.TENTATIVE -> Attendees.ATTENDEE_STATUS_TENTATIVE
            AndroidInvitation.DECLINED -> Attendees.ATTENDEE_STATUS_DECLINED
            AndroidInvitation.UNANSWERED -> fail("An answer cannot be taken back.")
        }
        if (series || row(eventId).rule == null) {
            val changed = resolver.update(
                ContentUris.withAppendedId(Attendees.CONTENT_URI, ownAttendee(eventId)),
                ContentValues().apply { put(Attendees.ATTENDEE_STATUS, status) },
                null,
                null,
            )
            if (changed == 0) fail("The calendar did not take the answer.")
            find(id)
        } else {
            val values = ContentValues().apply {
                put(Events.ORIGINAL_INSTANCE_TIME, begin)
                put(Events.SELF_ATTENDEE_STATUS, status)
                put(Events.STATUS, Events.STATUS_CONFIRMED)
            }
            val uri = resolver.insert(
                ContentUris.withAppendedId(Events.CONTENT_EXCEPTION_URI, eventId),
                values,
            ) ?: fail("The calendar did not take the answer.")
            find("${ContentUris.parseId(uri)}:$begin")
        }
    }

    private fun ownAttendee(eventId: Long): Long {
        val owner = query(
            ContentUris.withAppendedId(Events.CONTENT_URI, eventId),
            arrayOf(Events.OWNER_ACCOUNT),
        ) { c -> c.getString(0) }.firstOrNull()
        return query(
            Attendees.CONTENT_URI,
            arrayOf(Attendees._ID, Attendees.ATTENDEE_EMAIL),
            "${Attendees.EVENT_ID} = $eventId",
        ) { c -> c.getLong(0) to c.getString(1) }
            .firstOrNull { owner != null && owner.equals(it.second, ignoreCase = true) }?.first
            ?: fail("The user is not among that event's guests.")
    }

    override fun delete(id: String, series: Boolean, callback: (Result<Unit>) -> Unit) = work(callback) {
        val (eventId, begin) = parse(id)
        val row = row(eventId)
        if (series || row.rule == null) {
            resolver.delete(ContentUris.withAppendedId(Events.CONTENT_URI, eventId), null, null)
        } else {
            val values = ContentValues().apply {
                put(Events.ORIGINAL_INSTANCE_TIME, begin)
                put(Events.STATUS, Events.STATUS_CANCELED)
            }
            resolver.insert(ContentUris.withAppendedId(Events.CONTENT_EXCEPTION_URI, eventId), values)
                ?: fail("The calendar did not take the deletion.")
        }
        Unit
    }

    private fun instances(fromMs: Long, toMs: Long): List<AndroidEvent> {
        val uri = Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, fromMs)
            ContentUris.appendId(it, toMs)
        }.build()
        return query(
            uri,
            arrayOf(
                Instances.EVENT_ID, Instances.BEGIN, Instances.END, Instances.CALENDAR_ID, Instances.TITLE,
                Instances.EVENT_LOCATION, Instances.DESCRIPTION, Instances.ALL_DAY, Instances.RRULE,
                Instances.ORIGINAL_ID, Instances.STATUS, Instances.ORGANIZER, Instances.OWNER_ACCOUNT,
                Instances.SELF_ATTENDEE_STATUS,
            ),
            "${Instances.STATUS} IS NULL OR ${Instances.STATUS} != ${Events.STATUS_CANCELED}",
        ) { c ->
            val allDay = c.getInt(7) != 0
            AndroidEvent(
                id = "${c.getLong(0)}:${c.getLong(1)}",
                calendarId = c.getLong(3).toString(),
                title = c.getString(4) ?: "",
                startMs = shown(c.getLong(1), allDay),
                endMs = shown(c.getLong(2), allDay),
                allDay = allDay,
                location = c.getString(5)?.ifEmpty { null },
                notes = c.getString(6)?.ifEmpty { null },
                repeats = c.getString(8) != null || !c.isNull(9),
                invitation = invitation(c.getString(11), c.getString(12), c.getInt(13)),
            )
        }
    }

    private fun invitation(organizer: String?, owner: String?, status: Int): AndroidInvitation? {
        if (organizer.isNullOrEmpty() || organizer.equals(owner, ignoreCase = true)) return null
        return when (status) {
            Attendees.ATTENDEE_STATUS_ACCEPTED -> AndroidInvitation.ACCEPTED
            Attendees.ATTENDEE_STATUS_TENTATIVE -> AndroidInvitation.TENTATIVE
            Attendees.ATTENDEE_STATUS_DECLINED -> AndroidInvitation.DECLINED
            else -> AndroidInvitation.UNANSWERED
        }
    }

    private fun find(id: String): AndroidEvent {
        val (eventId, begin) = parse(id)
        return instances(begin, begin + 1).firstOrNull { it.id == "$eventId:$begin" }
            ?: fail("There is no event with the id $id.")
    }

    private data class Row(val start: Long, val allDay: Boolean, val rule: String?)

    private fun row(eventId: Long): Row = query(
        ContentUris.withAppendedId(Events.CONTENT_URI, eventId),
        arrayOf(Events.DTSTART, Events.ALL_DAY, Events.RRULE),
    ) { c -> Row(c.getLong(0), c.getInt(1) != 0, c.getString(2)) }.firstOrNull()
        ?: fail("There is no event with the id $eventId.")

    // The fields given, as provider columns. A repeating event's length is a
    // DURATION, never a DTEND, measured from [repeatingFrom] where no new
    // start is given: the start of the occurrence the end was given for.
    private fun values(fields: AndroidEventFields, allDay: Boolean, repeatingFrom: Long?) = ContentValues().apply {
        fields.title?.let { put(Events.TITLE, it) }
        fields.location?.let { put(Events.EVENT_LOCATION, it) }
        fields.notes?.let { put(Events.DESCRIPTION, it) }
        fields.allDay?.let { put(Events.ALL_DAY, if (it) 1 else 0) }
        if (allDay && (fields.startMs != null || fields.allDay == true)) put(Events.EVENT_TIMEZONE, "UTC")
        val start = fields.startMs?.let { stored(it, allDay) }
        val end = fields.endMs?.let { stored(it, allDay) }
        start?.let { put(Events.DTSTART, it) }
        if (end != null) {
            if (repeatingFrom != null) {
                put(Events.DURATION, "P${(end - (start ?: repeatingFrom)) / 1000}S")
            } else {
                put(Events.DTEND, end)
            }
        }
        if (fields.alertMinutes != null) put(Events.HAS_ALARM, if (fields.alertMinutes.isEmpty()) 0 else 1)
    }

    private fun setAlerts(eventId: Long, minutes: List<Long>) {
        resolver.delete(Reminders.CONTENT_URI, "${Reminders.EVENT_ID} = ?", arrayOf(eventId.toString()))
        for (m in minutes) {
            resolver.insert(
                Reminders.CONTENT_URI,
                ContentValues().apply {
                    put(Reminders.EVENT_ID, eventId)
                    put(Reminders.MINUTES, m)
                    put(Reminders.METHOD, Reminders.METHOD_ALERT)
                },
            )
        }
    }

    private fun defaultCalendar(): Long {
        val writable = query(
            Calendars.CONTENT_URI,
            arrayOf(Calendars._ID, Calendars.IS_PRIMARY),
            "${Calendars.VISIBLE} = 1 AND ${Calendars.CALENDAR_ACCESS_LEVEL} >= ${Calendars.CAL_ACCESS_CONTRIBUTOR}",
        ) { c -> c.getLong(0) to (c.getInt(1) != 0) }
        return (writable.firstOrNull { it.second } ?: writable.firstOrNull())?.first
            ?: fail("No calendar on this device can be written.")
    }

    private fun <T> query(
        uri: android.net.Uri,
        columns: Array<String>,
        selection: String? = null,
        read: (Cursor) -> T,
    ): List<T> = resolver.query(uri, columns, selection, null, null)?.use { c ->
        buildList { while (c.moveToNext()) add(read(c)) }
    } ?: emptyList()

    private fun parse(id: String): Pair<Long, Long> {
        val parts = id.split(":")
        val eventId = parts.getOrNull(0)?.toLongOrNull()
        val begin = parts.getOrNull(1)?.toLongOrNull()
        if (eventId == null || begin == null) fail("There is no event with the id $id.")
        return eventId to begin
    }

    private fun <T> work(callback: (Result<T>) -> Unit, task: () -> T) {
        if (!permission.granted()) {
            return callback(Result.failure(AndroidCalendarError("denied", "Calendar access is off for Entoli.")))
        }
        worker.execute {
            val result = try {
                Result.success(task())
            } catch (e: AndroidCalendarError) {
                Result.failure(e)
            } catch (e: Exception) {
                Result.failure(AndroidCalendarError("calendar", e.message ?: e.javaClass.simpleName))
            }
            main.post { callback(result) }
        }
    }

    private fun fail(message: String): Nothing = throw AndroidCalendarError("calendar", message)

    private fun wire(access: RuntimePermission.Access): AndroidCalendarAccess = when (access) {
        RuntimePermission.Access.GRANTED -> AndroidCalendarAccess.GRANTED
        RuntimePermission.Access.NOT_ASKED -> AndroidCalendarAccess.NOT_ASKED
        RuntimePermission.Access.DENIED -> AndroidCalendarAccess.DENIED
    }

    private companion object {
        // The provider keeps an all-day event at UTC midnights; Dart speaks
        // the device's local midnights, so the day is the same anywhere.
        fun shown(stored: Long, allDay: Boolean): Long {
            if (!allDay) return stored
            val utc = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { timeInMillis = stored }
            return Calendar.getInstance().apply {
                clear()
                set(utc.get(Calendar.YEAR), utc.get(Calendar.MONTH), utc.get(Calendar.DAY_OF_MONTH))
            }.timeInMillis
        }

        fun stored(shown: Long, allDay: Boolean): Long {
            if (!allDay) return shown
            val local = Calendar.getInstance().apply { timeInMillis = shown }
            return Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
                clear()
                set(local.get(Calendar.YEAR), local.get(Calendar.MONTH), local.get(Calendar.DAY_OF_MONTH))
            }.timeInMillis
        }
    }
}
