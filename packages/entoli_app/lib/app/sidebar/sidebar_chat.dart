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
    required this.keptOffline,
    required this.remote,
    required this.mutable,
    required this.offline,
    required this.openable,
  });

  factory SidebarChatMeta.of(
    ChatState state, {
    required SidebarOrigin origin,
    bool running = false,
    bool keptOffline = false,
    bool mutable = true,
    bool offline = false,
    bool openable = true,
  }) => SidebarChatMeta(
    pinned: state.pinned,
    temporary: state.tempTtlExpiresAt != null,
    pullRequests: state.pullRequests,
    running: running,
    keptOffline: keptOffline,
    remote: origin != SidebarOrigin.local,
    mutable: mutable,
    offline: offline,
    openable: openable,
  );

  final bool pinned;
  final bool temporary;
  final List<PullRequest> pullRequests;
  final bool running;
  final bool keptOffline;

  /// A paired device's chat: its commands are its home device's.
  final bool remote;

  /// Writes can reach its owner now.
  final bool mutable;

  /// A mirror whose device is away.
  final bool offline;

  /// Listed without being opened: online, or kept here while away.
  final bool openable;

  bool get hasPullRequests => pullRequests.isNotEmpty;

  SidebarChatMeta withRunning(bool running) => SidebarChatMeta(
    pinned: pinned,
    temporary: temporary,
    pullRequests: pullRequests,
    running: running,
    keptOffline: keptOffline,
    remote: remote,
    mutable: mutable,
    offline: offline,
    openable: openable,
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

  factory SidebarChat.local(ChatState state, {bool running = false}) =>
      SidebarChat(
        state: state,
        origin: SidebarOrigin.local,
        meta: SidebarChatMeta.of(
          state,
          origin: SidebarOrigin.local,
          running: running,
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

  SidebarChat copyWith({SidebarChatMeta? meta, List<SidebarChat>? sessions}) =>
      SidebarChat(
        state: state,
        origin: origin,
        deviceId: deviceId,
        meta: meta ?? this.meta,
        sessions: sessions ?? this.sessions,
      );

  SidebarChat withSessions(List<SidebarChat> sessions) =>
      copyWith(sessions: sessions);
}
