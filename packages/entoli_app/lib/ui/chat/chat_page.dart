import "dart:async";
import "dart:math" as math;

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/settings/origin.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../../app/voice/voice_models.dart" show speechReadyProvider;
import "package:entoli_core/view/fonts.dart";
import "package:entoli_core/view/theme.dart";
import "../selection.dart";
import "../voice/read_aloud.dart";
import "../widgets/app_mark.dart";
import "../widgets/chip_row.dart";
import "../widgets/completion_field.dart";
import "package:entoli_core/view/widgets/side_panel_frame.dart";
import "package:entoli_core/view/widgets/scrolling.dart";
import "chat_settings_page.dart";
import "../../app/chat_session.dart";
import "../../app/devices/project.dart";
import "../../app/project_groups.dart";
import "package:entoli_core/transcript/reader.dart"
    show ContainerReader, WidgetReader;
import "package:entoli_core/transcript/activity.dart"
    show activityCatalogProvider;
import "../../app/new_chat_session.dart";
import "chat_expiry.dart";
import "../../app/composer.dart"
    show
        ComposerAnswering,
        ComposerImported,
        ComposerModel,
        ComposerReady,
        ComposerStarting,
        ComposerViewOnly;
import "../../app/devices/chat.dart";
import "../../app/chat_find.dart" show ChatFind;
import "package:entoli_core/view/chat/plan_page.dart" show planItem;
import "package:entoli_core/transcript/find.dart";
import "package:entoli_core/transcript/transcript.dart";
import "package:entoli_core/model/formatting.dart" show formatRemaining;
import "widgets/composer.dart";
import "widgets/turn_surface.dart";
import "widgets/composer_controller.dart";
import "widgets/find_bar.dart";
import "widgets/composer_embed.dart";
import "widgets/paired_project_badges.dart";
import "widgets/new_chat_device.dart";
import "widgets/read_aloud_bar.dart";
import "package:entoli_core/view/chat/widgets/find_highlight.dart"
    show FindQuery;
import "package:entoli_core/view/chat/widgets/message_bubble.dart";
import "package:entoli_core/view/chat/widgets/conversation_view.dart";
import "package:entoli_core/view/translation.dart";
import "widgets/imported_bar.dart";
import "widgets/sync_indicator.dart";
import "widgets/chat_strip.dart";
import "widgets/view_only_bar.dart";
import "../../app/voice/voice_seat.dart";
import "../voice/voice_dock.dart";
import "../voice/widgets/dock_rise.dart";
import "package:entoli_core/view/widgets/edge_drawer.dart";
import "package:entoli_core/view/widgets/nav_drawer.dart" show compactWidth;
import "package:entoli_core/view/widgets/page_bar.dart"
    show PageAction, PageMenuItem;
import "package:entoli_core/view/widgets/dialogs.dart" show notify, sayLater;
import "package:entoli_core/transcript/turn_driver.dart";
import "../../data/app_assets.dart";

class ChatPage extends ConsumerWidget {
  const ChatPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chatId = ref.watch(selectedChatIdProvider);
    if (chatId != null) {
      return _ChatBody(chatId: chatId);
    }
    return const _NewChat();
  }
}

/// Nothing selected: the chat not yet made, keyed on no chat; see "Nothing
/// selected is a new chat".
class _NewChat extends ConsumerStatefulWidget {
  const _NewChat();

  @override
  ConsumerState<_NewChat> createState() => _NewChatState();
}

class _NewChatState extends ConsumerState<_NewChat> {
  /// Found once, not on every build: the root overlay does not move.
  late final _say = sayLater(context);

  /// The screen's session, watched in the build, which keeps it.
  NewChatSession get _session => ref.read(newChatSessionProvider);
  ComposerController get _controller => _session.text.controller;
  ComposerModel get _model => _session.composer;
  bool get _starting => _session.starting.value;

  /// Where the chat will be made: the sidebar's project, or another device's
  /// copy of it picked on this screen.
  ProjectRef get _at => _session.place.value;

