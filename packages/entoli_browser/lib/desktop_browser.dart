part of "cdp_browser.dart";

/// A Chromium-family browser launched with its own profile and driven over the
/// DevTools Protocol: started on the first call that needs it, quit after
/// [idle], with the profile kept so a login outlives the process.
class DesktopBrowser extends CdpBrowser {
  DesktopBrowser({
    required this.browserDir,
    required this.picked,
    required this.visible,
    required this.environment,
    required super.embedded,
    this.idle = _tenIdleMinutes,
  }) {
    _awake = AwakeClock(onResume: _onResume);
    _urls = TabUrls(File(p.join(browserDir, "tabs.json")))..load();
    _openTabs.addListener(_rescheduleIdle);
  }

  /// `<cache>/browser`: the download, the profile and the probes under it.
  final String browserDir;

  /// The setting: null off, [embeddedBrowserId], or an executable's path.
  final String? Function() picked;

  /// The setting: whether the browser runs with a window.
  final bool Function() visible;

  /// The whole environment a launched browser gets. The app binds its own
  /// less the AppImage variables, which Helium's AppImage would read as its
  /// own.
  final Map<String, String> Function() environment;

  static Duration? _tenIdleMinutes() => BrowserIdle.tenMinutes.duration;

  /// How long a tab may go unused before it is closed; null never reclaims for
  /// idleness. Read afresh so a setting change reaches a running browser.
  final Duration? Function() idle;

  String get _profile => p.join(browserDir, "profile");

  String? get _executable {
    final value = picked();
    if (value == null) return null;
    if (value == embeddedBrowserId) return embedded.executable;
    return File(value).existsSync() ? value : null;
  }

  @override
  bool get configured => _executable != null;

  /// Each executable's own user agent with "Headless" taken out, learned on
  /// its first hidden launch this run.
  final _userAgents = <String, String>{};

  late final AwakeClock _awake;
  late final TabUrls _urls;
  final _demand = <String, TabDemand>{};
  Timer? _idleTimer;
  Future<void>? _recovering;
  var _lifetime = 0;

  TabDemand _demandOf(String chatId) =>
      _demand.putIfAbsent(chatId, () => TabDemand(_awake.elapsed));

  /// The agent or the user is using [chatId]'s tab.
  @override
  void _touch(String chatId) {
    _demandOf(chatId).touch(_awake.elapsed);
  }

  @override
  void _callStarted(String chatId) {
    _demandOf(chatId).calls++;
    _rescheduleIdle();
  }

  @override
  void _callEnded(String chatId) {
    final demand = _demandOf(chatId);
    if (demand.calls > 0) demand.calls--;
    demand.lastUsed = _awake.elapsed;
    _rescheduleIdle();
  }

  @override
  void _viewerStarted(String chatId) {
    _demandOf(chatId).viewers++;
    _rescheduleIdle();
  }

  @override
  void _viewerEnded(String chatId) {
    final demand = _demandOf(chatId);
    if (demand.viewers > 0) demand.viewers--;
    demand.lastUsed = _awake.elapsed;
    _rescheduleIdle();
  }

  @override
  void beginTurn(String chatId) {
    _demandOf(chatId).turns++;
    _rescheduleIdle();
  }

  @override
  void endTurn(String chatId) {
    final demand = _demandOf(chatId);
    if (demand.turns > 0) demand.turns--;
    demand.lastUsed = _awake.elapsed;
    _rescheduleIdle();
  }

  @override
  void _urlChanged(String chatId, String url) => _urls.remember(chatId, url);

  @override
  String? _savedUrl(String chatId) => _urls[chatId];

  @override
  Future<void> closeTab(String chatId) async {
    _urls.forget(chatId);
    final tab = _tabs.remove(chatId);
    if (tab == null) return;
    _demand.remove(chatId);
    final page = tab._page;
    final cdp = _running?.cdp;
    tab._forget();
    if (page != null && cdp != null && !cdp.isClosed) {
      try {
        await cdp.send("Target.closeTarget", params: {"targetId": page.target});
      } catch (_) {
        // Already gone: the tab is forgotten either way.
      }
    }
    if (_openTabs.value.isEmpty && _running != null) {
      await _quit("The browser quit when its last tab closed.");
    } else {
      _rescheduleIdle();
    }
  }

