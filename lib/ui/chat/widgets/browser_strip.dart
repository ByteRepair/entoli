import "dart:async";

import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/foundation.dart"
    show defaultTargetPlatform, TargetPlatform;
import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/view/widgets/anchored_menu.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/file_picker.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/view/translation.dart";

import "../../../core/l10n/phrases.dart";
import "../../../providers.dart";
import "browser_input.dart";
import "../../../app/running.dart" show browserTabOf;

/// The chat's browser tab and the card that watches it, where there is one to
/// show.
({BrowserTab tab, void Function(BuildContext context) open})? browserOf(
  AgentBrowser browser,
  bool mirrored,
  String chatId,
) {
  final tab = browserTabOf(browser, mirrored, chatId);
  if (tab == null) return null;
  return (tab: tab, open: (context) => openBrowserTab(context, browser, tab));
}

/// [tab]'s live view, in a card over the chat.
void openBrowserTab(
  BuildContext context,
  AgentBrowser browser,
  BrowserTab tab,
) => showDialog<void>(
  context: context,
  builder: (_) => BrowserCard(
    tab: tab,
    onQuit: browser.close,
    window: !browser.inApp || !tab.trustedInput,
  ),
);

/// What the chat's browser is waiting on the user for, across the whole bar
/// above the pills: a file to upload, a sign-in, or the agent's own words for
/// what it needs done as the button that opens the browser to do it.
class BrowserPrompts extends ConsumerWidget {
  const BrowserPrompts({super.key, required this.chatId});

  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final of = browserOf(
      ref.watch(agentBrowserProvider),
      ref.watch(isMirroredChatProvider(chatId)),
      chatId,
    );
    if (of == null) return const SizedBox.shrink();
    final tab = of.tab;
    void open() => of.open(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        tab.hold,
        tab.credentialRequest,
        tab.uploadRequest,
      ]),
      builder: (context, _) {
        final reason = tab.hold.value?.reason;
        final request = tab.credentialRequest.value;
        final upload = tab.uploadRequest.value;
        if (reason == null && request == null && upload == null) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (upload != null || request != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (upload != null)
                        UploadPanel(
                          key: ObjectKey(upload),
                          request: upload,
                          tab: tab,
                          onWatch: open,
                        ),
                      if (request != null)
                        CredentialPanel(
                          key: ObjectKey(request),
                          request: request,
                          tab: tab,
                          onWatch: open,
                        ),
                    ],
                  ),
                ),
              if (reason != null)
                FilledButton.icon(
                  icon: const Icon(Icons.login, size: 18),
                  label: Text(reason),
                  onPressed: open,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// A file chooser the page opened, waiting on the user: the agent is not
/// trusted to pick what leaves the machine here, so the user picks with the
/// system's own file picker, and Upload hands the page what they picked.
class UploadPanel extends ConsumerStatefulWidget {
  const UploadPanel({
    super.key,
    required this.request,
    required this.tab,
    required this.onWatch,
  });

  final UploadRequest request;
  final BrowserTab tab;
  final VoidCallback onWatch;

  @override
  ConsumerState<UploadPanel> createState() => _UploadPanelState();
}

class _UploadPanelState extends ConsumerState<UploadPanel> {
  List<PickedFile> _chosen = const [];

  Future<void> _choose() async {
    final picker = ref.read(filePickerProvider);
    final picked = widget.request.multiple
        ? await picker.files(confirmLabel: context.tr(ShellPhrase.choose))
        : [?await picker.file(confirmLabel: context.tr(ShellPhrase.choose))];
    if (picked.isEmpty || !mounted) return;
    setState(() => _chosen = picked);
  }

  void _upload() {
    unawaited(
      widget.tab
          .submitUpload([for (final file in _chosen) file.path])
          .catchError((Object e) {
            logFailure("browser", "files could not be given to the page", e);
          }),
    );
  }

  String _uploadAsk(Translation tr, String host) {
    final values = {"host": host};
    return switch ((widget.request.multiple, host.isEmpty)) {
      (true, true) => tr(ChatPhrase.theAgentWantsToUploadFiles),
      (true, false) => tr(ChatPhrase.theAgentWantsToUploadFilesTo, values),
      (false, true) => tr(ChatPhrase.theAgentWantsToUploadAFile),
      (false, false) => tr(ChatPhrase.theAgentWantsToUploadAFileTo, values),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final host = Uri.tryParse(widget.request.url)?.host ?? "";
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.upload_file, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _uploadAsk(context.tr, host),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              TextButton(
                onPressed: widget.onWatch,
                child: Text(context.tr(ChatPhrase.seeThePage)),
              ),
            ],
          ),
          Text(
            context.tr(ChatPhrase.youChooseWhatIsSent),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          if (_chosen.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                [for (final file in _chosen) file.name].join(", "),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => widget.tab.cancelUpload(),
                child: Text(context.tr(CommonPhrase.cancel)),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => unawaited(_choose()),
                child: Text(
                  context.tr(
                    _chosen.isEmpty
                        ? ChatPhrase.chooseFile
                        : ChatPhrase.chooseAgain,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _chosen.isEmpty ? null : _upload,
                child: Text(context.tr(ChatPhrase.upload)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What the agent asked the user to sign in with. The values live in this
/// widget's fields and go from here to the tab, which types them into the
/// page; nothing else holds them, and they are gone with the panel.
class CredentialPanel extends StatefulWidget {
  const CredentialPanel({
    super.key,
    required this.request,
    required this.tab,
    required this.onWatch,
  });

  final CredentialRequest request;
  final BrowserTab tab;
  final VoidCallback onWatch;

  @override
  State<CredentialPanel> createState() => _CredentialPanelState();
}

class _CredentialPanelState extends State<CredentialPanel> {
  late final _fields = [
    for (final _ in widget.request.fields) TextEditingController(),
  ];

  @override
  void dispose() {
    for (final field in _fields) {
      field.clear();
      field.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final values = [for (final field in _fields) field.text];
    unawaited(
      widget.tab.submitCredentials(values).catchError((Object e) {
        logFailure("browser", "a sign-in could not be typed in", e);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final request = widget.request;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.lock_outline, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    request.reason,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                TextButton(
                  onPressed: widget.onWatch,
                  child: Text(context.tr(ChatPhrase.seeThePage)),
                ),
              ],
            ),
            Text(
              context.tr(ChatPhrase.typedIntoThePageBy),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < request.fields.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(
                  controller: _fields[i],
                  obscureText: request.fields[i].secret,
                  autofocus: i == 0,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: request.fields[i].label,
                    isDense: true,
                  ),
                  textInputAction: i == request.fields.length - 1
                      ? TextInputAction.done
                      : TextInputAction.next,
                  onSubmitted: i == request.fields.length - 1
                      ? (_) => _submit()
                      : null,
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: widget.tab.declineCredentials,
                  child: Text(context.tr(ChatPhrase.decline)),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _submit,
                  child: Text(context.tr(ModelsPhrase.signIn)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A page's host, or its title where it has none to show.
/// The live view: the page's title and address over its frames, for as long
/// as the card is open, with the browser's own back, forward and reload, and
/// the page itself under the user's mouse and keyboard. Listens again when the
/// tab is reopened under it.
class BrowserCard extends StatefulWidget {
  const BrowserCard({
    super.key,
    required this.tab,
    required this.onQuit,
    this.window = true,
  });

  final BrowserTab tab;

  /// Whether the browser can open a window; Android's WebView cannot, and
  /// this card is its view. iOS's is put on screen, for the touches a
  /// script's clicks cannot stand in for.
  final bool window;

  /// Quit the whole browser, every chat's tab with it.
  final Future<void> Function() onQuit;

  @override
  State<BrowserCard> createState() => _BrowserCardState();
}

class _BrowserCardState extends State<BrowserCard> {
  StreamSubscription<BrowserFrame>? _sub;
  BrowserFrame? _frame;
  bool _ended = false;
  int? _opened;
  final _focus = FocusNode(debugLabel: "browser viewport");

  late final _keys = BrowserKeyboard(() => widget.tab);

  /// The button a press went down with, which the release reports though the
  /// event no longer holds it.
  String _pressed = "none";

  /// Clicks in a row, for a double click: the protocol counts them, not the
  /// page.
  var _clicks = 0;
  DateTime _lastDown = DateTime(0);
  Offset _lastAt = Offset.zero;

  /// One move in flight at a time; the newest waiting behind it replaces
  /// any older, so a fast mouse does not queue a trail of stale positions.
  bool _moving = false;
  BrowserPointer? _nextMove;

  /// A right press opened the card's menu rather than reaching the page, so
  /// its release does not either.
  bool _menuPress = false;

  /// A finger on the frame: a tap is a click, a drag scrolls the page and a
  /// hold opens the menu, as on a phone's own browser. Sent as a mouse, a
  /// drag would select text instead.
  Offset? _touchStart;
  Offset _touchLast = Offset.zero;
  bool _touchScrolled = false;
  bool _touchHeld = false;
  Timer? _holdTimer;

  @override
  void initState() {
    super.initState();
    widget.tab.page.addListener(_follow);
    _follow();
  }

  /// A new tab under the same chat is a new stream to listen to.
  void _follow() {
    final opened = widget.tab.page.value?.opened;
    if (opened == _opened && _sub != null) return;
    _opened = opened;
    unawaited(_sub?.cancel());
    _sub = null;
    if (opened == null) {
      if (mounted) setState(() => _ended = true);
      return;
    }
    _ended = false;
    _sub = widget.tab.frames().listen(
      (frame) => setState(() => _frame = frame),
      onDone: () {
        if (mounted) setState(() => _ended = true);
      },
    );
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.tab.page.removeListener(_follow);
    unawaited(_sub?.cancel());
    _holdTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  /// Fire [send], saying in the log rather than on screen when it fails: the
  /// next frame shows whether it landed.
  void _send(Future<void> Function() send) {
    unawaited(
      send().catchError((Object e) {
        logFailure("browser", "input to the page failed", e);
      }),
    );
  }

  int get _modifiers {
    final keys = HardwareKeyboard.instance;
    return browserModifiers(
      alt: keys.isAltPressed,
      control: keys.isControlPressed,
      meta: keys.isMetaPressed,
      shift: keys.isShiftPressed,
    );
  }

  static bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

  bool get _shortcut {
    final keys = HardwareKeyboard.instance;
    return _mac ? keys.isMetaPressed : keys.isControlPressed;
  }

  /// The menu a right click or a held finger opens: what the page's own
  /// would offer for editing, against the user's clipboard. Chrome draws its
  /// menu nowhere a hidden browser or the screencast could show it.
  Future<void> _menu(Offset global) async {
    final choice = await showMenuAt<PageEdit>(context, global, [
      PopupMenuItem(
        value: PageEdit.cut,
        child: Text(context.tr(ChatPhrase.cut)),
      ),
      PopupMenuItem(
        value: PageEdit.copy,
        child: Text(context.tr(CommonPhrase.copy)),
      ),
      PopupMenuItem(
        value: PageEdit.paste,
        child: Text(context.tr(CommonPhrase.paste)),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: PageEdit.selectAll,
        child: Text(context.tr(ChatPhrase.selectAll)),
      ),
    ]);
    if (!mounted || choice == null) return;
    _focus.requestFocus();
    _keys.edit(choice);
  }

  void _wheel(Offset at, Offset delta) => _send(
    () => widget.tab.pointer(
      BrowserPointer(
        BrowserPointerKind.wheel,
        x: at.dx,
        y: at.dy,
        deltaX: delta.dx,
        deltaY: delta.dy,
        modifiers: _modifiers,
      ),
    ),
  );

  void _touchDown(PointerDownEvent event) {
    _touchStart = event.localPosition;
    _touchLast = event.localPosition;
    _touchScrolled = false;
    _touchHeld = false;
    _holdTimer?.cancel();
    _holdTimer = Timer(kLongPressTimeout, () {
      _touchHeld = true;
      unawaited(_menu(event.position));
    });
  }

  void _touchMove(PointerMoveEvent event, Size drawn) {
    final start = _touchStart;
    if (start == null || _touchHeld) return;
    if (!_touchScrolled &&
        (event.localPosition - start).distance < kTouchSlop) {
      return;
    }
    _touchScrolled = true;
    _holdTimer?.cancel();
    // The page moves with the finger, so the wheel turns against it.
    final delta = _toPage(_touchLast - event.localPosition, drawn);
    _touchLast = event.localPosition;
    _wheel(_toPage(event.localPosition, drawn), delta);
  }

  void _touchUp(PointerUpEvent event, Size drawn) {
    _holdTimer?.cancel();
    final tapped = _touchStart != null && !_touchScrolled && !_touchHeld;
    _touchStart = null;
    if (!tapped) return;
    _focus.requestFocus();
    final at = _toPage(event.localPosition, drawn);
    for (final kind in [BrowserPointerKind.down, BrowserPointerKind.up]) {
      _send(
        () => widget.tab.pointer(
          BrowserPointer(
            kind,
            x: at.dx,
            y: at.dy,
            button: "left",
            buttons: kind == BrowserPointerKind.down ? kPrimaryMouseButton : 0,
            clickCount: 1,
          ),
        ),
      );
    }
  }

  void _touchCancel() {
    _holdTimer?.cancel();
    _touchStart = null;
  }

  /// A point on the drawn frame, in the page's CSS pixels.
  Offset _toPage(Offset local, Size drawn) {
    final frame = _frame;
    if (frame == null || drawn.width == 0 || drawn.height == 0) return local;
    return Offset(
      local.dx * frame.width / drawn.width,
      local.dy * frame.height / drawn.height,
    );
  }

  void _move(BrowserPointer event) {
    if (_moving) {
      _nextMove = event;
      return;
    }
    _moving = true;
    unawaited(
      widget.tab.pointer(event).catchError((Object _) {}).whenComplete(() {
        _moving = false;
        final next = _nextMove;
        _nextMove = null;
        if (next != null) _move(next);
      }),
    );
  }

  static String _buttonOf(int buttons) => buttons & kPrimaryMouseButton != 0
      ? "left"
      : buttons & kSecondaryMouseButton != 0
      ? "right"
      : buttons & kMiddleMouseButton != 0
      ? "middle"
      : "none";

  void _down(PointerDownEvent event, Size drawn) {
    if (event.kind == PointerDeviceKind.touch) return _touchDown(event);
    _focus.requestFocus();
    if (event.buttons & kSecondaryMouseButton != 0) {
      _menuPress = true;
      unawaited(_menu(event.position));
      return;
    }
    final at = _toPage(event.localPosition, drawn);
    final now = DateTime.now();
    _clicks =
        now.difference(_lastDown) < const Duration(milliseconds: 500) &&
            (at - _lastAt).distance < 5
        ? _clicks + 1
        : 1;
    _lastDown = now;
    _lastAt = at;
    _pressed = _buttonOf(event.buttons);
    _send(
      () => widget.tab.pointer(
        BrowserPointer(
          BrowserPointerKind.down,
          x: at.dx,
          y: at.dy,
          button: _pressed,
          buttons: event.buttons,
          clickCount: _clicks,
          modifiers: _modifiers,
        ),
      ),
    );
  }

  void _up(PointerUpEvent event, Size drawn) {
    if (event.kind == PointerDeviceKind.touch) return _touchUp(event, drawn);
    if (_menuPress) {
      _menuPress = false;
      return;
    }
    final at = _toPage(event.localPosition, drawn);
    _send(
      () => widget.tab.pointer(
        BrowserPointer(
          BrowserPointerKind.up,
          x: at.dx,
          y: at.dy,
          button: _pressed,
          buttons: event.buttons,
          clickCount: _clicks,
          modifiers: _modifiers,
        ),
      ),
    );
    _pressed = "none";
  }

  void _hover(PointerEvent event, Size drawn) {
    final at = _toPage(event.localPosition, drawn);
    _move(
      BrowserPointer(
        BrowserPointerKind.move,
        x: at.dx,
        y: at.dy,
        button: _buttonOf(event.buttons),
        buttons: event.buttons,
        modifiers: _modifiers,
      ),
    );
  }

  /// Claimed through the resolver, so a wheel over the page does not also
  /// scroll whatever is behind the card.
  void _scroll(PointerSignalEvent event, Size drawn) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = event as PointerScrollEvent;
      _wheel(
        _toPage(scroll.localPosition, drawn),
        _toPage(scroll.scrollDelta, drawn),
      );
    });
  }

  /// Two fingers on a trackpad, which arrive as a pan rather than a wheel.
  void _pan(PointerPanZoomUpdateEvent event, Size drawn) => _wheel(
    _toPage(event.localPosition, drawn),
    -_toPage(event.localPanDelta, drawn),
  );

  /// Every key goes to the page while the viewport has focus — Tab and Escape
  /// included, which would otherwise move focus or close the card.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      _keys.up(event.physicalKey, modifiers: _modifiers);
    } else {
      _keys.down(
        event.physicalKey,
        event,
        modifiers: _modifiers,
        shortcut: _shortcut,
      );
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final frame = _frame;
    final open = !_ended;
    final aspect = frame != null && frame.width > 0 && frame.height > 0
        ? frame.width / frame.height
        : 16 / 10;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: context.tr(CommonPhrase.back),
                    icon: const Icon(Icons.arrow_back),
                    onPressed: open
                        ? () => _send(widget.tab.historyBack)
                        : null,
                  ),
                  IconButton(
                    tooltip: context.tr(ChatPhrase.forward),
                    icon: const Icon(Icons.arrow_forward),
                    onPressed: open ? () => _send(widget.tab.forward) : null,
                  ),
                  IconButton(
                    tooltip: context.tr(ChatPhrase.reload),
                    icon: const Icon(Icons.refresh),
                    onPressed: open ? () => _send(widget.tab.reload) : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ValueListenableBuilder<BrowserPage?>(
                      valueListenable: widget.tab.page,
                      builder: (context, page, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            page == null || page.title.isEmpty
                                ? context.tr(CatalogPhrase.browser)
                                : page.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                          Text(
                            page?.url ?? context.tr(ChatPhrase.closed),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (widget.window)
                    IconButton(
                      tooltip: context.tr(ChatPhrase.openInAWindow),
                      icon: const Icon(Icons.open_in_new),
                      onPressed: open
                          ? () => _send(() => widget.tab.show())
                          : null,
                    ),
                  ValueListenableBuilder<BrowserHold?>(
                    valueListenable: widget.tab.hold,
                    builder: (context, hold, _) => hold == null
                        ? IconButton(
                            tooltip: context.tr(ChatPhrase.hideFromAgent),
                            icon: const Icon(Icons.visibility_off_outlined),
                            onPressed: () =>
                                widget.tab.hide(const BrowserHold()),
                          )
                        : IconButton(
                            tooltip: context.tr(ChatPhrase.giveBackToAgent),
                            icon: const Icon(Icons.visibility_outlined),
                            onPressed: widget.tab.unhide,
                          ),
                  ),
                  IconButton(
                    tooltip: context.tr(ChatPhrase.quitTheBrowser),
                    icon: const Icon(Icons.power_settings_new),
                    color: theme.colorScheme.error,
                    onPressed: open ? () => unawaited(widget.onQuit()) : null,
                  ),
                  IconButton(
                    tooltip: context.tr(CommonPhrase.close),
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            ValueListenableBuilder<BrowserHold?>(
              valueListenable: widget.tab.hold,
              builder: (context, hold, _) => hold == null
                  ? const SizedBox.shrink()
                  : ColoredBox(
                      color: theme.colorScheme.secondaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                        child: Row(
                          children: [
                            Icon(
                              Icons.visibility_off,
                              size: 18,
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                context.tr(ChatPhrase.reasonTheAgentCanDo, {
                                  "reason":
                                      hold.reason ??
                                      context.tr(ChatPhrase.hiddenFromTheAgent),
                                }),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSecondaryContainer,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: widget.tab.unhide,
                              child: Text(
                                context.tr(ChatPhrase.giveBackToAgent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            Flexible(
              child: AspectRatio(
                aspectRatio: aspect,
                child: ColoredBox(
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: frame == null
                      ? Center(
                          child: _ended
                              ? Text(
                                  context.tr(ChatPhrase.theBrowserHasClosed),
                                  style: theme.textTheme.bodyMedium,
                                )
                              : const CircularProgressIndicator(),
                        )
                      : LayoutBuilder(
                          builder: (context, box) {
                            final drawn = box.biggest;
                            return Focus(
                              focusNode: _focus,
                              onKeyEvent: _key,
                              child: MouseRegion(
                                cursor: open
                                    ? SystemMouseCursors.basic
                                    : MouseCursor.defer,
                                child: Listener(
                                  onPointerDown: open
                                      ? (e) => _down(e, drawn)
                                      : null,
                                  onPointerUp: open
                                      ? (e) => _up(e, drawn)
                                      : null,
                                  onPointerMove: open
                                      ? (e) => e.kind == PointerDeviceKind.touch
                                            ? _touchMove(e, drawn)
                                            : _hover(e, drawn)
                                      : null,
                                  onPointerCancel: open
                                      ? (_) => _touchCancel()
                                      : null,
                                  onPointerHover: open
                                      ? (e) => _hover(e, drawn)
                                      : null,
                                  onPointerSignal: open
                                      ? (e) => _scroll(e, drawn)
                                      : null,
                                  onPointerPanZoomUpdate: open
                                      ? (e) => _pan(e, drawn)
                                      : null,
                                  child: Image.memory(
                                    frame.jpeg,
                                    gaplessPlayback: true,
                                    fit: BoxFit.fill,
                                    width: drawn.width,
                                    height: drawn.height,
                                    filterQuality: FilterQuality.medium,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