  void _openSettings() {
    final session = _session;
    final at = _at;
    openNewChatSettings(
      context,
      initial: session.meta.value,
      project: at.project,
      origin: SettingsOrigin.of(at.device),
      onSave: (meta) => session.meta.value = meta,
    );
  }

  Widget _bottomBar() {
    final slot = _session.slot(
      WidgetReader(ref),
      _at,
      say: _say,
      startVoice: () {
        if (mounted) startVoiceChat(context, ref);
      },
    );
    if (slot is ComposerStarting) return const SizedBox.shrink();
    // Voice mode over no chat yet: its first words make one, and the dock
    // goes with it.
    final seat = ref.watch(voiceSeatProvider);
    return DockRise(
      dock: switch (seat) {
        final seated? when seated.state.chatId == null => VoiceDock(
          seated: seated,
        ),
        _ => null,
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _CommandHint(),
          switch (slot) {
            ComposerReady(:final binding) => Composer(
              model: _model,
              binding: binding,
            ),
            _ => const ViewOnlyBar(),
          },
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(newChatSessionProvider);
    return ListenableBuilder(
      listenable: session.changes,
      builder: (context, _) => _screen(context),
    );
  }

  Widget _screen(BuildContext context) {
    final at = _at;
    return Scaffold(
      appBar: AppBar(
        leading: SidePanelButton.leadingOf(context),
        title: const _AppBrand(),
        actions: [
          const SyncIndicator(),
          // A paired device's chat is made there, so its page is that
          // device's settings, read here and saved into the meta it is made
          // with.
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: context.tr.chat.chatSettings,
            onPressed: _openSettings,
          ),
        ],
      ),
      body: ReadableColumn(
        bottom: _bottomBar(),
        child: _starting
            ? const Center(child: CircularProgressIndicator())
            : KeyboardDismissOnTouch(
                child: _EmptyChat(
                  project: at.project,
                  device: at.device,
                  controller: _controller,
                  // The paired devices' badges are the new-chat screen's own.
                  showSyncedCards: true,
                ),
              ),
      ),
    );
  }
}

/// The projects a new chat could happen in, as badges; the default project
/// has none, see "The chat page" in AGENTS.md.
class _ProjectBadges extends ConsumerWidget {
  const _ProjectBadges({required this.selected, required this.settled});

  final ProjectRef selected;
  final bool settled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The default leads, and is the null that has no badge.
    final groups = ref
        .watch(projectListingProvider)
        .groups
        .where((group) => group.name != null);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: ChipRow(
        settled: settled,
        entries: [
          for (final group in groups)
            ChipRowEntry(
              key: ValueKey(group.name),
              child: ProjectBadge(
                group.name,
                omada: group.omada,
                selected: group.holds(selected),
                onSelected: (on) =>
                    selectProject(ref, on ? group.home : localProject(null)),
              ),
            ),
        ],
      ),
    );
  }
}

/// A chat with nothing said in it yet, which is also the page the app opens
/// on; its rows are `settled`, so the arrival is static.
class _EmptyChat extends ConsumerWidget {
  const _EmptyChat({
    required this.project,
    required this.controller,
    this.device,
    this.showSyncedCards = false,
  });

  /// The paired device [project] is on, or null for this one.
  final String? device;

  /// The project this chat is in, or on the new-chat screen the one the next
  /// chat goes to.
  final String? project;

  /// The composer's, so a chip can type into it.
  final TextEditingController controller;

  /// The paired devices' badges, which only the new-chat screen asks for.
  final bool showSyncedCards;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final remote = device != null;
    final question = ref.watch(
      ref.watch(projectProvider((device: device, project: project))).question,
    );

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _Athena(),
            const SizedBox(height: 16),
            // A project whose description is the empty string asks nothing:
            // the sweep is handed the empty string and eats its own tail
            // away, rather than the widget leaving the tree and the next
            // question's arrival being a mount instead of a change.
            _QuestionSweep(text: question, style: theme.textTheme.titleMedium),
            // On the new-chat screen this device's badges stay whichever
            // device is picked, so there is always a way back to them.
            if (!remote || showSyncedCards)
              _ProjectBadges(
                selected: (device: device, project: project),
                settled: true,
              ),
            if (showSyncedCards) ...[
              const PairedProjectBadges(),
              const NewChatDevicePicker(),
            ],
            _StarterChips(
              at: (device: device, project: project),
              controller: controller,
            ),
          ],
        ),
      ),
    );
  }
}

