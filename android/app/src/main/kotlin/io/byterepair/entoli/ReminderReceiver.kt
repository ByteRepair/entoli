package io.byterepair.entoli

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.flutter.Log

// An alarm went off: the id is stashed for Dart to claim and the service is
// started here, synchronously, since Dart's first channel round trip may fall
// outside the allowlist an exact alarm opens.
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_FIRE) return
        val appContext = context.applicationContext
        val code = intent.getIntExtra(EXTRA_CODE, -1)
        val id = triggerIdFor(appContext, code) ?: run {
            Log.w(TAG, "No trigger holds request code $code; alarm dropped")
            return
        }
        RemindersChannel.receiveFire(appContext, id)
        try {
            appContext.startForegroundService(
                Intent(appContext, AgentService::class.java)
                    .putExtra(AgentService.EXTRA_TURNS, 1),
            )
            // What this started is a hold like any other, which ForegroundWork
            // has to count so the engine is not thrown away under the turn;
            // Dart releases it through `doneFiring`.
            ForegroundWork.holdForAlarm()
        } catch (e: Exception) {
            Log.w(TAG, "Could not hold the process for reminder $id: $e")
        }
        AppEngine.runIfIdle(appContext)
    }

    // The alarm carries only its request code, the one thing Dart arms with;
    // the trigger it belongs to is whatever `reminders.json` says holds it now.
    private fun triggerIdFor(context: Context, code: Int): String? {
        if (code < 0) return null
        return try {
            val reminders = readReminders(context) ?: return null
            (0 until reminders.length())
                .map { reminders.getJSONObject(it) }
                .firstOrNull { it.optInt("requestCode", -1) == code }
                ?.optString("id")
                ?.takeIf { it.isNotEmpty() }
        } catch (e: Exception) {
            Log.w(TAG, "Could not read reminders for code $code: $e")
            null
        }
    }

    companion object {
        private const val TAG = "ReminderReceiver"
        const val ACTION_FIRE = "io.byterepair.entoli.FIRE_REMINDER"
        const val EXTRA_CODE = "reminder_code"
    }
}
