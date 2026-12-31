import "package:entoli_core/model/chat_repository.dart"
    show ChatRepository, RemoteWriteFailed;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/transcript/reader.dart";

import "../../providers.dart";

sealed class ScopeAddress {
  const ScopeAddress(this.origin);

  final SettingsOrigin origin;

  /// The project these settings belong to, on whichever device it is; the
  /// app's level is that device's default project's.
  ProjectRef get ref => (device: origin.deviceId, project: project);

  String? get project => null;
}

final class AppAddress extends ScopeAddress {
  const AppAddress([super.origin = SettingsOrigin.here]);
}

final class ProjectAddress extends ScopeAddress {
  const ProjectAddress(
    this.project, {
    SettingsOrigin origin = SettingsOrigin.here,
  }) : super(origin);

  /// Null is the default project.
  @override
  final String? project;
}

/// A chat's settings as its page holds them until Save: [document] is the
/// draft's `meta.json`, [project]'s level above it, and [onChange] is told of
/// each change written to it.
///
/// [origin] is the device the chat runs on: what its project and the app
/// above it answer from, and where a Save goes.
final class ChatAddress extends ScopeAddress {
  const ChatAddress(
    this.document, {
    required this.project,
    required SettingsOrigin origin,
    required this.onChange,
  }) : super(origin);

  final SettingsDocument document;
  @override
  final String? project;
  final void Function() onChange;
}

/// One level of the page being built; what it inherits is the repository's
/// chain from it. Every level of one chain is on the same device, [origin].
sealed class SettingsScope {
  SettingsScope(this.repo, this.origin);

  final SettingsRepo repo;

  final SettingsOrigin origin;

  SettingScope get level;

  String? get project => null;

  /// This level at the device whose settings the page being built is about.
  /// A chat's names no chat: its level reads the draft, not a document.
  SettingAddress get address => SettingAddress(origin, level, project: project);

  SettingsScope get root => parent?.root ?? this;

  SettingsScope? get parent;

  /// Whether [setting] may be changed here: a paired device's own value is
  /// drawn, and only that device can change it.
  bool writable(Setting setting) =>
      origin.isHere || setting.reach != SettingReach.thisDevice;

  T? own<T extends Object>(Setting<T> setting) => repo.own(setting, address);

  /// The level this one follows for [setting] while it holds nothing, null
  /// at the top for it: the repository's chain, so pages and turns inherit
  /// by one rule.
  SettingAddress? above(Setting setting) => repo.above(setting, address);

  T? inherited<T extends Object>(Setting<T> setting) =>
      repo.inherited(setting, address);

  T? resolve<T extends Object>(Setting<T> setting) =>
      repo.resolve(setting, address);

  /// Whether unset is offered for [setting] here: where a level above
  /// carries it, or where the key has no fallback even at the top. A control
  /// then stands where the level above does, with a reset back to it once
  /// this level picks.
  bool offersUnset(Setting setting) =>
      above(setting) != null || setting is! DefaultedSetting;

  T? shown<T extends Object>(Setting<T> setting) =>
      offersUnset(setting) ? own(setting) : resolve(setting);

  /// Whether a reset here would change anything: the level holds a value
  /// and, at the top for [setting], one other than the default. Below the
  /// top a value equal to the level above's is still offered one, since it
  /// stops following that level. A value only its own device changes has
  /// none here, as nothing is offered for it.
  bool offersReset(Setting setting) {
    if (!writable(setting)) return false;
    final held = own(setting);
    if (held == null) return false;
    if (above(setting) != null) return true;
    return setting is! DefaultedSetting || held != setting.fallback;
  }

  Future<void> write<T extends Object>(Setting<T> setting, T? value) =>
      writeAll({setting: value});

  /// Sets each of [values] here in one write, so a pair is never half
  /// written. Throws where the device refused one, with its reason.
  Future<void> writeAll(Map<Setting, Object?> values) async {
    if (await repo.putAll(values, address) case final reason?) {
      throw RemoteWriteFailed(reason);
    }
  }
}

/// The app's `settings.json`, the top of every chain.
final class AppScope extends SettingsScope {
  AppScope(super.repo, super.origin);

  @override
  SettingScope get level => SettingScope.app;