/// The start page's chips, shown only when asked for — see "The chat page" in
/// AGENTS.md; a widget of its own so the library is watched only while on
/// screen.
class _StarterChips extends ConsumerWidget {
  const _StarterChips({required this.at, required this.controller});

  /// The project whose library is read, and whose paired device it is on.
  final ProjectRef at;

  /// The composer's, so a chip can type into it.
  final TextEditingController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(showCommandChipsProvider)) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      fontFamily: monoFamily,
    );
    final starters = [
      for (final kind in CompletionKind.values)
        for (final option in ref.watch(
          completionsProvider((project: at, kind: kind)),
        ))
          (kind: kind, option: option),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: ChipRow(
        settled: true,
        entries: [
          for (final starter in starters)
            ChipRowEntry(
              key: ValueKey("${starter.kind.trigger}${starter.option.name}"),
              child: ActionChip(
                label: Text("${starter.kind.trigger}${starter.option.name}"),
                labelStyle: labelStyle,
                // Null rather than the empty string: `Chip` builds a
                // `Tooltip` for whatever it is given, and an empty one is a
                // blank box on a long press.
                tooltip: starter.option.description,
                onPressed: () => insertCompletion(
                  controller,
                  starter.kind,
                  starter.option.name,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CommandHint extends StatelessWidget {
  const _CommandHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
      child: Text(
        context.tr.chat.typeForCommandsForAgents,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.outline,
        ),
      ),
    );
  }
}

/// The empty chat's figure, full length and capped so a sideways phone keeps
/// the question in view.
class _Athena extends StatelessWidget {
  const _Athena();

  @override
  Widget build(BuildContext context) {
    final height = (MediaQuery.sizeOf(context).height * 0.3).clamp(
      120.0,
      280.0,
    );
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Colors.white, Colors.transparent],
        stops: [0, 0.82, 1],
      ).createShader(bounds),
      child: Image.asset(
        "$appAssets/images/athena.png",
        height: height,
        filterQuality: FilterQuality.medium,
        semanticLabel: "Athena",
      ),
    );
  }
}

/// The empty-chat question, swept left to right; the tween carries the strings
/// so a mid-sweep change retargets.
class _QuestionSweep extends ImplicitlyAnimatedWidget {
  const _QuestionSweep({required this.text, required this.style})
    : super(duration: const Duration(milliseconds: 400), curve: Curves.linear);

  final String text;
  final TextStyle? style;

  @override
  ImplicitlyAnimatedWidgetState<_QuestionSweep> createState() =>
      _QuestionSweepState();
}

/// The sweep as a tween: left of the front is the new question, right of it
/// the old; carrying the strings lets the framework retarget mid-sweep.
class _SweepTween extends Tween<String> {
  _SweepTween({super.begin, super.end});

  @override
  String lerp(double t) {
    final target = end ?? "";
    final from = begin ?? "";
    final n = math.max(target.length, from.length);
    final k = (t * n).round().clamp(0, n);
    return target.substring(0, math.min(k, target.length)) +
        from.substring(math.min(k, from.length));
  }
}

class _QuestionSweepState extends AnimatedWidgetBaseState<_QuestionSweep> {
  late _SweepTween _tween;

  @override
  void initState() {
    _tween = _SweepTween(begin: widget.text, end: widget.text);
    super.initState();
  }

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _tween =
        visitor(
              _tween,
              widget.text,
              (value) => _SweepTween(begin: value as String),
            )
            as _SweepTween;
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      _tween.evaluate(animation),
      textAlign: TextAlign.center,
      style: widget.style,
    );
  }
}

