import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:math";

import "package:entoli_core/model/models.dart" show ChatTitle;
import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:flutter/services.dart" show MethodChannel;
import "package:path/path.dart" as p;
import "package:entoli_core/model/formatting.dart" show numberedName;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/agent_browser.dart";

import "awake_clock.dart";
import "tab_demand.dart";
import "tab_urls.dart";
import "cdp.dart";
import "helium.dart";
import "page_script.dart";
import "webkit_connection.dart";

part "desktop_browser.dart";
part "webview_browser.dart";

const _tag = "browser";

/// The shared half of the agent's browser: one Chromium page per chat driven
/// over the DevTools Protocol. Which browser it drives — a launched
/// executable on the desktops ([DesktopBrowser]) or the app's own WebViews on
/// the phones ([WebViewBrowser]) — and how long it lives belong to those.
abstract class CdpBrowser extends AgentBrowser {
  CdpBrowser({required this.embedded});

  @override
  final EmbeddedBrowser embedded;

  @override
  bool get available => true;

  @override
  bool get inApp => webViews != null;

  @override
  bool get trustedInput => !_webKit;

  /// The app's own WebViews, made one per chat by `BrowserChannel.kt` on
  /// Android and `BrowserChannel.swift` on iOS, in place of a launched
  /// browser. Null on the desktops.
  MethodChannel? get webViews => null;

  /// iOS's WKWebViews, which serve no protocol: [WebKitConnection] stands in.
  bool get _webKit => false;

  bool get _usesWebViews => webViews != null;

  final _isRunning = ValueNotifier(false);

  @override
  ValueListenable<bool> get running => _isRunning;

  final _openTabs = ValueNotifier(const <String>{});

  @override
  ValueListenable<Set<String>> get openTabs => _openTabs;

  void _tabsChanged() {
    final next = {
      for (final entry in _tabs.entries)
        if (entry.value._shown.value != null) entry.key,
    };
    final current = _openTabs.value;
    if (next.length == current.length && next.containsAll(current)) return;
    _openTabs.value = next;
  }

  BrowserConnection? _running;
  Future<BrowserConnection>? _starting;
  final _tabs = <String, _CdpTab>{};

  /// A hidden browser shown for the user, until it quits.
  bool _shown = false;

  @override
  BrowserTab tab(String chatId) =>
      _tabs.putIfAbsent(chatId, () => _CdpTab(this, chatId));

  /// The running browser, launched or connected if none is.
  Future<BrowserConnection> _ensure(String chatId);

  /// The agent or the user is using [chatId]'s tab.
  void _touch(String chatId);

  /// A [BrowserTab] operation started or finished on [chatId]'s tab.
  void _callStarted(String chatId) {}

  void _callEnded(String chatId) {}

  /// The user opened or closed the browser card's view of [chatId]'s tab.
  void _viewerStarted(String chatId) {}

  void _viewerEnded(String chatId) {}

  /// The page closed under the driver: a target destroyed, not the driver's
  /// own quit.
  void _tabClosed(String chatId) {}

  /// [chatId]'s tab moved to [url].
  void _urlChanged(String chatId, String url) {}

  /// The last address remembered for [chatId], for a tab about to be opened.
  String? _savedUrl(String chatId) => null;

  /// Bring the browser up with a window on [tab].
  Future<void> _show(_CdpTab tab);

  /// Quit whatever runs under: the launched process, or the WebViews.
  Future<void> _stopRunning(BrowserConnection running) => running.cdp.close();

  /// What follows the connection ending: the WebView channel closing.
  Future<void> _afterQuit() async {}

  @override
  Future<void> close({String why = "The user quit the browser."}) async {
    _ended();
    await _quit(why);
  }

  /// The browser is gone rather than restarting: the window it was shown in,
  /// what a sign-in typed, and a hide nobody gave back go with it.
  void _ended() {
    _shown = false;
    for (final tab in _tabs.values) {
      tab._secrets.clear();
      tab._signedIn.clear();
      // Not `unhide`: nobody gave it back, and the quit is the note.
      tab._hold.value = null;
    }
  }

  /// Every tab's page goes; each tab that had one hears [why], but [quietly],
  /// whose own call is the restart.
  Future<void> _quit(String why, {_CdpTab? quietly}) async {
    final running = _running;
    _running = null;
    _isRunning.value = false;
    for (final tab in _tabs.values) {
      tab._lose(identical(tab, quietly) ? null : why);
    }
    if (running != null) await _stopRunning(running);
    await _afterQuit();
  }
}

/// One browser under [CdpBrowser]: a launched process or the app's WebViews,
/// with the connection the protocol runs over.
abstract class BrowserConnection {
  CdpConnection get cdp;

  bool get windowed;
}

/// What [_CdpTab.snapshot] reads back from the page script.
class _Snapshot {
  _Snapshot(Map<String, dynamic> json)
    : title = json["title"] as String? ?? "",
      url = json["url"] as String? ?? "",
      scrollY = (json["scrollY"] as num?)?.toInt() ?? 0,
      height = (json["height"] as num?)?.toInt() ?? 0,
      width = (json["width"] as num?)?.toDouble() ?? 0,
      view = (json["view"] as num?)?.toDouble() ?? 0,
      elements = (json["elements"] as List? ?? const []).cast<String>(),
      text = json["text"] as String? ?? "",
      frames = (json["frames"] as List? ?? const []).cast<String>();

  final String title;
  final String url;
  final int scrollY;
  final int height;
  final double width;
  final double view;
  final List<String> elements;
  final String text;
  final List<String> frames;
}

/// How much of a page one answer carries: a viewport's worth is what the model
/// reads after every action, the whole page a chunk at a time.
const _viewElements = 150;
const _viewText = 6000;
const _pageElements = 400;
const pageTextChunk = 15000;

/// How long a script the agent runs in the page may take: Chrome stops it at
/// this; WebKit cannot stop one, so `WebKitConnection` waits this long. The
/// reply waits the connection's `scriptReplyGrace` longer, so Chrome's stop
/// arrives as this timeout, not the transport's.
const _scriptTimeout = Duration(seconds: 30);

final _scriptTimedOut =
    "The script did not finish within ${_scriptTimeout.inSeconds} seconds.";

/// What the agent hears where the script could not be stopped and left its
/// page unable to answer: iOS's WebKit drops the page rather than wedge it.
final _scriptDroppedPage =
    "$_scriptTimedOut The page stopped answering, so it was closed; the next "
    "browser call opens it again.";

const _scriptNavigated =
    "The page navigated while the script ran; its result was lost.";

/// A tab's page, attached: the connection it runs over, its target and its
/// session.
typedef _Attached = ({CdpConnection cdp, String target, String session});

class _CdpTab implements BrowserTab {
  _CdpTab(this._browser, this.chatId) {
    _shown.addListener(_browser._tabsChanged);
  }

  final CdpBrowser _browser;
  final String chatId;

  ({String target, String session})? _page;
  var _pointer = (x: 0.0, y: 0.0);
  final _random = Random();

  /// The agent's last click, in viewport coordinates, until a navigation or
  /// scroll moves the page out from under it.
  ({double x, double y})? _lastClick;

