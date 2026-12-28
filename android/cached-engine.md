# The cached engine

The cached `FlutterEngine` behind the second half of staying alive: how a
relaunch reattaches to the isolate that is already running, when it is thrown
away, and why every channel is registered against the application context. See
`AGENTS.md` for the Android overview and `staying-alive.md` for the services
that hold the process, and `waking.md` for the cold-started engine an alarm
builds.

## The cached engine

Two halves, and only together: the service stops the *process* being killed, and
a **cached `FlutterEngine`** stops the *isolate* dying with the activity when the
app is swiped off the recents list. `MainActivity.provideFlutterEngine` hands the
activity the one engine `AppEngine.ensure` builds and caches in
`FlutterEngineCache`; `FlutterActivity` already declines to destroy an engine
the host provided, and the delegate runs the Dart entrypoint
only while Dart is not already executing, so a relaunch reattaches to the
running app rather than starting it again. `main` therefore does not run twice,
which is what makes the controllers, the sessions and the settings cache still
be there.

That is also why `onDestroy` throws the engine away again when the activity is
finishing and `ForegroundWork.busy` is false — which counts voice mode too,
since the session it holds is in that same isolate. Cached unconditionally it would be a
permanent change to what "a restart" means: `main` builds the `PromptLibrary`
once and the `Documents` cache reads each file once, and both are documented as
picking up an edit made behind the app's back on the next restart. With no eviction that
restart would only ever come when Android reclaimed the process, which is
nothing the user can do on purpose. So the sticky isolate lasts exactly as long
as the thing that needs it, and closing the app with nothing running gives a
genuinely fresh one next time.

An engine outliving its activity is also why every channel is registered on
the engine against the application context rather than in `MainActivity`: a
handler closing over the activity would hold a destroyed one for the life of
the process. `FilesChannel` starts everything it starts with
`FLAG_ACTIVITY_NEW_TASK`, which is what an application context needs.