class _AppBrand extends StatelessWidget {
  const _AppBrand();

  @override
  // Flexible because the name is not a fixed one: a debug build's is longer,
  // and the slot is a phone's toolbar.
  Widget build(BuildContext context) => const Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      AppMark(size: 24),
      SizedBox(width: 10),
      Flexible(child: Text(appTitle, overflow: TextOverflow.ellipsis)),
    ],
  );
}

/// The page with no conversation on it yet, still being read off disk or on
/// its way; it carries the sidebar way back.
class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) {
    final leading = SidePanelButton.leadingOf(context);
    return Scaffold(
      appBar: leading == null
          ? null
          : AppBar(leading: leading, title: const _AppBrand()),
      body: const Center(child: CircularProgressIndicator()),
    );
  }
}

class _ChatBody extends ConsumerStatefulWidget {
  const _ChatBody({required this.chatId});
  final String chatId;

  @override
  ConsumerState<_ChatBody> createState() => _ChatBodyState();
}

class _ChatBodyState extends ConsumerState<_ChatBody> {
  /// Found once, not on every streamed token's build: the root overlay does
  /// not move.
  late final _say = sayLater(context);

  /// The chat's session, watched in the build, which keeps it while the page
  /// is up.
  ChatSession get _session => ref.read(chatSessionProvider(widget.chatId));
  ComposerController get _controller => _session.text.controller;
  ComposerModel get _model => _session.composer;

  /// The composer on screen, which a reply's quote focuses.
  final GlobalKey<ComposerState> _composer = GlobalKey();

  /// The conversation on screen, which a message sent follows.
  final GlobalKey<ConversationViewState> _conversation = GlobalKey();

  /// What find lays a message out with, so its bubbles are the ones drawn.
  late final _reader = ContainerReader(
    ProviderScope.containerOf(context, listen: false),
  );

  final _railDrawer = EdgeDrawerController();

  /// The strips above the composer, scrolled as one when they outgrow
  /// `ReadableColumn`'s cap.
  final _surfaceScroll = ScrollController();

  /// The chat already asked about, so a rebuild does not prompt again.
  String? _expiryChecked;

  /// Where the open find query matched, and what they were computed from: the
  /// chat it was and the query. While a turn writes, the list is only searched
  /// again for a message that lands, not for each token of the one arriving.
  List<FindMatch> _findMatches = const [];
  Chat? _findChat;
  String _findQuery = "";

  /// Where the picked match's highlight can be found, for scrolling the
  /// occurrence into view. Held while find is open.
  final Map<String, GlobalKey> _findKeys = {};

  /// The page's memory notes, landing as a line once the turn they came from
  /// is over.
  StreamSubscription<MemoryNote>? _memoryNotes;

  @override
  void initState() {
    super.initState();
    _memoryNotes = ref
        .read(agentBackendProvider)
        .memoryNotes
        .where((note) => note.chatId == widget.chatId)
        .listen((note) {
          if (!mounted) return;
          notify(context, context.tr.chat.keptNMemories(n: note.kept));
        });
  }

  @override
  void dispose() {
    _railDrawer.dispose();
    _surfaceScroll.dispose();
    _memoryNotes?.cancel();
    super.dispose();
  }

  /// Asks whether to keep or delete an expired temporary chat; the sweep
  /// handles unopened ones silently.
  Future<void> _checkExpiry(BuildContext context, ChatState state) =>
      checkChatExpiry(context, widget.chatId, state);