  @override
  void _tabClosed(String chatId) {
    _rescheduleIdle();
    if (_openTabs.value.isEmpty && _running != null) {
      unawaited(_quit("The browser quit when its last tab closed."));
    }
  }

  void _onResume(Duration suspended) {
    _rescheduleIdle();
    unawaited(_afterResume());
  }

  /// After sleep, make sure the same browser still answers; a dropped
  /// connection is recovered as any other.
  Future<void> _afterResume() async {
    final running = _running;
    if (running == null) return;
    if (running.cdp.isClosed) {
      await _recover();
      return;
    }
    try {
      await running.cdp.send(
        "Browser.getVersion",
        timeout: const Duration(seconds: 3),
      );
    } catch (_) {
      await _recover();
    }
  }

  static const _idlePoll = Duration(minutes: 1);

  /// One timer for the earliest idle deadline among open tabs that nothing is
  /// waiting on. Sleep never moves the awake clock, so it never brings one
  /// closer. A one-minute poll lets a changed setting reach a running browser.
  void _rescheduleIdle() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_running == null) return;
    final idle = this.idle();
    final now = _awake.elapsed;
    var open = false;
    Duration? soonest;
    for (final entry in _tabs.entries) {
      if (entry.value._shown.value == null) continue;
      open = true;
      final remaining = _demandOf(entry.key).remaining(now, idle);
      if (remaining == null) continue;
      if (soonest == null || remaining < soonest) soonest = remaining;
    }
    if (!open) return;
    final wait = soonest == null || soonest > _idlePoll ? _idlePoll : soonest;
    _idleTimer = Timer(wait, _idleCheck);
  }

  void _idleCheck() {
    _idleTimer = null;
    if (_running == null) return;
    final idle = this.idle();
    if (idle == null) {
      _rescheduleIdle();
      return;
    }
    final now = _awake.elapsed;
    final expired = <String>[
      for (final entry in _tabs.entries)
        if (entry.value._shown.value != null &&
            _demandOf(entry.key).expired(now, idle))
          entry.key,
    ];
    if (expired.isEmpty) {
      _rescheduleIdle();
      return;
    }
    unawaited(_reapIdle(expired, idle));
  }

  Future<void> _reapIdle(List<String> chatIds, Duration idle) async {
    for (final chatId in chatIds) {
      final tab = _tabs[chatId];
      if (tab == null || tab._shown.value == null) continue;
      if (_demandOf(chatId).held) continue;
      await tab._reapIdle(idle);
    }
    if (_openTabs.value.isEmpty) {
      await _quit("The browser quit after ${idle.inMinutes} idle minutes.");
    } else {
      _rescheduleIdle();
    }
  }

  /// The running browser, launched if none is or the pick has changed since.
  @override
  Future<_Running> _ensure(String chatId) async {
    _touch(chatId);
    final recovering = _recovering;
    if (recovering != null) await recovering;
    final exe =
        _executable ??
        (throw const CdpException(
          "No browser is picked, or the picked one is gone: see Settings > "
          "Agent Browser.",
        ));
    final windowed = visible() || _shown;
    final running = _running as _Running?;
    if (running != null &&
        running.executable == exe &&
        running.windowed == windowed &&
        !running.cdp.isClosed) {
      return running;
    }
    if (running != null) {
      await _quit("The browser restarted: its settings changed.");
    }
    final lifetime = _lifetime;
    final starting = _starting ??= _start(exe, windowed: windowed).then((
      started,
    ) {
      if (lifetime != _lifetime) {
        unawaited(_stop(started));
        throw const CdpException("The browser was closed while starting.");
      }
      return _attachStarted(started);
    });
    try {
      return await starting as _Running;
    } finally {
      if (identical(_starting, starting)) _starting = null;
    }
  }

  Future<_Running> _attachStarted(_Running started) async {
    await _watchDownloads(started);
    _running = started;
    _awake.start();
    _isRunning.value = true;
    _watchEnd(started);
    return started;
  }

  void _watchEnd(_Running running) {
    final cdp = running.cdp;
    unawaited(
      cdp.done.then((_) {
        if (!identical(_running, running) || !identical(running.cdp, cdp)) {
          return;
        }
        unawaited(_recover());
      }),
    );
  }

  Future<int?> _waitExit(_Running running, Duration limit) async {
    final until = DateTime.now().add(limit);
    while (running.exitCode == null && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return running.exitCode;
  }

  Future<void> _recover() {
    final recovering = _recovering;
    if (recovering != null) return recovering;
    late final Future<void> future;
    future = _recoverOnce()
        .catchError((Object e) {
          logFailure(_tag, "the browser could not be recovered", e);
        })
        .whenComplete(() {
          if (identical(_recovering, future)) _recovering = null;
        });
    _recovering = future;
    return future;
  }

  Future<void> _recoverOnce() async {
    final lost = _running as _Running?;
    if (lost == null) return;
    final wait = lost.windowed
        ? const Duration(seconds: 2)
        : const Duration(milliseconds: 250);
    await _waitExit(lost, wait);
    if (!identical(_running, lost)) return;
    if (lost.windowed && lost.exitCode == 0) {
      _ended();
      await _quit("The browser was closed.");
      return;
    }
    if (lost.exitCode == null && await _reconnect(lost)) return;
    if (lost.exitCode == null) {
      // Still alive but unreachable: stop it before launching another.
      try {
        await _stop(lost);
      } catch (_) {
        // It will be reaped by the profile lock on the next launch.
      }
    }
    if (identical(_running, lost)) _running = null;
    _isRunning.value = false;
    await _relaunchAndRestore(lost.windowed || _shown);
  }

  /// A new connection to the same process, with every open tab put back on it.
  Future<bool> _reconnect(_Running lost) async {
    if (!identical(_running, lost)) return false;
    try {
      final url = await _devToolsUrl(
        File(p.join(_profile, "DevToolsActivePort")),
      );
      if (url == null) return false;
      final connection = await CdpConnection.connect(url);
      if (!identical(_running, lost)) {
        await connection.close();
        return false;
      }
      try {
        await lost.cdp.close();
      } catch (_) {
        // Already gone.
      }
      lost.cdp = connection;
      _watchEnd(lost);
      await _watchDownloads(lost);
      for (final tab in [..._tabs.values]) {
        if (!identical(_tabs[tab.chatId], tab)) continue;
        if (tab._shown.value == null && tab._page == null) continue;
        await tab._reattach(connection, windowed: lost.windowed);
        _touch(tab.chatId);
      }
      return true;
    } catch (e) {
      logFailure(_tag, "the browser connection could not be reattached", e);
      return false;
    }
  }

  /// Brings up a new browser and puts the tabs that were open back on their
  /// pages.
  Future<void> _relaunchAndRestore(bool windowed) async {
    final open = [
      for (final tab in _tabs.values)
        if (tab._shown.value != null || tab._page != null) tab,
    ];
    if (open.isEmpty) {
      await _quit("The browser was closed.");
      return;
    }
    final exe = _executable;
    if (exe == null) {
      await _quit("The browser was closed.");
      return;
    }
    final lifetime = _lifetime;
    try {
      final started = await _start(exe, windowed: windowed);
      if (lifetime != _lifetime) {
        await _stop(started);
        return;
      }
      await _attachStarted(started);
      for (final tab in open) {
        if (!identical(_tabs[tab.chatId], tab)) continue;
        if (tab._shown.value == null && tab._page == null) continue;
        try {
          await tab._restoreAcrossProcess(
            started.cdp,
            windowed: started.windowed,
          );
          _touch(tab.chatId);
        } catch (e) {
          logFailure(_tag, "a tab could not be restored", e);
          tab._lose("The browser was closed.");
        }
      }
      if (_openTabs.value.isEmpty) {
        await _quit("The browser was closed.");
      } else {
        _rescheduleIdle();
      }
    } catch (e) {
      logFailure(_tag, "the browser could not be restored", e);
      await _quit("The browser was closed.");
    }
  }

  /// A hidden launch says it is headless in its user agent, which a bot check
  /// reads, so the first asks for the browser's own and launches again with the
  /// word taken out — by flag, so frames and workers send it too.
  Future<_Running> _start(String exe, {required bool windowed}) async {
    if (windowed) return _launch(exe, _profile, environment());
    final known = _userAgents[exe];
    if (known != null) {
      return _launch(
        exe,
        _profile,
        environment(),
        headless: true,
        userAgent: known,
      );
    }
    final probe = await _launch(exe, _profile, environment(), headless: true);
    final agent =
        (await probe.cdp.send("Browser.getVersion"))["userAgent"] as String? ??
        "";
    if (!agent.contains("HeadlessChrome")) {
      _userAgents[exe] = agent;
      return probe;
    }
    await _stop(probe);
    final fixed = agent.replaceAll("HeadlessChrome", "Chrome");
    _userAgents[exe] = fixed;
    return _launch(
      exe,
      _profile,
      environment(),
      headless: true,
      userAgent: fixed,
    );
  }

  /// A launch in flight is waited out first, or it would come up on the
  /// profile being deleted; Windows will not delete a file a browser holds.
  @override
  Future<void> clearData() async {
    _lifetime++;
    final recovering = _recovering;
    if (recovering != null) await recovering;
    await _starting?.then((_) {}, onError: (_) {});
    await close(
      why:
          "The user deleted the browser's data: every site is "
          "signed out.",
    );
    final profile = Directory(_profile);
    if (profile.existsSync()) await profile.delete(recursive: true);
    _urls.clear();
    for (final tab in _tabs.values) {
      tab._lastUrl = null;
    }
  }

  @override
  Future<void> close({String why = "The user quit the browser."}) async {
    _lifetime++;
    if (why == "The user quit the browser.") {
      _urls.clear();
      for (final tab in _tabs.values) {
        tab._lastUrl = null;
      }
    }
    await super.close(why: why);
  }

  @override
  Future<void> _quit(String why, {_CdpTab? quietly}) async {
    _idleTimer?.cancel();
    _idleTimer = null;
    _awake.stop();
    if (quietly == null) _ended();
    await super._quit(why, quietly: quietly);
  }

  @override
  Future<void> _stopRunning(BrowserConnection running) =>
      _stop(running as _Running);

  @override
  Future<void> _show(_CdpTab tab) async {
    if (_running?.windowed ?? false) {
      await tab._attach();
      return;
    }
    String? url;
    if (tab._page != null) {
      try {
        url = await tab._eval("location.href") as String?;
      } catch (_) {
        // Nothing to come back to: the window opens blank.
      }
    }
    await _showWindow(tab);
    tab._note(
      "The user opened the browser in a window, which reloaded the page.",
    );
    if (url == null || url == "about:blank") {
      await tab._attach(restore: false);
    } else {
      await tab.goto(url);
    }
  }

  /// Quit the hidden browser so the next start comes up with a window.
  Future<void> _showWindow(_CdpTab by) async {
    await _quit("The browser restarted to open a window.", quietly: by);
    _shown = true;
  }

  String get _staging => p.join(browserDir, "downloads");

  /// Downloads land in [_staging] under the browser's own id and are moved into
  /// the tab's [_CdpTab.downloadDir] once whole: the behaviour is the browser's
  /// rather than a tab's. A hidden browser denies every download without this.
  Future<void> _watchDownloads(_Running running) async {
    final cdp = running.cdp;
    final begun = <String, Future<(_CdpTab?, String)>>{};
    cdp.events.where((e) => e.sessionId == null).listen((e) {
      final guid = e.params["guid"];
      if (guid is! String) return;
      if (e.method == "Browser.downloadWillBegin") {
        final name = "${e.params["suggestedFilename"] ?? ""}";
        begun[guid] = _tabOf(
          cdp,
          "${e.params["frameId"]}",
        ).then((tab) => (tab, name), onError: (_) => (null, name));
      } else if (e.method == "Browser.downloadProgress") {
        final state = e.params["state"];
        if (state == "inProgress") return;
        final download = begun.remove(guid);
        if (download == null) return;
        unawaited(
          download.then(
            (d) => state == "completed"
                ? _deliver(guid, d.$1, d.$2)
                : d.$1?._note("The download of ${d.$2} was cancelled."),
          ),
        );
      }
    });
    try {
      final staging = Directory(_staging);
      // What is left here is a download no tab could be found for, kept
      // until the next start.
      if (staging.existsSync()) await staging.delete(recursive: true);
      await staging.create(recursive: true);
      await cdp.send(
        "Browser.setDownloadBehavior",
        params: {
          "behavior": "allowAndName",
          "downloadPath": _staging,
          "eventsEnabled": true,
        },
      );
    } catch (e) {
      logFailure(_tag, "downloads could not be routed", e);
    }
  }

  /// The tab [frameId] is in: its main frame (whose id is the tab's), a
  /// frame inside it, or a popup it opened to download from.
  Future<_CdpTab?> _tabOf(CdpConnection cdp, String frameId) async {
    _CdpTab? byTarget(String? target) => _tabs.values
        .where((tab) => tab._page != null && tab._page!.target == target)
        .firstOrNull;
    final direct = byTarget(frameId);
    if (direct != null) return direct;
    final targets = await cdp.send("Target.getTargets");
    for (final info
        in (targets["targetInfos"] as List? ?? const []).cast<Map>()) {
      if (info["targetId"] == frameId) {
        final opener = byTarget(info["openerId"] as String?);
        if (opener != null) return opener;
      }
    }
    bool holds(Map frame) =>
        (frame["frame"] as Map?)?["id"] == frameId ||
        (frame["childFrames"] as List? ?? const []).cast<Map>().any(holds);
    for (final tab in _tabs.values) {
      final page = tab._page;
      if (page == null) continue;
      try {
        final tree = await cdp.send(
          "Page.getFrameTree",
          sessionId: page.session,
        );
        if (holds(tree["frameTree"] as Map? ?? const {})) return tab;
      } on CdpException {
        // That tab is closing; the download is not from it.
      }
    }
    return null;
  }

  /// Move a finished download out of [_staging] under its own name, made
  /// unique beside what is already there.
  Future<void> _deliver(String guid, _CdpTab? tab, String suggested) async {
    final dir = tab?.downloadDir;
    final from = File(p.join(_staging, guid));
    if (tab == null || dir == null) {
      logFailure(_tag, "a download has no chat to go to; left at ${from.path}");
      return;
    }
    try {
      await Directory(dir).create(recursive: true);
      final name = p.basename(suggested.trim()).isEmpty
          ? "download"
          : p.basename(suggested.trim());
      var to = p.join(dir, name);
      for (
        var n = 1;
        File(to).existsSync() || Directory(to).existsSync();
        n++
      ) {
        to = p.join(dir, numberedName(name, n));
      }
      try {
        await from.rename(to);
      } on FileSystemException {
        // The cache and the workspace may be on different filesystems.
        await from.copy(to);
        await from.delete();
      }
      tab._note(
        "A download finished: ${p.basename(to)}, saved to "
        "downloads/${p.basename(to)} in your workspace.",
      );
    } catch (e) {
      logFailure(
        _tag,
        "a download could not be moved into ${tab.chatId}'s "
        "workspace",
        e,
      );
    }
  }

  /// One entry per name, the first that exists: a browser on `PATH` as both
  /// `google-chrome` and `google-chrome-stable` is one browser.
  @override
  Future<List<FoundBrowser>> detect() async {
    final found = <String, FoundBrowser>{};
    for (final (name, path) in _candidates()) {
      if (!found.containsKey(name) && File(path).existsSync()) {
        found[name] = FoundBrowser(name, path);
      }
    }
    return [...found.values];
  }

  @override
  Future<String> verify(String picked) async {
    final exe = picked.endsWith(".app") ? macAppExecutable(picked) : picked;
    if (exe == null || !File(exe).existsSync()) {
      throw CdpException("$picked is not a program this app can run.");
    }
    final probe = p.join(browserDir, "probe-$pid");
    try {
      final started = await _launch(exe, probe, environment(), headless: true);
      await started.cdp.send("Browser.getVersion");
      await _stop(started);
      return exe;
    } finally {
      try {
        await Directory(probe).delete(recursive: true);
      } catch (_) {}
    }
  }
}

