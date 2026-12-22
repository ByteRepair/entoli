package io.byterepair.entoli

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import io.flutter.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// Holds the process busy while there is work it must not lose. One service per
// kind, since Android insists a service holding the microphone be of a
// different type. See "Staying alive off screen" in AGENTS.md.
abstract class ForegroundWork : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    // The last intent this service was started for, what a swiped-away
    // notification is rebuilt from; the Stop intent is answered above and
    // returns before the assignment.
    private var lastIntent: Intent? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var watching = false

    /// Which Dart `BackgroundJob` this is, and so what Stop reports.
    protected abstract val job: String
    protected abstract val channelId: String
    protected abstract val channelLabel: String
    protected abstract val notificationId: Int
    protected abstract val serviceType: Int

    /// A type added on top of serviceType where Android allows it, such as
    /// location for a turn, which Android 14+ grants only with the permission
    /// held and the app in use.
    protected open val optionalServiceType: Int
        get() = 0

    // What the slot was last attached with, so a resume re-attaches only once
    // the optional type has become available.
    private var attachedType = 0

    /// How loud the channel is; the prefill overrides it, being work the user
    /// set going and then left.
    protected open val importance: Int
        get() = NotificationManager.IMPORTANCE_LOW

    /// What the notification's one action button says; null for no button,
    /// since a backup cut off part-way is a broken one.
    protected open val actionLabel: String?
        get() = "Stop"

    /// Whether a notification swiped off the shade is put back: Android 14+
    /// lets the user dismiss one, taking its Stop button with it. See the sync
    /// one.
    protected open val rePostOnSwipe: Boolean
        get() = false

    protected abstract fun describe(intent: Intent, builder: Notification.Builder)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            // Dart stops the work and the emptied hold stops this service, so
            // the notification goes when the work does; with no channel there
            // is nobody to ask.
            channel?.invokeMethod("stopRequested", job) ?: stopSelf()
            return START_NOT_STICKY
        }

        try {
            attach(intent ?: Intent())
        } catch (e: Exception) {
            // Refusing is allowed — the daily cap spent, or no microphone
            // permission — and an uncaught refusal here is a crash.
            Log.w(TAG, "Foreground service refused: $e")
            stopSelf()
            return START_NOT_STICKY
        }
        lastIntent = intent
        live[javaClass] = this
        acquireWakeLock()
        if (rePostOnSwipe) startSwipeWatch()
        // Not START_STICKY: a restart would have no work to keep alive, since
        // it died with the process.
        return START_NOT_STICKY
    }

    // Android 15 caps a service at six hours a day and crashes the app if it
    // does not stop promptly once told; the work is left running.
    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.i(TAG, "Foreground service timed out; the process is killable again.")
        stopSelf()
    }

    // Put the notification in the foreground slot; service types arrived in
    // Android 10, below which the manifest's is ignored and only the
    // two-argument call exists.
    private fun attach(intent: Intent) {
        val notification = notification(intent)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            startForeground(notificationId, notification)
            return
        }
        val optional = optionalServiceType
        if (optional != 0) {
            try {
                startForeground(notificationId, notification, serviceType or optional)
                attachedType = serviceType or optional
                return
            } catch (e: SecurityException) {
                Log.i(TAG, "Foreground service type $optional refused, holding without it: $e")
            }
        }
        startForeground(notificationId, notification, serviceType)
        attachedType = serviceType
    }

    // A permission granted while the service runs adds its type only through
    // another startForeground, allowed now the app has just come to the front.
    private fun reattachIfWider() {
        val optional = optionalServiceType
        if (optional == 0 || attachedType and optional != 0) return
        try {
            attach(lastIntent ?: Intent())
        } catch (e: Exception) {
            Log.w(TAG, "Foreground service re-attach refused: $e")
        }
    }

    // A progress tick: the notification redrawn in place, without another
    // startForegroundService round through the system.
    private fun update(intent: Intent) {
        lastIntent = intent
        getSystemService(NotificationManager::class.java).notify(notificationId, notification(intent))
    }

    override fun onDestroy() {
        if (live[javaClass] === this) live.remove(javaClass)
        mainHandler.removeCallbacksAndMessages(null)
        wakeLock?.takeIf { it.isHeld }?.release()
        super.onDestroy()
    }

    // A foreground service is not kept awake, so this holds the device up; the
    // timeout is a backstop against leaking the lock.
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$TAG:$job").apply {
            acquire(WAKE_LOCK_TIMEOUT_MS)
        }
    }

    // Android 14+ lets a user swipe the notification away while the service
    // goes on, taking the one outside button with it. Nothing is told of the
    // dismissal, so the shade is polled; rebuilding through startForeground is
    // legal and silent, setOnlyAlertOnce being on.
    private fun startSwipeWatch() {
        if (watching) return
        watching = true
        mainHandler.postDelayed(::swipeTick, SWIPE_POLL_MS)
    }

    private fun swipeTick() {
        if (!watching) return
        val posted = getSystemService(NotificationManager::class.java)
            .activeNotifications.any { it.id == notificationId }
        if (!posted) {
            try {
                attach(lastIntent ?: Intent())
            } catch (e: Exception) {
                // The same refusals onStartCommand catches; logged and retried
                // on the next tick.
                Log.w(TAG, "Foreground service re-post refused: $e")
            }
        }
        mainHandler.postDelayed(::swipeTick, SWIPE_POLL_MS)
    }

    private fun notification(intent: Intent): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(channelId, channelLabel, importance)
        )

        val builder = Notification.Builder(this, channelId)
            .setContentTitle(applicationInfo.loadLabel(packageManager))
            // The monochrome adaptive layer: already a silhouette on
            // transparent, which is what a status bar icon has to be.
            .setSmallIcon(R.drawable.ic_cookie_monochrome)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        actionLabel?.let {
            builder.addAction(Notification.Action.Builder(null as Icon?, it, pendingStop()).build())
        }

        builder.setContentIntent(
            PendingIntent.getActivity(
                this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
            )
        )

        describe(intent, builder)
        return builder.build()
    }

    private fun pendingStop() = PendingIntent.getService(
        this,
        // Per service: PendingIntents differing only in their component would
        // otherwise be one, and every Stop would stop the same thing.
        notificationId,
        Intent(this, javaClass).setAction(ACTION_STOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    companion object {
        private const val TAG = "ForegroundWork"
        const val ACTION_STOP = "io.byterepair.entoli.STOP"
        private const val WAKE_LOCK_TIMEOUT_MS = 6L * 60 * 60 * 1000
        private const val SWIPE_POLL_MS = 1000L

        // Static because a service has to reach the channel and is not what
        // registered it; there is one engine per process, cached for its life.
        private var channel: MethodChannel? = null

        private var turns = 0
        private var listening = false
        private var downloading = false
        private var prefilling = false
        private var syncing = false
        private var signingIn = false
        private var backingUp = false

        // A hold the alarm receiver took before Dart was listening; it starts
        // AgentService itself — see ReminderReceiver — so `busy` counts it, and
        // Dart releases it through `doneFiring`.
        private var alarmHold = false

        // The services in the foreground now, so a progress tick updates one
        // rather than starting it again.
        private val live = mutableMapOf<Class<out ForegroundWork>, ForegroundWork>()

        // Whether the isolate has work the process must not be killed for;
        // MainActivity reads it to decide whether to keep the engine.
        val busy: Boolean
            get() = turns > 0 || listening || downloading || prefilling ||
                syncing || signingIn || backingUp || alarmHold

        fun holdForAlarm() {
            alarmHold = true
        }

        // Dart has dealt with what an alarm woke it for; the service goes
        // unless a turn is holding it.
        fun releaseAlarmHold(context: Context) {
            alarmHold = false
            hold(context.applicationContext, AgentService::class.java, turns > 0) {
                it.putExtra(AgentService.EXTRA_TURNS, turns)
            }
        }

        fun register(context: Context, messenger: BinaryMessenger) {
            val appContext = context.applicationContext
            channel = MethodChannel(messenger, "agent_chat/background").apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "running" -> {
                            turns = call.arguments as? Int ?: 0
                            hold(appContext, AgentService::class.java, turns > 0) {
                                it.putExtra(AgentService.EXTRA_TURNS, turns)
                            }
                        }
                        "listening" -> {
                            listening = call.arguments as? Boolean ?: false
                            hold(appContext, VoiceService::class.java, listening)
                        }
                        "downloading" -> {
                            @Suppress("UNCHECKED_CAST")
                            val notice = call.arguments as? Map<String, Any?>
                            downloading = notice != null
                            hold(appContext, DownloadService::class.java, downloading) {
                                it.putExtra(DownloadService.EXTRA_LABEL, notice?.get("label") as? String)
                                it.putExtra(DownloadService.EXTRA_RECEIVED, (notice?.get("received") as? Number)?.toLong() ?: 0L)
                                it.putExtra(DownloadService.EXTRA_TOTAL, (notice?.get("total") as? Number)?.toLong() ?: 0L)
                            }
                        }
                        "prefilling" -> {
                            val model = call.arguments as? String
                            prefilling = model != null
                            hold(appContext, PrefillService::class.java, prefilling) {
                                it.putExtra(PrefillService.EXTRA_MODEL, model)
                            }
                        }
                        "syncing" -> {
                            @Suppress("UNCHECKED_CAST")
                            val notice = call.arguments as? Map<String, Any?>
                            syncing = notice != null
                            hold(appContext, SyncService::class.java, syncing) {
                                @Suppress("UNCHECKED_CAST")
                                val names = notice?.get("names") as? List<String>
                                it.putStringArrayListExtra(SyncService.EXTRA_NAMES, ArrayList(names ?: emptyList()))
                            }
                        }
                        "signingIn" -> {
                            val plan = call.arguments as? String
                            signingIn = plan != null
                            hold(appContext, SignInService::class.java, signingIn) {
                                it.putExtra(SignInService.EXTRA_PLAN, plan)
                            }
                        }
                        "backingUp" -> {
                            val work = call.arguments as? String
                            backingUp = work != null
                            hold(appContext, BackupService::class.java, backingUp) {
                                it.putExtra(BackupService.EXTRA_WORK, work)
                            }
                        }
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                }
            }
        }

        /// The activity is in front again, so any running service may take a
        /// type whose permission was granted since it started.
        fun onAppResumed() {
            live.values.toList().forEach { it.reattachIfWider() }
        }

        // Only ever called from work that starts with a tap: a backgrounded app
        // may not start a foreground service at all.
        private fun hold(
            context: Context,
            service: Class<out ForegroundWork>,
            wanted: Boolean,
            describe: (Intent) -> Unit = {},
        ) {
            val intent = Intent(context, service)
            if (!wanted) {
                // Forgotten now, not at onDestroy: a hold arriving before the
                // stop lands must start the service again, not redraw it.
                live.remove(service)
                context.stopService(intent)
                // The last piece of work just ended. If no activity ever
                // attached, the alarm-woken isolate is an app nobody is looking
                // at, which nothing will reattach to; release it. See
                // AppEngine.
                AppEngine.releaseIfUnwanted()
                return
            }
            describe(intent)
            live[service]?.let { return it.update(intent) }
            context.startForegroundService(intent)
        }
    }
}
