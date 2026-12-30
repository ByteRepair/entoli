import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";

import "../project_groups.dart";

/// Where a sidebar row's chat lives and who owns it.
enum SidebarOrigin {
  /// This device's own chat.
  local,

  /// A paired device's chat, read from there.
  mirrored,

  /// A paired device's chat whose files are kept here for when it is away.
  copy,
}

/// Everything a row draws of a chat beyond its title: the synced record's
/// flags beside the runtime facts of where it is and whether it is busy.
class SidebarChatMeta {
  const SidebarChatMeta({
    required this.pinned,
    required this.temporary,
    required this.pullRequests,
    required this.running,
    required this.waiting,
    required this.background,
    required this.browser,
    required this.keptOffline,
    required this.remote,
    required this.mutable,
    required this.openable,
    required this.done,
  });

  factory SidebarChatMeta.of(
    ChatState state, {
    required SidebarOrigin origin,
    bool running = false,
    bool waiting = false,
    bool browser = false,
    int background = 0,
    bool keptOffline = false,
    bool mutable = true,
    bool openable = true,
    bool done = false,
  }) => SidebarChatMeta(
    pinned: state.pinned,
    temporary: state.tempTtlExpiresAt != null,
    pullRequests: state.pullRequests,
    running: running,
    waiting: waiting,
    background: background,
    browser: browser,
    keptOffline: keptOffline,
    remote: origin != SidebarOrigin.local,
    mutable: mutable,
    openable: openable,
    done: done,
  );

  final bool pinned;
  final bool temporary;
  final List<PullRequest> pullRequests;

  /// The chat is busy: a turn runs, a browser tab is open, or it waits or
  /// works in the background.
  final bool running;

  /// An approval or a question waits on the user: the chat's own or a
  /// sub-agent's.
  final bool waiting;

  /// Background jobs and sub-agents running now.
  final int background;

  /// The chat's browser tab is open here.
  final bool browser;

  final bool keptOffline;

  /// A paired device's chat: its commands are its home device's.
  final bool remote;

  /// Writes can reach its owner now.
  final bool mutable;

  /// A mirror whose device is away: nothing can be written to it.
  bool get offline => !mutable;

  /// Listed without being opened: online, or kept here while away.
  final bool openable;

  /// The chat finished its work since it was last opened: the view model's
  /// mark, not the chat's.
  final bool done;

  bool get hasPullRequests => pullRequests.isNotEmpty;

  /// Its own turn is what keeps the chat busy: nothing waits on the user, no
  /// background work and no browser tab is up.
  bool get turnRunning => running && !waiting && background == 0 && !browser;

  /// [state] replaces the state-derived flags; the running facts are kept.
  SidebarChatMeta copyWith({
    ChatState? state,
    bool? running,
    bool? waiting,
    bool? browser,
    int? background,
    bool? done,
  }) => SidebarChatMeta(
    pinned: state?.pinned ?? pinned,
    temporary: state == null ? temporary : state.tempTtlExpiresAt != null,
    pullRequests: state?.pullRequests ?? pullRequests,
    running: running ?? this.running,
    waiting: waiting ?? this.waiting,
    background: background ?? this.background,
    browser: browser ?? this.browser,
    keptOffline: keptOffline,
    remote: remote,
    mutable: mutable,
    openable: openable,
    done: done ?? this.done,
  );
}

/// One chat as the sidebar holds it: the synced [state], where it lives, and
/// what its row draws. Immutable; [SidebarData] replaces the item on change.
class SidebarChat {
  const SidebarChat({
    required this.state,
    required this.origin,
    required this.meta,
    this.deviceId,
    this.sessions = const [],
  });

  factory SidebarChat.local(
    ChatState state, {
    bool running = false,
    bool waiting = false,
    bool browser = false,
    int background = 0,
    bool done = false,
  }) => SidebarChat(
    state: state,
    origin: SidebarOrigin.local,
    meta: SidebarChatMeta.of(
      state,
      origin: SidebarOrigin.local,
      running: running,
      waiting: waiting,
      browser: browser,
      background: background,
      done: done,
    ),
  );

  final ChatState state;
  final SidebarOrigin origin;

  /// The home device, null for this device's own.
  final String? deviceId;

  final SidebarChatMeta meta;

  /// The sub-sessions its agent started, newest first.
  final List<SidebarChat> sessions;

  bool get isLocal => origin == SidebarOrigin.local;

  /// The project it is in, on the device that holds it.
  ProjectRef get at => isLocal
      ? localProject(state.project)
      : (device: deviceId, project: state.project);

  /// Whether this chat is one of [group]'s, on whichever device.
  bool belongsTo(ProjectGroup group) {
    if (!isLocal && deviceId == null) return false;
    return group.holds(at);
  }

  /// When anything in the family was last touched: a sub-session at work keeps
  /// the chat that started it near the top.
  DateTime get updatedAt => sessions.fold(
    state.updatedAt,
    (newest, session) =>
        session.updatedAt.isAfter(newest) ? session.updatedAt : newest,
  );

  SidebarChat copyWith({
    ChatState? state,
    SidebarChatMeta? meta,
    List<SidebarChat>? sessions,
  }) => SidebarChat(
    state: state ?? this.state,
    origin: origin,
    deviceId: deviceId,
    meta: meta ?? this.meta,
    sessions: sessions ?? this.sessions,
  );

  SidebarChat withSessions(List<SidebarChat> sessions) =>
      copyWith(sessions: sessions);
}