  @override
  Widget build(BuildContext context) {
    ref.watch(chatSessionProvider(widget.chatId));
    final on = ref.watch(deviceChatProvider(widget.chatId));
    final model = ref.watch(on.model);
    final driver = ref.watch(on.driver);
    return ListenableBuilder(
      listenable: Listenable.merge([model, _session.find]),
      builder: (context, _) {
        final surface = model.state;
        final view = surface.view;
        final facts = surface.facts;
        final chat = view.chat;
        if (chat == null) return const _Waiting();
        if (facts.runsHere && _expiryChecked != widget.chatId) {
          _expiryChecked = widget.chatId;
          _checkExpiry(context, chat.state);
        }
        // The keys go with the bar: a closed find holds none.
        if (!_session.find.open) _findKeys.clear();
        return _page(
          context,
          chat: chat,
          view: view,
          // An edit, a regenerate or a reaction is a turn, which an imported
          // chat refuses until it is enabled.
          editing: chat.state.imported ? null : driver,
          whenEmpty: facts.runsHere
              ? _EmptyChat(project: chat.state.project, controller: _controller)
              // Still crossing, rather than a chat with nothing in it yet.
              : facts.progress != null
              ? const Center(child: CircularProgressIndicator())
              : Center(child: Text(context.tr.chat.noMessagesYet)),
          banner: ChatStrip(chatId: widget.chatId),
          bottom: _session.find.open
              ? _findSlot(view, driver, _findBar(chat, view))
              : _turnBar(view: view, driver: driver),
        );
      },
    );
  }