  @override
  SettingsScope? get parent => null;
}

/// A project's `project.json`, over the app's. What only projects and chats
/// hold — the sandbox, the rules — a project other than the default inherits
/// from the default project's ([SettingsRepo.inherited]).
final class ProjectScope extends SettingsScope {
  ProjectScope(
    super.repo,
    super.origin,
    this.project,
    this.parent, {
    this.chats,
  });

  /// Null is the default project.
  @override
  final String? project;

  @override
  final AppScope parent;

  /// Where this device's own project is written, in the project's turn; null
  /// for a paired device's.
  final ChatRepository? chats;

  @override
  SettingScope get level => SettingScope.project;

  @override
  Future<void> writeAll(Map<Setting, Object?> values) async {
    final chats = this.chats;
    if (chats == null) return super.writeAll(values);
    if (await chats.putProjectSettings(project, values) case final reason?) {
      throw RemoteWriteFailed(reason);
    }
  }
}

/// A chat's `meta.json` as it is being edited: written here as the page
/// changes it, and saved whole by the page's Save.
final class ChatScope extends SettingsScope {
  ChatScope(this._document, this.parent, {required this.onChange})
    : super(parent.repo, parent.origin);

  final SettingsDocument _document;

  final void Function() onChange;

  @override
  String? get project => parent.project;

  @override
  SettingScope get level => SettingScope.chat;

  @override
  final ProjectScope parent;

  /// The draft's own values, which are this page's unsaved edits; what the
  /// device being away means is the declaration's, as at every level.
  @override
  T? own<T extends Object>(Setting<T> setting) =>
      repo.answerAt(setting, address) == null ? null : _document.read(setting);

  @override
  T? resolve<T extends Object>(Setting<T> setting) =>
      switch (repo.answerAt(setting, address)) {
        null => SettingsRepo.fallbackOf(setting),
        _ => _document.read(setting) ?? inherited(setting),
      };

  @override
  Future<void> writeAll(Map<Setting, Object?> values) {
    _document.setAll(values);
    onChange();
    return Future.value();
  }
}

/// Watches what [at]'s document answers from, so a page over a paired
/// device's settings is redrawn when its copy of them changes.
void _watch(
  SettingReader reader,
  SettingsOrigin origin,
  SettingScope scope, {
  String? project,
}) {
  if (origin.isHere) {
    // This device's documents are the notifiers', which watch them.
    switch (scope) {
      case SettingScope.app:
        reader.watch(appSettingsProvider);
      case SettingScope.project:
        reader.watch(projectSettingsProvider(project));
      case SettingScope.chat:
        break;
    }
    return;
  }
  reader.watch(
    documentChangedProvider(SettingAddress(origin, scope, project: project)),
  );
}

/// The device [at] reads from on the page being built: an address naming
/// this device inside a paired device's settings page means that device's
/// (`pairedSettingsOriginProvider`).
SettingsOrigin originAt(SettingReader reader, ScopeAddress at) {
  final device = reader.watch(pairedSettingsOriginProvider);
  return at.origin.isHere ? device : at.origin;
}

SettingsScope scopeAt(SettingReader reader, ScopeAddress at) {
  final origin = originAt(reader, at);
  return switch (at) {
    AppAddress() => _appScope(reader, origin),
    ProjectAddress(:final project) => _projectScope(reader, origin, project),
    ChatAddress(:final document, :final project, :final onChange) => ChatScope(
      document,
      _projectScope(reader, origin, project),
      onChange: onChange,
    ),
  };
}

AppScope _appScope(SettingReader reader, SettingsOrigin origin) {
  _watch(reader, origin, SettingScope.app);
  return AppScope(reader.read(settingsRepoProvider), origin);
}

ProjectScope _projectScope(
  SettingReader reader,
  SettingsOrigin origin,
  String? project,
) {
  final app = _appScope(reader, origin);
  _watch(reader, origin, SettingScope.project, project: project);
  // What only projects hold, a project inherits from the default's.
  if (project != null) _watch(reader, origin, SettingScope.project);
  return ProjectScope(
    reader.read(settingsRepoProvider),
    origin,
    project,
    app,
    chats: origin.isHere ? reader.read(chatRepositoryProvider) : null,
  );
}
