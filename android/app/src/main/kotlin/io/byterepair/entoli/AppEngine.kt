package io.byterepair.entoli

import android.content.Context
import android.os.Process
import android.system.Os
import android.system.OsConstants
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugins.GeneratedPluginRegistrant
import java.io.File
// The one place the engine is built, so channels and plugins are registered
// once and every path gets the same engine.
object AppEngine {
    const val ID = "agent_chat"

    /// Whether an activity has ever attached; an alarm-woken engine nobody met
    /// is released when its work drains — see "Staying alive off screen".
    @Volatile
    var everAttached = false
        private set

    fun noteActivityAttached() {
        everAttached = true
    }

    fun ensure(context: Context): FlutterEngine {
        FlutterEngineCache.getInstance().get(ID)?.let { return it }
        val appContext = context.applicationContext
        val engine = FlutterEngine(appContext)
        // Registered against the application context: the engine outlives any
        // activity, so a handler closing over one would hold a destroyed
        // activity.
        ClipboardChannel.register(appContext, engine.dartExecutor.binaryMessenger)
        DeviceChannel.register(appContext, engine.dartExecutor.binaryMessenger)
        ForegroundWork.register(appContext, engine.dartExecutor.binaryMessenger)
        FilesChannel.register(appContext, engine.dartExecutor.binaryMessenger)
        AssistantChannel.register(engine.dartExecutor.binaryMessenger)
        VoiceChannel.register(appContext, engine.dartExecutor.binaryMessenger)
        ToolsChannel.register(appContext, engine.dartExecutor.binaryMessenger)
        RemindersChannel.register(appContext, engine.dartExecutor.binaryMessenger)
        BrowserChannel.register(appContext, engine.dartExecutor.binaryMessenger)
        // Before anything executes: main's first awaited calls hit plugins and
        // channels immediately, so getting this order wrong shows as a
        // MissingPluginException at startup.
        GeneratedPluginRegistrant.registerWith(engine)
        FlutterEngineCache.getInstance().put(ID, engine)
        return engine
    }

    /// Execute `main` if it is not already running; both callers sit on the
    /// main looper, so this cannot race the activity's check-and-run.
    fun runIfIdle(context: Context) {
        val engine = ensure(context.applicationContext)
        if (engine.dartExecutor.isExecutingDart) return
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(context.applicationContext)
        loader.ensureInitializationComplete(context.applicationContext, emptyArray())
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }

    /// Release a cold-start engine no activity attached to; one an activity did
    /// attach to is MainActivity.onDestroy's to release.
    fun releaseIfUnwanted() {
        if (everAttached || ForegroundWork.busy) return
        release()
    }

    /// Drop the cached engine; the process lives on, so everAttached goes too.
    fun release() {
        everAttached = false
        val cache = FlutterEngineCache.getInstance()
        val engine = cache.get(ID) ?: return
        cache.remove(ID)
        killChildren()
        engine.destroy()
    }

    // Process.start children outlive the isolate and nothing here stops them;
    // only direct children, since deeper ones are reparented.
    private fun killChildren() {
        val me = Process.myPid()
        File("/proc").listFiles()?.forEach { dir ->
            val pid = dir.name.toIntOrNull() ?: return@forEach
            try {
                // `pid (comm) state ppid ...`; comm may hold spaces and parens.
                val stat = File(dir, "stat").readText()
                val ppid = stat.substringAfterLast(')').trim().split(' ')[1].toInt()
                if (ppid == me) Os.kill(pid, OsConstants.SIGKILL)
            } catch (e: Exception) {
                // Gone between the listing and the read, or not ours to signal.
            }
        }
    }
}
