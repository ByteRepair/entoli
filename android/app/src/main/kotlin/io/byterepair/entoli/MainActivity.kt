package io.byterepair.entoli

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AppEngine.noteActivityAttached()
        requestNotifications()
        // A recreated activity is handed the launch intent again, already
        // consumed in a process that has since died.
        if (savedInstanceState == null) receive(intent)
    }

    // Also where the system's permission dialog returns to.
    override fun onResume() {
        super.onResume()
        ForegroundWork.onAppResumed()
    }

    // A share or assistant gesture arriving while the app is already up;
    // singleTop keeps the two apart.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    // Reopened from recents, Android replays the launch intent; what it carried
    // was dealt with the first time.
    private fun receive(intent: Intent?) {
        if (intent == null || (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        FilesChannel.receive(this, intent)
        AssistantChannel.receive(intent)
        RemindersChannel.receive(this, intent)
    }

    // Cached, so the isolate outlives this activity and a turn survives the app
    // being swiped off the recents list; see AppEngine.
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        AppEngine.noteActivityAttached()
        return AppEngine.ensure(context)
    }

    // Empty because AppEngine.ensure registers plugins; the default would
    // register them a second time.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {}

    // Kept only while something needs it: cached unconditionally, `main` would
    // never re-run, and a setting edited behind its back would be ignored.
    override fun onDestroy() {
        super.onDestroy()
        if (isFinishing && !isChangingConfigurations && !ForegroundWork.busy) AppEngine.release()
    }

    // Asked on launch, not when a turn first needs one: by then there may be no
    // activity in front to ask through, and a service whose notification cannot
    // be shown is one nobody can stop.
    private fun requestNotifications() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val granted = checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
        if (granted == PackageManager.PERMISSION_GRANTED) return
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
    }
}