  final _shown = ValueNotifier<BrowserPage?>(null);
  var _opened = 0;

  /// The last address this tab had a page on, kept when the page goes so the
  /// driver can reopen it.
  String? _lastUrl;

  String? get lastUrl => _lastUrl;

  void _rememberUrl(String url) {
    if (!restorableUrl(url)) return;
    _lastUrl = url;
    _browser._urlChanged(chatId, url);
  }

  @override
  ValueListenable<BrowserPage?> get page => _shown;

  @override
  bool get trustedInput => _browser.trustedInput;

  /// Runs [body] with this tab counted as busy for its whole duration.
  Future<T> _using<T>(Future<T> Function() body) async {
    _browser._callStarted(chatId);
    try {
      return await body();
    } finally {
      _browser._callEnded(chatId);
    }
  }

  /// Closes an idle page, remembering where it was for the next call.
  Future<void> _reapIdle(Duration idle) async {
    final page = _page;
    final cdp = _browser._running?.cdp;
    final had = _shown.value != null;
    _forget();
    if (had) {
      _note("The browser tab was closed after ${idle.inMinutes} idle minutes.");
    }
    if (page != null && cdp != null && !cdp.isClosed) {
      try {
        await cdp.send("Target.closeTarget", params: {"targetId": page.target});
      } catch (_) {
        // Already gone: the page is forgotten either way.
      }
    }
  }

  StreamSubscription<CdpEvent>? _sub;

  void _forget() {
    _page = null;
    _world = null;
    _sub?.cancel();
    _sub = null;
    _shown.value = null;
  }

  /// The browser quit under this tab: what waited on its page ends, and the
  /// agent hears [why] where it had a page to lose.
  void _lose(String? why) {
    final had = _page != null;
    // Forgotten first, so the upload's cancel sends nothing to a closing tab.
    _forget();
    if (had && why != null) {
      _note(
        "$why Your tab and its page are gone; the next browser call "
        "opens it again.",
      );
    }
    _endRequest(
      const CredentialsDeclined(
        "The browser was quit before the sign-in was filled in.",
      ),
    );
    cancelUpload(why: "The browser was quit before files were chosen.");
  }

  /// The page script's world in the current document, made once per
  /// document: each one made lives until the page navigates.
  int? _world;

  final _notes = <String>[];

  /// The user clicked or typed in the page: one note however much they
  /// did, and never what they typed, which may be private.
  bool _handled = false;

  /// Scrubbed as it is written: an address can carry what a sign-in typed,
  /// and the values are dropped at the quit that may itself be noted.
  void _note(String note) => _notes.add(_scrub(note));

  @override
  List<String> takeNotes() {
    final notes = [
      ..._notes,
      if (_handled) "The user clicked or typed in the page themselves.",
    ];
    _notes.clear();
    _handled = false;
    return notes;
  }

  Future<_Attached> _attach({bool restore = true}) async {
    final running = await _browser._ensure(chatId);
    final cdp = running.cdp;
    var page = _page;
    if (page == null) {
      final target = await _createTarget(cdp);
      page = await _attachTarget(
        cdp,
        target,
        windowed: running.windowed,
        opened: ++_opened,
        url: "about:blank",
        title: "",
        navigateTo: restore ? (_lastUrl ?? _browser._savedUrl(chatId)) : null,
      );
    }
    // In front, or Chrome throttles it and a screenshot of it never comes.
    if (!_browser._usesWebViews) {
      await cdp.send(
        "Target.activateTarget",
        params: {"targetId": page.target},
      );
    }
    return (cdp: cdp, target: page.target, session: page.session);
  }

  Future<String> _createTarget(CdpConnection cdp) async {
    if (_browser._usesWebViews) return _webView(cdp);
    return (await cdp.send(
          "Target.createTarget",
          params: {"url": "about:blank"},
        ))["targetId"]
        as String;
  }

  /// Attaches to [target], sets up its events and, where [navigateTo] names a
  /// page, moves it there and waits until there is something to read.
  Future<({String target, String session})> _attachTarget(
    CdpConnection cdp,
    String target, {
    required bool windowed,
    required int opened,
    required String url,
    required String title,
    String? navigateTo,
    bool failOnNavigation = false,
  }) async {
    final attached = await cdp.send(
      "Target.attachToTarget",
      params: {"targetId": target, "flatten": true},
    );
    final session = attached["sessionId"] as String;
    await cdp.send("Page.enable", sessionId: session);
    // A passkey request opens Chrome's own dialog, which a hidden browser
    // cannot draw, so the protocol's virtual authenticators stand in. A
    // windowed browser keeps the real dialog; WebView has no WebAuthn.
    if (!windowed) {
      try {
        await cdp.send(
          "WebAuthn.enable",
          params: {"enableUI": false},
          sessionId: session,
        );
      } catch (e) {
        logFailure(_tag, "passkeys could not be kept off a hidden tab", e);
      }
    }
    final page = (target: target, session: session);
    _page = page;
    _world = null;
    _shown.value = BrowserPage(url: url, title: title, opened: opened);
    // The user closing the tab is the tab gone; the next call opens another.
    // A navigation moves the chip's address as it happens, rather than only
    // when the agent next reads the page.
    await _sub?.cancel();
    final sub = cdp.events
        .where((e) => e.sessionId == session || e.sessionId == null)
        .listen(null);
    _sub = sub;
    sub.onData((e) {
      if ((e.method == "Target.detachedFromTarget" &&
              e.params["sessionId"] == session) ||
          (e.method == "Target.targetDestroyed" &&
              e.params["targetId"] == target)) {
        if (_page?.session == session) {
          _forget();
          _browser._tabClosed(chatId);
        }
        sub.cancel();
      } else if (e.method == "Page.frameNavigated" &&
          _page?.session == session) {
        final frame = e.params["frame"] as Map? ?? const {};
        if (frame["parentId"] == null) {
          _world = null;
          final url = "${frame["url"]}";
          _rememberUrl(url);
          _shown.value = _shown.value?.copyWith(url: url);
        }
      }
    });
    if (navigateTo != null && navigateTo != "about:blank") {
      try {
        final result = await cdp.send(
          "Page.navigate",
          params: {"url": pageAddress(navigateTo)},
          sessionId: session,
        );
        final error = result["errorText"] as String?;
        if (error != null && error.isNotEmpty) {
          throw CdpException("The page did not load: $error");
        }
        await _waitReady(cdp, session);
      } catch (e) {
        if (failOnNavigation) rethrow;
        logFailure(_tag, "a remembered page could not be reopened", e);
        // The tab is still usable; leave it on the blank page.
      }
    }
    return page;
  }