class _Running extends BrowserConnection {
  _Running(this.executable, this.process, this.cdp, {required this.windowed}) {
    if (process != null) {
      unawaited(process!.exitCode.then((code) => exitCode = code));
    }
  }

  final String executable;

  /// Null for Android's WebViews, which are this app's own.
  final Process? process;
  @override
  CdpConnection cdp;
  @override
  final bool windowed;

  /// The process's exit code, once it has gone.
  int? exitCode;
}

/// Ask the browser to quit, and kill it where it will not.
Future<void> _stop(_Running running) async {
  final process = running.process;
  if (process == null) return running.cdp.close();
  try {
    await running.cdp.send(
      "Browser.close",
      timeout: const Duration(seconds: 5),
    );
  } catch (_) {
    // Gone already, or not answering: the kill below covers both.
  }
  await running.cdp.close();
  await process.exitCode.timeout(
    const Duration(seconds: 5),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -1;
    },
  );
}

/// Quit a browser left running on [profile] by an app that quit or crashed: it
/// holds the profile's lock (`SingletonLock`), so every launch exits 21 until
/// it goes. The lock is a symlink to `<host>-<pid>` on Linux and macOS, and
/// Windows has none to read. Only a process on this very profile is touched.
Future<void> reapLostBrowser(String profile) async {
  if (Platform.isWindows) return;
  final lock = Link(p.join(profile, "SingletonLock"));
  final String held;
  try {
    held = await lock.target();
  } on FileSystemException {
    return;
  }
  final dash = held.lastIndexOf("-");
  if (dash < 0) return;
  final pid = int.tryParse(held.substring(dash + 1));
  if (pid == null || held.substring(0, dash) != Platform.localHostname) return;
  if (!(await _commandLine(pid)).contains("--user-data-dir=$profile")) return;
  logFailure(_tag, "quitting browser $pid left running on the profile");
  Process.killPid(pid);
  // A browser deletes its lock as it quits; a stale one it can take over.
  for (var i = 0; i < 50 && await _commandLine(pid) != ""; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (await _commandLine(pid) != "") {
    Process.killPid(pid, ProcessSignal.sigkill);
  }
}

/// [pid]'s command line, or empty where there is no such process.
Future<String> _commandLine(int pid) async {
  try {
    if (Platform.isLinux) {
      return (await File(
        "/proc/$pid/cmdline",
      ).readAsString()).replaceAll("\x00", " ");
    }
    final ps = await Process.run("ps", ["-p", "$pid", "-o", "command="]);
    return ps.exitCode == 0 ? (ps.stdout as String).trim() : "";
  } catch (_) {
    return "";
  }
}

/// The browser's DevTools WebSocket address from [portFile], or null while it
/// has not been written.
Future<Uri?> _devToolsUrl(File portFile) async {
  if (!portFile.existsSync()) return null;
  final lines = (await portFile.readAsString()).trim().split("\n");
  if (lines.length < 2) return null;
  return Uri.parse("ws://127.0.0.1:${lines[0].trim()}${lines[1].trim()}");
}

/// Start [exe] on [profile] with a DevTools port of its choosing, and connect.
/// The port is read from `DevToolsActivePort`, which the browser writes into
/// the profile once it listens: no port is guessed, so none can be taken.
Future<_Running> _launch(
  String exe,
  String profile,
  Map<String, String> environment, {
  bool headless = false,
  String? userAgent,
}) async {
  await Directory(profile).create(recursive: true);
  await reapLostBrowser(profile);
  final portFile = File(p.join(profile, "DevToolsActivePort"));
  if (portFile.existsSync()) await portFile.delete();
  final process = await Process.start(
    exe,
    [
      "--remote-debugging-port=0",
      "--user-data-dir=$profile",
      "--no-first-run",
      "--no-default-browser-check",
      "--window-size=1280,900",
      // Remote debugging alone sets `navigator.webdriver`, window or none, and
      // it is the first thing a bot check reads.
      "--disable-blink-features=AutomationControlled",
      if (headless) "--headless=new",
      if (userAgent != null) "--user-agent=$userAgent",
      "about:blank",
    ],
    environment: environment,
    includeParentEnvironment: false,
  );
  // Drained, or a chatty browser fills the pipe and stalls; the tail is kept
  // for saying why one would not start.
  final stderr = <String>[];
  process.stdout.drain<void>().ignore();
  process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen((line) {
        stderr.add(line);
        if (stderr.length > 20) stderr.removeAt(0);
      });
  int? exited;
  unawaited(process.exitCode.then((code) => exited = code));

  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (true) {
    final url = await _devToolsUrl(portFile);
    if (url != null) {
      try {
        return _Running(
          exe,
          process,
          await CdpConnection.connect(url),
          windowed: !headless,
        );
      } catch (error) {
        process.kill();
        throw CdpException("The browser would not take a connection: $error");
      }
    }
    if (exited != null) {
      final why = stderr.isEmpty ? "" : ": ${stderr.last}";
      logFailure(_tag, "$exe exited $exited before listening$why");
      throw CdpException(
        exited == 0
            ? "The browser handed off to a copy already running on its profile. "
                  "Quit that one and try again."
            : "The browser exited with $exited before it could be driven$why",
      );
    }
    if (DateTime.now().isAfter(deadline)) {
      process.kill();
      throw const CdpException(
        "The browser did not open a DevTools port within 30 seconds. It may "
        "not be a Chromium-family browser.",
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Where the Chromium family installs itself, by the name a user knows each
/// one under. Firefox is not here: it speaks WebDriver BiDi rather than the
/// DevTools Protocol.
List<(String, String)> _candidates() {
  if (Platform.isLinux) {
    final path = (Platform.environment["PATH"] ?? "").split(":");
    return [
      for (final (name, bin) in const [
        ("Google Chrome", "google-chrome-stable"),
        ("Google Chrome", "google-chrome"),
        ("Chromium", "chromium"),
        ("Chromium", "chromium-browser"),
        ("Brave", "brave-browser"),
        ("Brave", "brave"),
        ("Microsoft Edge", "microsoft-edge-stable"),
        ("Microsoft Edge", "microsoft-edge"),
        ("Vivaldi", "vivaldi-stable"),
        ("Vivaldi", "vivaldi"),
        ("Helium", "helium"),
      ])
        for (final dir in path)
          if (dir.isNotEmpty) (name, p.join(dir, bin)),
    ];
  }
  if (Platform.isMacOS) {
    final home = Platform.environment["HOME"];
    return [
      for (final root in [
        "/Applications",
        if (home != null) "$home/Applications",
      ])
        for (final (name, app, exe) in const [
          ("Google Chrome", "Google Chrome.app", "Google Chrome"),
          ("Chromium", "Chromium.app", "Chromium"),
          ("Brave", "Brave Browser.app", "Brave Browser"),
          ("Microsoft Edge", "Microsoft Edge.app", "Microsoft Edge"),
          ("Vivaldi", "Vivaldi.app", "Vivaldi"),
          ("Helium", "Helium.app", "Helium"),
        ])
          (name, p.join(root, app, "Contents", "MacOS", exe)),
    ];
  }
  if (Platform.isWindows) {
    final env = Platform.environment;
    return [
      for (final root in [
        env["ProgramFiles"],
        env["ProgramFiles(x86)"],
        env["LOCALAPPDATA"],
      ].nonNulls)
        for (final (name, exe) in const [
          ("Google Chrome", r"Google\Chrome\Application\chrome.exe"),
          ("Microsoft Edge", r"Microsoft\Edge\Application\msedge.exe"),
          ("Brave", r"BraveSoftware\Brave-Browser\Application\brave.exe"),
          ("Vivaldi", r"Vivaldi\Application\vivaldi.exe"),
          ("Chromium", r"Chromium\Application\chrome.exe"),
        ])
          (name, p.join(root, exe)),
    ];
  }
  return const [];
}