  /// The chat, however it is read, with [banner] above and [bottom] answering
  /// the turn.
  Widget _page(
    BuildContext context, {
    required Chat chat,
    required ChatViewState view,
    required Widget whenEmpty,
    required Widget bottom,
    TurnDriver? editing,
    Widget? banner,
  }) {
    final lines = _details(chat.state);
    final barHeight = _barHeight(context, lines.length);
    final speechReady = ref.watch(speechReadyProvider);
    final reading = ref.watch(readAloudProvider);
    final title = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Held to the height the bar counted for it, the way a detail line
          // is.
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(_titleHeight),
            child: Text(chat.state.title.titled(context.tr)),
          ),
          ...lines,
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(
        leading: SidePanelButton.leadingOf(context),
        titleSpacing: 0,
        toolbarHeight: barHeight,
        title: InkWell(
          onTap: () => openChatSettings(context, widget.chatId),
          // Fills the bar between leading and actions so the whole strip
          // opens the chat's settings, not just the text.
          child: SizedBox(
            height: barHeight,
            width: double.infinity,
            child: Align(alignment: Alignment.centerLeft, child: title),
          ),
        ),
        actions: [
          if (view.isRunning)
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
          _ChatTitleActions(
            chatId: widget.chatId,
            railDrawer: _railDrawer,
            find: _session.find,
          ),
        ],
      ),
      body: ConversationView(
        key: _conversation,
        chatId: widget.chatId,
        banner: banner,
        bottom: bottom,
        railDrawer: _railDrawer,
        whenEmpty: whenEmpty,
        message: (row, steerKey) => _message(
          row,
          view,
          editing,
          steerKey,
          speechReady: speechReady,
          reading: reading,
        ),
      ),
    );
  }

  /// What [message] draws for the open find: the query for every message, and
  /// for the one holding the picked match, which bubble it is in and its
  /// ordinal there.
  FindQuery? _findQueryFor(Message message) {
    final find = _session.find;
    if (!find.open) return null;
    final current = _currentMatch;
    if (current != null && current.messageId == message.id) {
      return FindQuery(
        query: find.query,
        bubble: current.bubble,
        active: current.ordinal,
      );
    }
    return FindQuery(query: find.query);
  }

  /// The match the bar has picked out, where the matches still hold it.
  FindMatch? get _currentMatch {
    final current = _session.find.current;
    if (current < 0 || current >= _findMatches.length) return null;
    return _findMatches[current];
  }

  /// [chat]'s matches for the open query, recomputed when the chat or the
  /// query moves. A reply still arriving is searched again when it ends rather
  /// than on each token, so the list is the same while it grows and the whole
  /// conversation is not walked a hundred times a second. A match the reader
  /// was on is kept where it survives the change.
  List<FindMatch> _matches(Chat chat, {required bool running}) {
    final query = _session.find.query;
    final cached = _findChat;
    final sameQuery =
        cached != null &&
        query == _findQuery &&
        chat.state.id == cached.state.id;
    String lastId(Chat c) => c.messages.isEmpty ? "" : c.messages.last.id;
    final same =
        sameQuery &&
        chat.messages.length == cached.messages.length &&
        lastId(chat) == lastId(cached) &&
        (running || identical(chat, cached));
    if (same) return _findMatches;
    final previous = _currentMatch;
    if (cached == null || chat.state.id != cached.state.id) _findKeys.clear();
    _findChat = chat;
    _findQuery = query;
    _findMatches = findInChat(
      chat,
      query,
      catalog: ref.read(activityCatalogProvider),
      reader: _reader,
      drawn: _session.find.drawn,
      tr: context.tr,
    );
    if (_session.find.open && sameQuery && previous != null) {
      final at = _findMatches.indexWhere(previous.sameAs);
      final next = at >= 0
          ? at
          : _findMatches.isEmpty
          ? -1
          : _session.find.current.clamp(0, _findMatches.length - 1);
      final find = _session.find;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_session.find, find) && find.open) {
          find.setCurrent(next);
        }
      });
    }
    return _findMatches;
  }

  /// The first match in [matches] at or after the message at the top of the
  /// view, wrapping to the first where none follows it.
  int _firstMatchFrom(List<FindMatch> matches, Chat chat, String? top) {
    if (top == null) return 0;
    final order = {
      for (final (i, message) in chat.messages.indexed) message.id: i,
    };
    final from = order[top] ?? 0;
    final at = matches.indexWhere((m) => (order[m.messageId] ?? 0) >= from);
    return at < 0 ? 0 : at;
  }

  GlobalKey _findKey(String messageId) =>
      _findKeys.putIfAbsent(messageId, GlobalKey.new);

  void _revealFind(FindMatch match) =>
      _conversation.currentState?.revealMessage(
        match.messageId,
        within: match.within,
        highlight: _findKey(match.messageId),
      );

  /// Picks the match at or after the top of the view, and goes to it.
  void _pickFromTop(Chat chat, List<FindMatch> matches) {
    final at = _firstMatchFrom(
      matches,
      chat,
      _conversation.currentState?.topMessageId,
    );
    _session.find.setCurrent(at);
    _revealFind(matches[at]);
  }

  /// Picks the match at or after the top of the view, where a query just
  /// typed or a bar reopened has none yet.
  void _settleFind(Chat chat) {
    final find = _session.find;
    bool waiting() =>
        mounted &&
        identical(_session.find, find) &&
        find.open &&
        find.current < 0 &&
        _findMatches.isNotEmpty;
    if (!waiting()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (waiting()) _pickFromTop(chat, _findMatches);
    });
  }

  void _onFindQuery(String text, Chat chat, ChatViewState view) {
    final find = _session.find;
    find.setQuery(text);
    final matches = _matches(chat, running: view.isRunning);
    if (matches.isEmpty) {
      find.setCurrent(-1);
      return;
    }
    _pickFromTop(chat, matches);
  }

  void _stepFind(int by, Chat chat, ChatViewState view) {
    final find = _session.find;
    final matches = _matches(chat, running: view.isRunning);
    if (matches.isEmpty) return;
    final before = _currentMatch;
    by > 0 ? find.next(matches.length) : find.previous(matches.length);
    final next = _currentMatch;
    if (next == null) return;
    if (before != null && before.messageId == next.messageId) {
      // Another occurrence in the same message: its row stays where it is,
      // and the occurrence itself comes into view — while that row is still
      // built, which scrolling away from it ends.
      final highlight = _findKey(next.messageId);
      if (highlight.currentContext != null) {
        _conversation.currentState?.revealHighlight(highlight);
        return;
      }
    }
    _revealFind(next);
  }

  /// The find bar, in the composer's slot.
  Widget _findBar(Chat chat, ChatViewState view) {
    final matches = _matches(chat, running: view.isRunning);
    _settleFind(chat);
    return FindBar(
      find: _session.find,
      matches: matches.length,
      onQuery: (text) => _onFindQuery(text, chat, view),
      onNext: () => _stepFind(1, chat, view),
      onPrevious: () => _stepFind(-1, chat, view),
    );
  }

  /// What the turn is doing, above whatever stands in the composer's slot: an
  /// approval, a waiting question or what is running stays in reach there.
  /// The strips scroll as one when they and [below] outgrow the height
  /// `ReadableColumn` allows them, [below] staying pinned under them.
  Widget _over(ChatViewState view, TurnDriver driver, Widget below) {
    // Read above the Scaffold, which takes the bottom inset out of what it
    // lays out.
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Scrollbar(
            controller: _surfaceScroll,
            child: SingleChildScrollView(
              controller: _surfaceScroll,
              primary: false,
              child: TurnSurface(
                view: view,
                notifier: driver,
                onWithdrawn: _model.restore,
                keyboardUp: keyboardUp,
              ),
            ),
          ),
        ),
        below,
      ],
    );
  }

  /// The find bar in the composer's slot, with the turn's surface over it
  /// where the composer would have had one.
  Widget _findSlot(ChatViewState view, TurnDriver? driver, Widget bar) {
    if (driver == null || view.chat?.state.imported == true) {
      return _readAloud(bar);
    }
    return _over(view, driver, bar);
  }

  /// The read aloud bar in the slot under a turn's surface, where a chat has no
  /// turn surface to carry it — imported, or read from a device that is not
  /// running it — whose messages can still be read out.
  Widget _readAloud(Widget below) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [const ReadAloudBar(), below],
  );

  /// What a running turn puts on screen; a question takes the composer's
  /// place, waiting on an answer.
  Widget _turnBar({required ChatViewState view, required TurnDriver? driver}) {
    final slot = _session.slot(
      WidgetReader(ref),
      view,
      driver,
      say: _say,
      openVoice: () {
        if (mounted) openVoice(context, ref, widget.chatId);
      },
      sent: () => _conversation.currentState?.follow(),
    );
    Widget over(Widget below) => _over(view, driver!, below);
    // Voice mode stands where the composer does, and under a question, which
    // is answered on screen either way. Whatever else stands there, a session
    // that is on can be ended.
    final seat = ref.watch(voiceSeatProvider);
    final dock = seat != null && seat.state.chatId == widget.chatId
        ? VoiceDock(seated: seat, compact: slot is ComposerAnswering)
        : null;
    Widget docked(Widget child) => DockRise(dock: dock, child: child);
    return switch (slot) {
      ComposerReady(:final binding) => over(
        docked(Composer(key: _composer, model: _model, binding: binding)),
      ),
      ComposerAnswering() => over(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TurnQuestions(view: view, notifier: driver!),
            docked(const SizedBox.shrink()),
          ],
        ),
      ),
      ComposerImported() => _readAloud(
        docked(ImportedBar(chat: view.chat!.state)),
      ),
      ComposerViewOnly() ||
      ComposerStarting() => _readAloud(docked(const ViewOnlyBar())),
    };
  }

  /// A passage being answered, into the composer or the controller while a
  /// question stands.
  void _reply(ComposerEmbed quote) {
    final composer = _composer.currentState;
    composer == null ? _controller.append(quote) : composer.embed(quote);
  }

  Widget _message(
    MessageRow row,
    ChatViewState view,
    TurnDriver? editing,
    GlobalKey Function(String id) steerKey, {
    required bool speechReady,
    required String? reading,
  }) {
    final MessageRow(:message, :last, :reactions) = row;
    return MessageBubble(
      chatId: widget.chatId,
      message: message,
      avatar: row.face(WidgetReader(ref), project: view.chat?.state.project),
      moment: row.moment(view, editing),
      latest: last,
      onReply: (quote) => _reply(QuoteEmbed(quote)),
      reactions: reactions,
      actions: MessageActions.of(row, view, editing),
      onSpeak: speechReady && message.hasText
          ? () => readAloud(context, ref, message.id, message.finalText)
          : null,
      isSpeaking: reading == message.id,
      steerKey: steerKey,
      inserts: row.inserts,
      find: _findQueryFor(message),
      // One key, on the bubble holding the picked occurrence: the only one
      // anything looks up.
      findKey: _currentMatch?.messageId == message.id
          ? _findKey(message.id)
          : null,
    );
  }

  /// What the bar says under the title, one line each; [_barHeight] counts
  /// these, so a line added here is one it makes room for.
  List<Widget> _details(ChatState state) {
    // Every chat is in a project, so naming the default one says nothing.
    // A built-in's directory name is read as its label, not its path.
    final project = homeProject(state.project) != null
        ? _TitleLine(text: projectName(context.tr, state.project))
        : null;
    final expiresAt = state.tempTtlExpiresAt;
    return [
      // The countdown shares the project's line, held to the bar's right edge.
      if (expiresAt != null)
        Row(
          children: [
            ?project,
            const Spacer(),
            _TtlLine(expiresAt: expiresAt),
          ],
        )
      else
        ?project,
      if (state.pinned)
        _TitleLine(icon: Icons.push_pin, text: context.tr.shell.pinned),
    ];
  }

  static const _titleHeight = 28.0;

  /// Tall enough for the title and detail lines, with Material's toolbar as
  /// the floor.
  double _barHeight(BuildContext context, int details) {
    final scaler = MediaQuery.textScalerOf(context);
    final lines =
        scaler.scale(_titleHeight) + details * scaler.scale(_TitleLine.height);
    return math.max(kToolbarHeight, lines);
  }
}

