part of "cdp_browser.dart";

/// The phones' browser: the app's own WebViews, one per chat, reached over the
/// DevTools Protocol on Android and through [WebKitConnection] on iOS.
class WebViewBrowser extends CdpBrowser {
  WebViewBrowser({
    required this.picked,
    required super.embedded,
    required MethodChannel webViews,
    this.idle = const Duration(minutes: 10),
  }) : _channel = webViews;

  /// The setting: null and [webViewBrowserId] on, [browserOffId] off, and any
  /// other value, a desktop's path from a restored backup, off.
  final String? Function() picked;

  final MethodChannel _channel;

  final Duration idle;

  @override
  MethodChannel? get webViews => _channel;

  @override
  bool get _webKit => Platform.isIOS;

  String? get _executable {
    final value = picked();
    return value == null || value == webViewBrowserId ? webViewBrowserId : null;
  }

  @override
  bool get configured => _executable != null;

  final _sinceUse = Stopwatch();
  Timer? _idleTimer;

  @override
  void _touch(String chatId) {
    _sinceUse
      ..reset()
      ..start();
    _idleTimer ??= Timer(idle, _idleCheck);
  }

  void _idleCheck() {
    final left = idle - _sinceUse.elapsed;
    if (left > Duration.zero) {
      _idleTimer = Timer(left, _idleCheck);
      return;
    }
    _idleTimer = null;
    unawaited(
      close(
        why: "The browser quit after ${idle.inMinutes} idle minutes.",
      ).catchError((Object e) {
        logFailure(_tag, "the WebView browser could not quit", e);
      }),
    );
  }

  @override
  Future<_WebViewConnection> _ensure(String chatId) async {
    _touch(chatId);
    if (_executable == null) {
      throw const CdpException(
        "No browser is picked, or the picked one is gone: see Settings > "
        "Agent Browser.",
      );
    }
    final running = _running;
    if (running != null && !running.cdp.isClosed) {
      return running as _WebViewConnection;
    }
    if (running != null) {
      await _quit("The browser restarted: its connection closed.");
    }
    final starting = _starting ??= _connectWebViews().then((started) {
      _running = started;
      _isRunning.value = true;
      // The user closed its window, or it crashed: a quit like any other.
      unawaited(
        started.cdp.done.then((_) {
          if (!identical(_running, started)) return;
          _ended();
          unawaited(_quit("The browser was closed."));
        }),
      );
      return started;
    });
    try {
      return await starting as _WebViewConnection;
    } finally {
      if (identical(_starting, starting)) _starting = null;
    }
  }

  /// Debugging on, the WebViews serve the protocol on an abstract socket
  /// named for this process, which Chromium lets only this app's own user
  /// (and adb's shell) connect to.
  Future<_WebViewConnection> _connectWebViews() async {
    if (_webKit) {
      return _WebViewConnection(WebKitConnection(_channel));
    }
    await webViews!.invokeMethod<void>("start");
    final socket = InternetAddress(
      "@webview_devtools_remote_$pid",
      type: InternetAddressType.unix,
    );
    final client = HttpClient()
      ..connectionFactory = (_, _, _) => Socket.startConnect(socket, 0);
    try {
      for (var attempt = 0; ; attempt++) {
        try {
          final request = await client.getUrl(
            Uri.parse("http://localhost/json/version"),
          );
          final version =
              jsonDecode(
                    await (await request.close())
                        .transform(utf8.decoder)
                        .join(),
                  )
                  as Map;
          final url = Uri.parse(version["webSocketDebuggerUrl"] as String);
          return _WebViewConnection(
            await CdpConnection.connect(url, client: client),
          );
        } on SocketException {
          // The server comes up on a thread of its own a moment after
          // debugging is turned on: about 20 ms on an emulator.
          if (attempt >= 40) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    } finally {
      // The upgraded socket is the WebSocket's own; the client's pool is not.
      client.close();
    }
  }

  @override
  Future<void> closeTab(String chatId) async {
    final tab = _tabs.remove(chatId);
    if (tab == null) return;
    tab._forget();
    if (_openTabs.value.isEmpty && _running != null) {
      await _quit("The browser quit when its last tab closed.");
    }
  }

  @override
  Future<void> clearData() async {
    await _starting?.then((_) {}, onError: (_) {});
    await close(
      why:
          "The user deleted the browser's data: every site is "
          "signed out.",
    );
    for (final tab in _tabs.values) {
      tab._lastUrl = null;
    }
    await webViews!.invokeMethod<void>("clearData");
  }

  @override
  Future<void> close({String why = "The user quit the browser."}) async {
    if (why == "The user quit the browser.") {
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
    await super._quit(why, quietly: quietly);
  }

  @override
  Future<void> _afterQuit() async {
    await webViews?.invokeMethod<void>("close");
  }

  @override
  Future<void> _show(_CdpTab tab) async {
    await tab._attach();
    // iOS's page is put on screen as it is, with no restart.
    if (_webKit) {
      await webViews!.invokeMethod<void>("show", {"chat": tab.chatId});
    }
  }

  @override
  Future<List<FoundBrowser>> detect() async => const [];

  @override
  Future<String> verify(String picked) =>
      throw UnsupportedError("The browser's WebView is the app's own.");
}

class _WebViewConnection extends BrowserConnection {
  _WebViewConnection(this.cdp);

  @override
  final CdpConnection cdp;

  @override
  bool get windowed => true;
}
