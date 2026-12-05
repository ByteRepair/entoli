package io.byterepair.entoli.integrations.clock

import android.app.AlarmManager
import android.content.Context
import android.content.Intent
import android.provider.AlarmClock
import java.util.Calendar

// The clock integration over the Clock app's AlarmClock intents, which set
// an alarm or a timer without showing the Clock app. The Clock app keeps
// what they set, so it cannot be listed or cancelled from here; AlarmManager
// says only when the next alarm rings.
class AndroidClock(private val context: Context) : AndroidClockApi {

    override fun available(): Boolean =
        Intent(AlarmClock.ACTION_SET_ALARM).resolveActivity(context.packageManager) != null

    override fun setAlarm(hour: Long, minute: Long, label: String?, days: List<Long>) {
        val intent = Intent(AlarmClock.ACTION_SET_ALARM)
            .putExtra(AlarmClock.EXTRA_HOUR, hour.toInt())
            .putExtra(AlarmClock.EXTRA_MINUTES, minute.toInt())
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true)
        label?.let { intent.putExtra(AlarmClock.EXTRA_MESSAGE, it) }
        if (days.isNotEmpty()) {
            intent.putIntegerArrayListExtra(AlarmClock.EXTRA_DAYS, ArrayList(days.map(::calendarDay)))
        }
        start(intent)
    }

    override fun setTimer(seconds: Long, label: String?) {
        val intent = Intent(AlarmClock.ACTION_SET_TIMER)
            .putExtra(AlarmClock.EXTRA_LENGTH, seconds.toInt())
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true)
        label?.let { intent.putExtra(AlarmClock.EXTRA_MESSAGE, it) }
        start(intent)
    }

    override fun nextAlarmMs(): Long? =
        context.getSystemService(AlarmManager::class.java).nextAlarmClock?.triggerTime

    private fun start(intent: Intent) {
        if (intent.resolveActivity(context.packageManager) == null) {
            throw AndroidClockError("no-clock", "No app on this device takes alarms.")
        }
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    // ISO's 1 Monday to 7 Sunday, as java.util.Calendar's 1 Sunday to 7
    // Saturday.
    private fun calendarDay(iso: Long): Int = if (iso == 7L) Calendar.SUNDAY else iso.toInt() + 1
}