  /// Waits until a reopened page has a document, rather than describing one
  /// half-way through navigating.
  static Future<void> _waitReady(CdpConnection cdp, String session) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 10)) {
      try {
        final value = await cdp.send(
          "Runtime.evaluate",
          params: {"expression": "document.readyState", "returnByValue": true},
          sessionId: session,
        );
        final state = (value["result"] as Map?)?["value"];
        if (state == "interactive" || state == "complete") return;
      } catch (_) {
        // The document is still being replaced.
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Reattaches after the connection dropped while the browser stayed up: the
  /// target is normally still there, and a new one is opened at the remembered
  /// address where it is not.
  Future<void> _reattach(CdpConnection cdp, {required bool windowed}) async {
    final old = _page;
    if (old != null) {
      try {
        await _attachTarget(
          cdp,
          old.target,
          windowed: windowed,
          opened: ++_opened,
          url: _shown.value?.url ?? _lastUrl ?? "about:blank",
          title: _shown.value?.title ?? "",
        );
        return;
      } catch (_) {
        // The target went with the connection; open another below.
      }
    }
    await _openAt(cdp, windowed: windowed);
  }

  /// Opens this tab's last page in [cdp], returning the address it was.
  Future<String?> _openAt(CdpConnection cdp, {required bool windowed}) async {
    final restore = _lastUrl ?? _browser._savedUrl(chatId);
    final target = await _createTarget(cdp);
    await _attachTarget(
      cdp,
      target,
      windowed: windowed,
      opened: ++_opened,
      url: "about:blank",
      title: "",
      navigateTo: restore,
      failOnNavigation: restore != null,
    );
    return restore;
  }

  /// Reopens this tab in a new process after the old browser died.
  Future<void> _restoreAcrossProcess(
    CdpConnection cdp, {
    required bool windowed,
  }) async {
    final restore = await _openAt(cdp, windowed: windowed);
    if (restore != null) {
      _note("The browser restarted and reopened $restore.");
    }
  }

  /// This chat's WebView, which the protocol cannot create: the app makes it
  /// on a first address naming the chat, and it is found by that.
  Future<String> _webView(CdpConnection cdp) async {
    await _browser.webViews!.invokeMethod<void>("open", {"chat": chatId});
    for (var attempt = 0; attempt < 40; attempt++) {
      final targets = await cdp.send("Target.getTargets");
      for (final info
          in (targets["targetInfos"] as List? ?? const []).cast<Map>()) {
        if (info["url"] == "about:blank?entoli=$chatId") {
          return info["targetId"] as String;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw const CdpException("The browser's page did not open.");
  }

  Future<dynamic> _eval(String expression) async {
    for (var attempt = 0; ; attempt++) {
      final page = await _attach();
      final reused = _world != null;
      try {
        final world = _world ??=
            (await page.cdp.send(
                  "Page.createIsolatedWorld",
                  params: {"frameId": page.target, "worldName": "entoli"},
                  sessionId: page.session,
                ))["executionContextId"]
                as int;
        final result = await page.cdp.send(
          "Runtime.evaluate",
          params: {
            // The script defines itself once per world.
            "expression": "$pageScript\n$expression",
            "contextId": world,
            "returnByValue": true,
            "awaitPromise": true,
          },
          sessionId: page.session,
        );
        final thrown = result["exceptionDetails"] as Map?;
        if (thrown != null) {
          throw _ScriptError(_thrownMessage(thrown));
        }
        return _valueOf(result);
      } on CdpException {
        // A navigation took the frame or its world mid-call; the next
        // document answers once it is there. A kept world that is gone is
        // just made again.
        _world = null;
        if (attempt >= 3) rethrow;
        if (!reused) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    }
  }

  /// The error a `Runtime.evaluate` replied with.
  static String _thrownMessage(Map thrown) =>
      "${(thrown["exception"] as Map?)?["description"] ?? thrown["text"]}";

  /// The value a `Runtime.evaluate` replied with, the unserializable numbers
  /// it names instead of a value included.
  static Object? _valueOf(Map<String, dynamic> result) {
    final value = result["result"] as Map?;
    return value?["unserializableValue"] ?? value?["value"];
  }

  Future<_Snapshot> _snapshot({required bool all}) async => _Snapshot(
    jsonDecode(await _eval("window.__entoli.snapshot($all)") as String)
        as Map<String, dynamic>,
  );

  /// Runs the agent's [script] in the page's own world, where its frameworks
  /// and globals live, rather than the page script's isolated one. Unlike
  /// [_eval] it is not retried: a script can have side effects, and a
  /// navigation that takes its result away must not run it twice.
  Future<Object?> _evaluateInPage(_Attached page, String script) async {
    final watch = Stopwatch()..start();
    final Map<String, dynamic> result;
    try {
      result = await page.cdp.send(
        "Runtime.evaluate",
        params: {
          "expression": pageEvaluation(script),
          "returnByValue": true,
          "awaitPromise": true,
          "timeout": _scriptTimeout.inMilliseconds,
        },
        sessionId: page.session,
        timeout: _scriptTimeout + page.cdp.scriptReplyGrace,
      );
    } on CdpException catch (e) {
      // A script Chrome terminated comes back as the protocol's own "Internal
      // error"; the time it took is what tells it from any other failure. A
      // transport that gave up waiting throws CdpTimeout.
      final timedOut =
          e is CdpTimeout ||
          (e.message == "Internal error" &&
              watch.elapsed >= _scriptTimeout - const Duration(seconds: 1));
      if (timedOut) {
        // WebKit cannot stop a script that never yields: where the page no
        // longer answers, it is dropped and its tab reopens on the next call.
        if (!await page.cdp.answers(page.session)) {
          throw CdpException(_scriptDroppedPage);
        }
        throw CdpException(_scriptTimedOut);
      }
      if (e.message.contains("context") ||
          e.message.contains("navigat") ||
          e.message.contains("detached")) {
        throw const _Navigated();
      }
      rethrow;
    }
    final thrown = result["exceptionDetails"] as Map?;
    if (thrown != null) {
      final message = _thrownMessage(thrown);
      if (message.contains("Execution was terminated") ||
          message.contains("Execution timed out")) {
        throw CdpException(_scriptTimedOut);
      }
      throw CdpException("The script failed: $message");
    }
    return _valueOf(result);
  }

  /// [value] as the agent reads a script's result: a string as it is, another
  /// JSON-serializable value pretty-printed.
  static String _showValue(Object? value) {
    if (value == null) return "(no value)";
    if (value is String) return value.isEmpty ? "(empty string)" : value;
    try {
      return const JsonEncoder.withIndent("  ").convert(value);
    } catch (_) {
      return "$value";
    }
  }

  /// Run [action], then wait for whatever it started: a navigation to load,
  /// or just the page to settle.
  Future<void> _act(
    Future<void> Function() action, {
    _Attached? attached,
  }) async {
    final page = attached ?? await _attach();
    final started = Completer<void>();
    final loaded = Completer<void>();
    final sub = page.cdp.events
        .where((e) => e.sessionId == page.session)
        .listen((e) {
          if (e.method == "Page.frameStartedLoading" &&
              e.params["frameId"] == page.target &&
              !started.isCompleted) {
            started.complete();
          } else if (e.method == "Page.loadEventFired" && !loaded.isCompleted) {
            loaded.complete();
          }
        });
    try {
      await action();
      await Future.any([
        started.future,
        Future<void>.delayed(const Duration(milliseconds: 700)),
      ]);
      if (started.isCompleted) {
        await loaded.future.timeout(
          const Duration(seconds: 20),
          onTimeout: () {},
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    } finally {
      await sub.cancel();
    }
  }

  /// Glide to ([x], [y]) in a few uneven steps, as a hand would, rather than
  /// arriving from nowhere.
  Future<void> _moveTo(double x, double y) async {
    final page = await _attach();
    final from = _pointer;
    final steps = 6 + _random.nextInt(6);
    final bend = (_random.nextDouble() - 0.5) * 60;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final eased = t * t * (3 - 2 * t);
      final arc = sin(pi * t) * bend;
      await page.cdp.send(
        "Input.dispatchMouseEvent",
        params: {
          "type": "mouseMoved",
          "x": from.x + (x - from.x) * eased + arc,
          "y": from.y + (y - from.y) * eased - arc,
        },
        sessionId: page.session,
      );
      await Future<void>.delayed(
        Duration(milliseconds: 8 + _random.nextInt(18)),
      );
    }
    _pointer = (x: x, y: y);
  }

  Future<void> _button(String type, double x, double y) async {
    final page = await _attach();
    await page.cdp.send(
      "Input.dispatchMouseEvent",
      params: {
        "type": type,
        "x": x,
        "y": y,
        "button": "left",
        "buttons": type == "mousePressed" ? 1 : 0,
        "clickCount": 1,
      },
      sessionId: page.session,
    );
  }

  Future<void> _clickAt(double x, double y) async {
    _lastClick = (x: x, y: y);
    await _moveTo(x, y);
    await _button("mousePressed", x, y);
    await Future<void>.delayed(
      Duration(milliseconds: 40 + _random.nextInt(80)),
    );
    await _button("mouseReleased", x, y);
  }

  Future<Map<String, dynamic>> _rect(int ref) async {
    final json = await _eval("window.__entoli.rect($ref)");
    if (json == null) {
      throw CdpException(
        "There is no element [$ref] on this page any more. "
        "Read the page again for the current numbers.",
      );
    }
    return jsonDecode(json as String) as Map<String, dynamic>;
  }

  /// Click [ref] off its exact centre, the way a pointer lands.
  Future<void> _clickRef(int ref) async {
    final rect = await _rect(ref);
    double near(String start, String size) =>
        (rect[start] as num) +
        (rect[size] as num) * (0.4 + _random.nextDouble() * 0.2);
    await _clickAt(near("left", "width"), near("top", "height"));
  }

  @override
  Future<String> goto(String url) => _using(() async {
    final target = pageAddress(url);
    final page = await _attach(restore: false);
    _lastClick = null;
    String? error;
    await _act(() async {
      final result = await page.cdp.send(
        "Page.navigate",
        params: {"url": target},
        sessionId: page.session,
      );
      error = result["errorText"] as String?;
    });
    if (error != null && error!.isNotEmpty) {
      throw CdpException("The page did not load: $error");
    }
    return _describeView();
  });

  @override
  Future<String> back() => _using(() async {
    final page = await _attach();
    _lastClick = null;
    String? to;
    await _act(() async => to = await _go(page.cdp, page.session, -1));
    if (to == null) {
      return "There is no earlier page in this tab.\n\n${await _describeView()}";
    }
    return _describeView();
  });

  /// Move [by] entries through the tab's history; the address moved to, or
  /// null where there is none that far.
  static Future<String?> _go(CdpConnection cdp, String session, int by) async {
    final history = await cdp.send(
      "Page.getNavigationHistory",
      sessionId: session,
    );
    final to = (history["currentIndex"] as int) + by;
    final entries = history["entries"] as List;
    if (to < 0 || to >= entries.length) return null;
    final entry = entries[to] as Map;
    await cdp.send(
      "Page.navigateToHistoryEntry",
      params: {"entryId": entry["id"]},
      sessionId: session,
    );
    return "${entry["url"]}";
  }

  @override
  Future<String> click({int? ref, double? x, double? y}) => _using(() async {
    if (ref != null) {
      await _act(() => _clickRef(ref));
    } else if (x != null && y != null) {
      await _act(() => _clickAt(x, y));
    } else {
      throw const CdpException("Give the element's number, or x and y.");
    }
    return _describeView();
  });

  @override
  Future<String> drag(({double x, double y}) from, ({double x, double y}) to) =>
      _using(() async {
        await _act(() async {
          await _moveTo(from.x, from.y);
          await _button("mousePressed", from.x, from.y);
          final page = await _attach();
          final steps = 15 + _random.nextInt(10);
          for (var i = 1; i <= steps; i++) {
            final t = i / steps;
            // Quick to start, slow to settle, with a tremble.
            final eased = 1 - pow(1 - t, 3).toDouble();
            final x = from.x + (to.x - from.x) * eased;
            final y =
                from.y +
                (to.y - from.y) * eased +
                (_random.nextDouble() - 0.5) * 2;
            await page.cdp.send(
              "Input.dispatchMouseEvent",
              params: {
                "type": "mouseMoved",
                "x": x,
                "y": y,
                "button": "left",
                "buttons": 1,
              },
              sessionId: page.session,
            );
            await Future<void>.delayed(
              Duration(milliseconds: 12 + _random.nextInt(25)),
            );
          }
          await _button("mouseReleased", to.x, to.y);
          _pointer = to;
        });
        return _describeView();
      });

  @override
  Future<String> type(int? ref, String text, {bool submit = false}) =>
      _using(() async {
        if (ref != null) {
          await _fill(ref, text, submit: submit);
        } else {
          await _typeAtFocus(text);
          if (submit) {
            final page = await _attach();
            await _act(() => _stroke(page.cdp, page.session, "Enter"));
          }
        }
        return _describeView();
      });

  /// [text] key by key at whatever has focus: an editor that draws its text
  /// (Google Docs, Slides) reads keys from a hidden field, where an inserted
  /// string would not reach it. A newline is Enter.
  Future<void> _typeAtFocus(String text) async {
    final page = await _attach();
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      await _stroke(page.cdp, page.session, char == "\n" ? "Enter" : char);
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  /// Press and release [name], a key [domKey] knows. Held Control or Meta
  /// makes a letter a shortcut: no text goes in, and an editing one names
  /// its command, which a synthesized key does not run on its own.
  static Future<void> _stroke(
    CdpConnection cdp,
    String session,
    String name, {
    Set<String> modifiers = const {},
  }) async {
    final found =
        domKey(name) ??
        (throw CdpException(
          "\"$name\" is not a key this can press. Use a "
          "DOM key name (Enter, Tab, Escape, ArrowDown, F5) or one character.",
        ));
    final shortcut =
        modifiers.contains("Control") || modifiers.contains("Meta");
    final command = shortcut
        ? editingCommand(found.key, shift: modifiers.contains("Shift"))
        : null;
    final text = shortcut || modifiers.contains("Alt") ? null : found.text;
    for (final down in [true, false]) {
      await _sendKey(
        cdp,
        session,
        BrowserKey(
          down: down,
          key: found.key,
          code: found.code,
          keyCode: found.keyCode,
          text: text,
          modifiers: domModifiers(modifiers),
          commands: [?command],
        ),
      );
    }
  }

  static Future<void> _sendKey(
    CdpConnection cdp,
    String session,
    BrowserKey event,
  ) => cdp.send(
    "Input.dispatchKeyEvent",
    params: {
      // `keyDown` with text inserts it; `rawKeyDown` is a press that
      // inserts nothing, which a shortcut or an arrow is.
      "type": event.down
          ? (event.text == null ? "rawKeyDown" : "keyDown")
          : "keyUp",
      "key": event.key,
      "code": event.code,
      "windowsVirtualKeyCode": event.keyCode,
      "modifiers": event.modifiers,
      if (event.down && event.text != null) ...{
        "text": event.text,
        "unmodifiedText": event.text,
      },
      if (event.down && event.commands.isNotEmpty) "commands": event.commands,
    },
    sessionId: session,
  );

  @override
  Future<String> press(String key, {Set<String> modifiers = const {}}) =>
      _using(() async {
        final page = await _attach();
        await _act(
          () => _stroke(page.cdp, page.session, key, modifiers: modifiers),
        );
        return _describeView();
      });

  Future<void> _fill(int ref, String text, {bool submit = false}) async {
    final chosen = await _eval(
      "window.__entoli.choose($ref, ${jsonEncode(text)})",
    );
    if (chosen == "none") {
      throw CdpException("[$ref] has no option matching \"$text\".");
    }
    if (chosen == null) {
      await _clickRef(ref);
      await _eval("window.__entoli.selectContents($ref)");
      final page = await _attach();
      if (text.isEmpty) {
        await _stroke(page.cdp, page.session, "Backspace");
      } else {
        await page.cdp.send(
          "Input.insertText",
          params: {"text": text},
          sessionId: page.session,
        );
      }
    }
    if (submit) {
      final page = await _attach();
      await _act(() => _stroke(page.cdp, page.session, "Enter"));
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  final _hold = ValueNotifier<BrowserHold?>(null);
  final _request = ValueNotifier<CredentialRequest?>(null);
  Completer<String>? _waiting;

  /// A sign-in being typed in: no screenshot until it is through, so no
  /// picture of it half-typed reaches the agent.
  bool _filling = false;

  /// What the user signed in with, until the browser quits: every text the
  /// agent is answered with has it scrubbed, raw and URL-encoded. Short values
  /// are not held, since a two-letter one would blank out half the page.
  final _secrets = <String>{};

  /// The sites a sign-in was filled in on, until the browser quits: text is
  /// scrubbed of what was typed, but a picture cannot be, so none is taken
  /// there.
  final _signedIn = <String>{};

  String _scrub(String text) {
    for (final secret in _secrets) {
      for (final form in {
        secret,
        Uri.encodeQueryComponent(secret),
        Uri.encodeComponent(secret),
      }) {
        text = text.replaceAll(form, "(hidden)");
      }
    }
    return text;
  }

  /// While a sign-in is being typed in, nothing else reads the page: a
  /// screenshot would show it and a script could return it.
  void _refuseWhileFilling(String what) {
    if (_filling) {
      throw CdpException(
        "A sign-in is being typed in; $what until it is through.",
      );
    }
  }

  /// Refuses to take a [what] — a screenshot or a script — on an origin the
  /// user signed in on through the panel: it could show what they typed in a
  /// form [_scrub] cannot know.
  void _refuseSignedIn(String origin, String what) {
    if (!_signedIn.contains(origin)) return;
    throw CdpException(
      "No $what on $origin: the user signed in there, and the page may "
      "show what they typed. Read it with browser_page_text instead.",
    );
  }

  @override
  ValueListenable<BrowserHold?> get hold => _hold;

  /// The agent's own hide is its call, so it is not noted back to it; the
  /// giving back always is the user's.
  @override
  void hide(BrowserHold hold) {
    if (_hold.value != null) return;
    _hold.value = hold;
    if (!hold.byAgent) _note("The user hid the browser from you.");
  }

  @override
  void unhide() {
    if (_hold.value == null) return;
    _hold.value = null;
    _note("The user gave the browser back to you.");
  }

  @override
  ValueListenable<CredentialRequest?> get credentialRequest => _request;

  @override
  Future<String> requestCredentials(CredentialRequest request) => _using(
    () async {
      _waiting?.completeError(
        const CredentialsDeclined("A newer sign-in request replaced this one."),
      );
      final waiting = Completer<String>();
      _waiting = waiting;
      _request.value = request;
      return waiting.future;
    },
  );

  @override
  Future<void> submitCredentials(List<String> values) => _using(() async {
    final request = _request.value;
    final waiting = _waiting;
    if (request == null || waiting == null) return;
    _request.value = null;
    _waiting = null;
    _filling = true;
    _secrets.addAll(values.map((v) => v.trim()).where((v) => v.length >= 4));
    try {
      _signedIn.add(await _eval("location.origin") as String);
      for (var i = 0; i < request.fields.length; i++) {
        final field = request.fields[i];
        // Marked before it is typed in, so no description of the page ever
        // carries it.
        await _eval("window.__entoli.markSecret(${field.ref})");
        try {
          await _fill(field.ref, i < values.length ? values[i] : "");
        } catch (_) {
          // What failed may name what was typed; the agent hears which
          // field, and nothing of it.
          throw CdpException(
            "The \"${field.label}\" field [${field.ref}] could "
            "not be filled in: it may have gone from the page.",
          );
        }
      }
      for (final click in request.submit) {
        await _act(() async {
          if (click.ref != null) {
            await _clickRef(click.ref!);
          } else if (click.x != null && click.y != null) {
            await _clickAt(click.x!, click.y!);
          }
        });
      }
      _filling = false;
      waiting.complete(
        "The user filled in the sign-in and it was submitted; "
        "what they typed is not shown to you.\n\n${await _describeView()}",
      );
    } catch (e) {
      _filling = false;
      if (!waiting.isCompleted) waiting.completeError(e);
    }
  });

  @override
  void declineCredentials() => _endRequest(
    const CredentialsDeclined("The user declined to sign in here."),
  );

  @override
  void cancelCredentials() =>
      _endRequest(const CredentialsDeclined("The turn was stopped."));

  void _endRequest(CredentialsDeclined why) {
    final waiting = _waiting;
    _request.value = null;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.completeError(why);
  }

  final _upload = ValueNotifier<UploadRequest?>(null);
  Completer<String>? _uploadWaiting;

  /// The file field the waiting chooser belongs to, by the protocol's id for
  /// it, which outlives the chooser's interception.
  int? _chooser;

  @override
  ValueListenable<UploadRequest?> get uploadRequest => _upload;

  /// Click [ref] with the page's file choosers caught, and answer with the
  /// one the click opened: no dialog is drawn, so nothing waits on a person
  /// at a window the browser may not have.
  Future<({int node, bool multiple, String target, String url})> _openChooser(
    int ref,
  ) async {
    final page = await _attach();
    final target = await describeTarget(ref: ref);
    final opened = Completer<Map<String, dynamic>>();
    final sub = page.cdp.events
        .where(
          (e) =>
              e.sessionId == page.session &&
              e.method == "Page.fileChooserOpened",
        )
        .listen((e) {
          if (!opened.isCompleted) opened.complete(e.params);
        });
    await page.cdp.send(
      "Page.setInterceptFileChooserDialog",
      params: {"enabled": true},
      sessionId: page.session,
    );
    try {
      await _clickRef(ref);
      final chooser = await opened.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => throw CdpException(
          "Clicking [$ref] opened no file chooser. Give the number of the "
          "upload button or the file field itself.",
        ),
      );
      final node = chooser["backendNodeId"];
      if (node is! int) {
        throw const CdpException("The file chooser names no field to fill.");
      }
      return (
        node: node,
        multiple: chooser["mode"] == "selectMultiple",
        target: target,
        url: (await _eval("location.href") as String?) ?? "",
      );
    } finally {
      await sub.cancel();
      try {
        await page.cdp.send(
          "Page.setInterceptFileChooserDialog",
          params: {"enabled": false},
          sessionId: page.session,
        );
      } catch (_) {
        // The tab went with the click; there is nothing to switch off.
      }
    }
  }

  Future<void> _fillChooser(int node, List<String> paths) async {
    final page = await _attach();
    await page.cdp.send(
      "DOM.setFileInputFiles",
      params: {"files": paths, "backendNodeId": node},
      sessionId: page.session,
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  static String _named(List<String> paths) =>
      paths.map((path) => p.basename(path)).join(", ");

  @override
  Future<String> upload(int ref, List<String> paths) => _using(() async {
    final chooser = await _openChooser(ref);
    if (!chooser.multiple && paths.length > 1) {
      await _cancelChooser(chooser.node);
      throw CdpException("[$ref] takes one file; ${paths.length} were given.");
    }
    await _fillChooser(chooser.node, paths);
    return "Uploaded ${_named(paths)} into ${chooser.target}.\n\n"
        "${await _describeView()}";
  });

  @override
  Future<String> requestUpload(int ref) => _using(() async {
    final chooser = await _openChooser(ref);
    cancelUpload(why: "A newer upload replaced this one.");
    final waiting = Completer<String>();
    _uploadWaiting = waiting;
    _chooser = chooser.node;
    _upload.value = UploadRequest(
      target: chooser.target,
      url: chooser.url,
      multiple: chooser.multiple,
    );
    return waiting.future;
  });

  @override
  Future<void> submitUpload(List<String> paths) => _using(() async {
    final waiting = _uploadWaiting;
    final node = _chooser;
    if (waiting == null || node == null || paths.isEmpty) return;
    _upload.value = null;
    _uploadWaiting = null;
    _chooser = null;
    try {
      await _fillChooser(node, paths);
      waiting.complete(
        "The user chose ${paths.length} file(s) and they were "
        "given to the page: ${_named(paths)}.\n\n${await _describeView()}",
      );
    } catch (e) {
      if (!waiting.isCompleted) waiting.completeError(e);
    }
  });

  @override
  void cancelUpload({String why = "The user cancelled the upload."}) {
    final waiting = _uploadWaiting;
    final node = _chooser;
    if (waiting == null) return;
    _upload.value = null;
    _uploadWaiting = null;
    _chooser = null;
    if (node != null) unawaited(_cancelChooser(node));
    if (!waiting.isCompleted) waiting.completeError(UploadCancelled(why));
  }

  /// What dismissing the dialog would have told the page: a `cancel` on the
  /// field, which a page waiting on its chooser listens for.
  Future<void> _cancelChooser(int node) async {
    final live = _live;
    if (live == null) return;
    try {
      final resolved = await live.cdp.send(
        "DOM.resolveNode",
        params: {"backendNodeId": node},
        sessionId: live.session,
      );
      final object = (resolved["object"] as Map?)?["objectId"];
      if (object == null) return;
      await live.cdp.send(
        "Runtime.callFunctionOn",
        params: {
          "objectId": object,
          "functionDeclaration":
              "function() { this.dispatchEvent(new Event('cancel', {bubbles: true})); }",
        },
        sessionId: live.session,
      );
    } catch (e) {
      logFailure(_tag, "a file chooser could not be cancelled", e);
    }
  }

  @override
  Future<String> scroll({bool up = false, int? ref, double? x, double? y}) =>
      _using(() async {
        final before = await _snapshot(all: false);
        final page = await _attach();
        _lastClick = null;
        // A wheel scrolls the innermost scroller under it, frames included, so
        // where it turns is what picks the target.
        var at = (x: x ?? before.width / 2, y: y ?? before.view / 2);
        var screen = before.view;
        // Bringing a ref into view may move the page before the wheel does.
        var from = before.scrollY;
        if (ref != null) {
          final rect = await _rect(ref);
          final left = rect["left"] as num, top = rect["top"] as num;
          final width = rect["width"] as num, height = rect["height"] as num;
          // An element taller than the viewport is centred on it, its middle on
          // screen; clamped anyway, since a wheel off screen lands on nothing.
          at = (
            x: (left + width / 2).clamp(0, before.width - 1).toDouble(),
            y: (top + height / 2).clamp(0, before.view - 1).toDouble(),
          );
          screen = min(height.toDouble(), screen);
          from = (rect["scrollY"] as num).round();
        }
        await _moveTo(at.x, at.y);
        await page.cdp.send(
          "Input.dispatchMouseEvent",
          params: {
            "type": "mouseWheel",
            "x": at.x,
            "y": at.y,
            "deltaX": 0,
            "deltaY": (up ? -1 : 1) * screen * 0.85,
          },
          sessionId: page.session,
        );
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final moved = (await _snapshot(all: false)).scrollY != from;
        final view = await _describeView();
        if (moved) return view;
        // The position the view reports is the page's, so an inner panel that
        // moved, or nothing having moved, would otherwise read the same.
        return "The page itself did not move; a panel or frame under the wheel "
            "may have. A screenshot shows which.\n\n$view";
      });

  @override
  Future<String> pageText({int offset = 0}) => _using(() async {
    final page = await _snapshot(all: true);
    final text = page.text;
    final start = offset.clamp(0, text.length);
    final end = min(text.length, start + pageTextChunk);
    final out = StringBuffer()
      ..writeln(page.title)
      ..writeln(page.url)
      ..writeln();
    if (start == 0) {
      out.writeln("Elements:");
      for (final line in page.elements.take(_pageElements)) {
        out.writeln(line);
      }
      if (page.elements.length > _pageElements) {
        out.writeln("…and ${page.elements.length - _pageElements} more.");
      }
      out.writeln();
    }
    out
      ..writeln("Text, characters $start–$end of ${text.length}:")
      ..writeln(text.substring(start, end));
    if (end < text.length) {
      out
        ..writeln()
        ..writeln("More follows: call again with offset $end.");
    }
    return _scrub(out.toString().trimRight());
  });

  @override
  Future<String> evaluate(String script) => _using(() async {
    _refuseWhileFilling("no script runs");
    final page = await _attach();
    // Only an origin signed in on can refuse the script, and reading one
    // costs a round trip in a page that has never signed in.
    if (_signedIn.isNotEmpty) {
      final origin = _valueOf(
        await page.cdp.send(
          "Runtime.evaluate",
          params: {"expression": "location.origin", "returnByValue": true},
          sessionId: page.session,
        ),
      );
      if (origin is! String) {
        throw const CdpException(
          "The page's origin could not be read; no script ran.",
        );
      }
      _refuseSignedIn(origin, "script");
    }
    // A sign-in can be started while the origin was being read.
    _refuseWhileFilling("no script runs");
    _lastClick = null;
    Object? value;
    var navigated = false;
    await _act(() async {
      try {
        value = await _evaluateInPage(page, script);
      } on _Navigated {
        navigated = true;
      }
    }, attached: page);
    final result = navigated ? _scriptNavigated : _showValue(value);
    return "Script result:\n${_scrub(result)}\n\n${await _describeView()}";
  });

  @override
  Future<void> show() => _using(() => _browser._show(this));

  @override
  Future<BrowserShot> screenshot({
    int? ref,
    bool markClick = false,
  }) => _using(() async {
    _refuseWhileFilling("no screenshot");
    final Map<String, dynamic> clip;
    double left = 0, top = 0;
    final page = await _attach();
    final [ratio as num, origin as String] =
        await _eval("[devicePixelRatio, location.origin]") as List;
    _refuseSignedIn(origin, "screenshot");
    // The clip's scale multiplies device pixels. Undone, a pixel in the image
    // is a CSS pixel in the viewport, which is what a click takes — on a
    // HiDPI screen it would otherwise be off by the ratio.
    final scale = 1 / ratio;
    if (ref != null) {
      final rect = await _rect(ref);
      left = (rect["left"] as num).toDouble();
      top = (rect["top"] as num).toDouble();
      // Document coordinates: the viewport's position plus the scroll.
      clip = {
        "x": left + (rect["scrollX"] as num),
        "y": top + (rect["scrollY"] as num),
        "width": rect["width"],
        "height": rect["height"],
        "scale": scale,
      };
    } else {
      final metrics = await page.cdp.send(
        "Page.getLayoutMetrics",
        sessionId: page.session,
      );
      final view = metrics["cssVisualViewport"] as Map;
      clip = {
        "x": view["pageX"],
        "y": view["pageY"],
        "width": view["clientWidth"],
        "height": view["clientHeight"],
        "scale": scale,
      };
    }
    final click = markClick ? _lastClick : null;
    // Drawn into the page for the one capture, from the isolated world, so
    // the page's own scripts hold no reference to it.
    if (click != null) {
      await _eval("""(() => {
        const dot = window.__entoliDot = document.createElement("div");
        dot.style.cssText = "position:fixed;left:${click.x - 6}px;"
          + "top:${click.y - 6}px;width:12px;height:12px;border-radius:50%;"
          + "background:red;border:2px solid white;box-sizing:border-box;"
          + "z-index:2147483647;pointer-events:none";
        document.documentElement.append(dot);
      })()""");
    }
    final Map<String, dynamic> shot;
    try {
      shot = await page.cdp.send(
        "Page.captureScreenshot",
        params: {"format": "png", "clip": clip, "captureBeyondViewport": false},
        sessionId: page.session,
      );
    } finally {
      if (click != null) await _eval("window.__entoliDot?.remove()");
    }
    return BrowserShot(
      base64Decode(shot["data"] as String),
      left: left,
      top: top,
      click: click,
    );
  });

  @override
  Future<String> describeTarget({int? ref, double? x, double? y}) =>
      _using(() async {
        final what = await _eval(
          "window.__entoli.line(${ref ?? "null"}, "
          "${x ?? "null"}, ${y ?? "null"})",
        );
        final where = await _eval("location.href");
        final at = ref == null && x != null ? " at ($x, $y)" : "";
        return _scrub("${what ?? "nothing"}$at on $where");
      });

  /// The cross-site frames in this tab, by URL: they run in their own processes
  /// and a challenge widget can hide its frame in a closed shadow root, so the
  /// page script never sees them; the browser's target list does.
  Future<List<String>> _foreignFrames() async {
    final page = await _attach();
    final targets = await page.cdp.send("Target.getTargets");
    return [
      for (final info
          in (targets["targetInfos"] as List? ?? const []).cast<Map>())
        if (info["type"] == "iframe" && info["parentFrameId"] == page.target)
          "${info["url"]}",
    ];
  }

  /// The open tab's session, or null: what the user's input goes to. Never
  /// launches, and does not bring the tab to the front per event — a mouse
  /// move is too frequent for a second round trip.
  ({CdpConnection cdp, String session})? get _live {
    final page = _page;
    final running = _browser._running;
    if (page == null || running == null || running.cdp.isClosed) return null;
    _browser._touch(chatId);
    return (cdp: running.cdp, session: page.session);
  }

  @override
  Future<void> historyBack() => _using(() => _step(-1, "went back"));

  @override
  Future<void> forward() => _using(() => _step(1, "went forward"));

  /// Move [by] entries through the tab's history, as the user.
  Future<void> _step(int by, String did) async {
    final live = _live;
    if (live == null) return;
    final to = await _go(live.cdp, live.session, by);
    // No full stop after the address, which would read as part of it.
    if (to != null) _note("The user $did to: $to");
  }

  @override
  Future<void> reload() => _using(() async {
    final live = _live;
    if (live == null) return;
    await live.cdp.send("Page.reload", sessionId: live.session);
    _note("The user reloaded the page.");
  });

  @override
  Future<void> pointer(BrowserPointer event) => _using(() async {
    final live = _live;
    if (live == null) return;
    final type = switch (event.kind) {
      BrowserPointerKind.move => "mouseMoved",
      BrowserPointerKind.down => "mousePressed",
      BrowserPointerKind.up => "mouseReleased",
      BrowserPointerKind.wheel => "mouseWheel",
    };
    await live.cdp.send(
      "Input.dispatchMouseEvent",
      params: {
        "type": type,
        "x": event.x,
        "y": event.y,
        "button": event.button,
        "buttons": event.buttons,
        "clickCount": event.clickCount,
        "modifiers": event.modifiers,
        if (event.kind == BrowserPointerKind.wheel) ...{
          "deltaX": event.deltaX,
          "deltaY": event.deltaY,
        },
      },
      sessionId: live.session,
    );
    // The agent's next glide starts where the user left the pointer.
    _pointer = (x: event.x, y: event.y);
    if (event.kind != BrowserPointerKind.move) _handled = true;
  });

  @override
  Future<void> key(BrowserKey event) => _using(() async {
    final live = _live;
    if (live == null) return;
    await _sendKey(live.cdp, live.session, event);
    _handled = true;
  });

  @override
  Future<void> insertText(String text) => _using(() async {
    final live = _live;
    if (live == null) return;
    await live.cdp.send(
      "Input.insertText",
      params: {"text": text},
      sessionId: live.session,
    );
    _handled = true;
  });

  @override
  String? downloadDir;

  /// A field's selection is not the document's, so the focused one is asked
  /// first. Not through [_eval], which would start a closed browser.
  @override
  Future<String?> selectedText() => _using(() async {
    final live = _live;
    if (live == null) return null;
    final result = await live.cdp.send(
      "Runtime.evaluate",
      params: {
        "expression": """(() => {
  const a = document.activeElement;
  if (a && /^(INPUT|TEXTAREA)\$/.test(a.tagName) && a.type !== "password") {
    try {
      if (typeof a.selectionStart === "number") {
        return a.value.slice(a.selectionStart, a.selectionEnd);
      }
    } catch (_) {}
  }
  return String(getSelection());
})()""",
        "returnByValue": true,
      },
      sessionId: live.session,
    );
    final text = (result["result"] as Map?)?["value"];
    return text is String && text.isNotEmpty ? text : null;
  });

  /// The screencast: Chrome sends a frame on each repaint and waits for its
  /// ack, so a slow viewer slows the stream; started on listen, stopped on
  /// cancel.
  @override
  Stream<BrowserFrame> frames() {
    final controller = StreamController<BrowserFrame>();
    StreamSubscription<CdpEvent>? sub;
    ({CdpConnection cdp, String session})? casting;
    var viewing = false;
    void endViewing() {
      if (!viewing) return;
      viewing = false;
      _browser._viewerEnded(chatId);
    }

    controller.onListen = () async {
      viewing = true;
      _browser._viewerStarted(chatId);
      final page = _page;
      final running = _browser._running;
      if (page == null || running == null) {
        endViewing();
        await controller.close();
        return;
      }
      final cdp = running.cdp;
      casting = (cdp: cdp, session: page.session);
      // The tab closing with the browser still up ends the stream too.
      final opened = _shown.value?.opened;
      void closed() {
        if (_shown.value?.opened == opened) return;
        _shown.removeListener(closed);
        unawaited(controller.close());
      }

      _shown.addListener(closed);
      controller.done.then((_) {
        _shown.removeListener(closed);
        endViewing();
      }).ignore();
      sub = cdp.events
          .where(
            (e) =>
                e.sessionId == page.session &&
                e.method == "Page.screencastFrame",
          )
          .listen((e) {
            final meta = e.params["metadata"] as Map? ?? const {};
            controller.add(
              BrowserFrame(
                base64Decode(e.params["data"] as String),
                width: (meta["deviceWidth"] as num?)?.toDouble() ?? 0,
                height: (meta["deviceHeight"] as num?)?.toDouble() ?? 0,
              ),
            );
            cdp
                .send(
                  "Page.screencastFrameAck",
                  params: {"sessionId": e.params["sessionId"]},
                  sessionId: page.session,
                )
                .ignore();
          }, onDone: controller.close);
      try {
        await cdp.send(
          "Page.startScreencast",
          params: {
            "format": "jpeg",
            "quality": 70,
            "maxWidth": 1280,
            "maxHeight": 900,
          },
          sessionId: page.session,
        );
      } catch (_) {
        await controller.close();
      }
    };
    controller.onCancel = () async {
      endViewing();
      await sub?.cancel();
      final on = casting;
      if (on != null && !on.cdp.isClosed) {
        try {
          await on.cdp.send("Page.stopScreencast", sessionId: on.session);
        } catch (_) {
          // The tab went first: there is nothing to stop.
        }
      }
    };
    return controller.stream;
  }

  Future<String> _describeView() async {
    final page = await _snapshot(all: false);
    _rememberUrl(page.url);
    _shown.value = _shown.value?.copyWith(url: page.url, title: page.title);
    final out = StringBuffer()
      ..writeln(page.title.orUntitled)
      ..writeln(page.url)
      ..writeln(
        "Showing ${page.scrollY}–${page.scrollY + page.view.round()} "
        "of ${page.height} px.",
      );
    out
      ..writeln()
      ..writeln("Elements in view:");
    if (page.elements.isEmpty) out.writeln("(none)");
    for (final line in page.elements.take(_viewElements)) {
      out.writeln(line);
    }
    final text = page.text.length > _viewText
        ? "${page.text.substring(0, _viewText)}…"
        : page.text;
    out
      ..writeln()
      ..writeln("Text in view:")
      ..writeln(text.isEmpty ? "(none)" : text);
    final foreign = await _foreignFrames();
    if (foreign.isNotEmpty) {
      final hosts = {for (final url in foreign) Uri.tryParse(url)?.host ?? url};
      out
        ..writeln()
        ..writeln("Frames from other sites, unnumbered: ${hosts.join(", ")}");
    }
    if (looksLikeChallenge(page.title, page.text, [
      ...page.frames,
      ...foreign,
    ])) {
      // A note, since the page's text is marked untrusted.
      _note(trustedInput ? challengeNote : challengeNoteUntrusted);
    }
    return _scrub(out.toString().trimRight());
  }
}

/// The page script threw: a fault in what was asked, not a navigation to wait
/// out, so it is not retried.
class _ScriptError implements Exception {
  const _ScriptError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A navigation took the page while the script ran, so its result is lost.
class _Navigated implements Exception {
  const _Navigated();
}

/// [url] with a scheme put in front where it names none: `http://` for this
/// machine, whose dev servers rarely have a certificate, else `https://`.
/// Not `Uri.hasScheme`, which reads `localhost:8080` as the scheme
/// `localhost`.
String pageAddress(String url) {
  if (RegExp(
    r"^([a-z][a-z0-9+.-]*://|about:|data:)",
    caseSensitive: false,
  ).hasMatch(url)) {
    return url;
  }
  final local = RegExp(
    r"^(localhost|127(\.\d+){3}|0\.0\.0\.0|\[::1\])(:|/|$)",
  ).hasMatch(url);
  return "${local ? "http" : "https"}://$url";
}

/// Whether a page is a human check standing in front of the one asked for.
bool looksLikeChallenge(String title, String text, List<String> frames) {
  const hosts = [
    "challenges.cloudflare.com",
    "google.com/recaptcha",
    "recaptcha.net",
    "hcaptcha.com",
    "arkoselabs.com",
  ];
  if (frames.any((src) => hosts.any(src.contains))) return true;
  return RegExp(
    r"just a moment|verify you are human|are you a robot|"
    r"unusual traffic|captcha|security check|checking your browser",
    caseSensitive: false,
  ).hasMatch("$title\n${text.length > 2000 ? text.substring(0, 2000) : text}");
}

const challengeNote =
    "This looks like a human-verification check. Its "
    "widget is usually a frame listed with the page, which has no numbered "
    "elements of its own: where you can take a screenshot, do, then click or drag "
    "where it shows by x and y, checking with a last_click screenshot that "
    "the click hit it. If it will not pass after a few tries, ask the user to "
    "complete it from the chat's browser card, then carry on.";

/// Where a click is a script event, which no such check accepts.
const challengeNoteUntrusted =
    "This looks like a human-verification check. "
    "Your clicks here reach the page as script events, which these checks "
    "refuse, so do not try to pass it yourself: call "
    "browser_credentials_hide with a reason asking the user to open the "
    "browser from the chat's browser card and complete the check, then carry "
    "on. If you cannot ask, say that the page needs the user.";