/// The chat title bar's own actions: the chapters, the plan with its progress,
/// find. Buttons where the bar has room for them, else folded into one menu
/// with the same labels and order. What is running stays outside this.
class _ChatTitleActions extends ConsumerWidget {
  const _ChatTitleActions({
    required this.chatId,
    required this.railDrawer,
    required this.find,
  });

  final String chatId;
  final EdgeDrawerController railDrawer;
  final ChatFind find;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chapters = ref.watch(
      appSettingsProvider.select((s) => s.showChapterRailButton),
    );
    final plan = planItem(context, ref, chatId);
    final tr = context.tr;
    return ListenableBuilder(
      listenable: railDrawer,
      builder: (context, _) {
        // Too narrow for the bar's actions beside the title: they fold into
        // one menu.
        final compact = MediaQuery.sizeOf(context).width < compactWidth;
        return PageAction.overflow(
          spread: !compact,
          items: [
            // The rail is only offered where it is closed into a drawer, which
            // it attaches to on being built.
            if (chapters && railDrawer.attached)
              PageMenuItem(
                label: tr.view.chapters,
                icon: Icons.bookmarks_outlined,
                onSelected: railDrawer.toggle,
              ),
            ?plan,
            PageMenuItem(
              label: tr.chat.findInConversation,
              icon: Icons.search,
              onSelected: find.toggle,
            ),
          ],
        ).build(context);
      },
    );
  }
}

/// One line under the chat's title: the project, the pin, or the countdown.
class _TitleLine extends StatelessWidget {
  const _TitleLine({this.icon, required this.text});

  /// What one of these takes, which the bar uses to count lines; over
  /// `bodySmall`'s 16dp so scaled text still fits.
  static const height = 18.0;

  final IconData? icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(height),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// The hourglass and time remaining in a temporary chat's title bar, ticking
/// on its own timer.
class _TtlLine extends StatefulWidget {
  const _TtlLine({required this.expiresAt});

  final DateTime expiresAt;

  @override
  State<_TtlLine> createState() => _TtlLineState();
}

class _TtlLineState extends State<_TtlLine> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.expiresAt.difference(DateTime.now());
    return _TitleLine(
      icon: Icons.hourglass_empty,
      text: formatRemaining(remaining, context.tr),
    );
  }
}
