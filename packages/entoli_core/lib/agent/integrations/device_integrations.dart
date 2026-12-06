import "dart:async";
import "dart:convert";

import "../../model/app_secrets.dart";
import "../../model/config.dart";
import "../../model/documents.dart" show RenameWriter;
import "../../model/log.dart" show logFailure;
import "integration.dart";

/// One of the device's integrations as it stands: whether the user switched
/// it on here, and what the system says about it now. A sub-integration's
/// names its parent's, and is live only while that is.
class IntegrationState {
  IntegrationState({
    required this.integration,
    required this.switched,
    required this.access,
    this.parent,
  });

  final Integration integration;
  final bool switched;
  final IntegrationAccess access;
  final IntegrationState? parent;

  /// What a turn is handed: switched on and granted, and so is every
  /// integration above it.
  bool get live =>
      switched && access == IntegrationAccess.granted && (parent?.live ?? true);

  /// Switched on here, and the permission taken back in the system's
  /// settings since.
  bool get revoked => switched && access != IntegrationAccess.granted;

  /// What an agent may ask the user to switch on: not live, and neither it
  /// nor anything above it restricted, which the user cannot allow here.
  bool get switchable =>
      !live &&
      access != IntegrationAccess.restricted &&
      (parent == null || parent!.live || parent!.switchable);
}

/// The integrations this device implements, which of them the user
/// switched on here, and what was filled in for those with settings. Both
/// are `<dataDir>/integrations.json`, one of the machine-local files: a
/// backup leaves it out and sync never carries it, since what a device lets
/// the agent reach is that device's to say. A secret field is in [AppSecrets]
/// instead, out of backups too.
///
/// A switch is the app's own and the system's permission is the platform's,
/// and a turn is handed an integration only where both say yes: the
/// permission may have been granted for some other reason, and taken back in
/// the system's settings since.
class DeviceIntegrations {
  DeviceIntegrations(this._config, this.all, {this._secrets})
    : _write = RenameWriter(_config.fs);

  final AppConfig _config;
  final AppSecrets? _secrets;
  final RenameWriter _write;

  /// The only writer of the file, so it is read once and kept.
  Future<_File>? _file;

  /// Changes one at a time, so two flipped at once do not each write back
  /// what the other had not seen.
  Future<void> _queue = Future.value();

  final List<Integration> all;

  /// Every integration with its switch and the system's word, each before
  /// its sub-integrations. One the device turns out not to have is left
  /// out, and so is everything under it, which is not asked. Each level's
  /// platforms are asked at once.
  Future<List<IntegrationState>> states() async {
    if (all.isEmpty) return const [];
    final switched = (await _read()).on;
    Future<List<IntegrationState>> below(
      List<Integration> level,
      IntegrationState? parent,
    ) async {
      final answers = await Future.wait(level.map(_stand));
      final states = <IntegrationState>[];
      for (final (i, integration) in level.indexed) {
        final access = answers[i];
        if (access == null) continue;
        final state = IntegrationState(
          integration: integration,
          switched: switched.contains(integration.kind.id),
          access: access,
          parent: parent,
        );
        states
          ..add(state)
          ..addAll(await below(integration.children, state));
      }
      return states;
    }

    return below(all, null);
  }

  /// What the system says of [integration], or null where the device does
  /// not have it.
  static Future<IntegrationAccess?> _stand(Integration integration) async {
    try {
      if (!await integration.available()) return null;
    } catch (e) {
      logFailure(
        "integrations",
        "${integration.kind.id} availability check failed",
        e,
      );
      return null;
    }
    return accessOf(integration);
  }

  /// What the system says of [integration]. A platform that fails to answer
  /// has granted nothing.
  static Future<IntegrationAccess> accessOf(Integration integration) async {
    try {
      return await integration.access();
    } catch (e) {
      logFailure(
        "integrations",
        "${integration.kind.id} access check failed",
        e,
      );
      return IntegrationAccess.denied;
    }
  }

  /// Switches [integration] on, and every integration above it that is
  /// off, the topmost first, asking the system where it has not been asked.
  /// Each stays off unless access is granted, and the first refusal stops
  /// the rest: the answer names which integration answered, so the caller
  /// can say what to do about a refusal.
  Future<SwitchAnswer> switchOn(Integration integration) async {
    final states = {
      for (final state in await this.states()) state.integration: state,
    };
    final lineage = [
      for (var s = states[integration]; s != null; s = s.parent) s.integration,
    ].reversed;
    final switched = <Integration>[];
    for (final next in lineage.isEmpty ? [integration] : lineage) {
      final state = states[next];
      if (state != null &&
          state.switched &&
          state.access == IntegrationAccess.granted) {
        continue;
      }
      final access = await _switchOnAlone(next);
      if (access != IntegrationAccess.granted) {
        return SwitchAnswer(next, access, switched);
      }
      switched.add(next);
    }
    return SwitchAnswer(integration, IntegrationAccess.granted, switched);
  }

  /// Switches [integration] on alone, asking the system first where it has
  /// not been asked; stays off unless access is granted.
  Future<IntegrationAccess> _switchOnAlone(Integration integration) async {
    var access = await accessOf(integration);
    if (access == IntegrationAccess.notAsked) {
      access = await integration.requestAccess();
    }
    if (access == IntegrationAccess.granted) {
      await _set(integration.kind.id, on: true);
    }
    return access;
  }

  /// Switches [integration] off. Its sub-integrations keep their switches,
  /// idle until it is on again.
  Future<void> switchOff(Integration integration) =>
      _set(integration.kind.id, on: false);

  /// Saves [values] as [integration]'s settings once it has put them to
  /// work, throwing what it said where they do not.
  Future<void> saveSettings(
    Integration integration,
    SettingsDocument values,
  ) async {
    await integration.checkSettings(values);
    await _change((file) async {
      final id = integration.kind.id;
      final plain = values.copy();
      final secrets = <String, String?>{};
      for (final field in integration.fields.where((f) => f.secret)) {
        secrets["$id.${field.key}"] = values.read(field.setting) as String?;
        plain.set(field.setting, null);
      }
      await _secrets?.setIntegrationSecrets(secrets);
      if (plain.isEmpty) {
        file.settings.remove(id);
      } else {
        file.settings[id] = plain.toJson();
      }
      integration.settings = values.copy();
      return true;
    });
  }

  Future<_File> _read() => _file ??= () async {
    final file = _File({}, {});
    try {
      final disk = _config.fs.file(_config.integrationsFile);
      if (disk.existsSync()) {
        final json = jsonDecode(await disk.readAsString()) as Map;
        file.on.addAll((json["on"] as List? ?? const []).cast<String>());
        for (final MapEntry(:key, :value)
            in (json["settings"] as Map? ?? const {}).entries) {
          file.settings[key as String] = (value as Map).cast<String, Object?>();
        }
      }
    } catch (e) {
      logFailure("integrations", "the integrations file could not be read", e);
    }
    void configure(List<Integration> level) {
      for (final integration in level) {
        if (integration.fields.isNotEmpty) {
          final id = integration.kind.id;
          final values = SettingsDocument(json: file.settings[id], root: true);
          for (final field in integration.fields.where((f) => f.secret)) {
            final secret = _secrets?.integrationSecret("$id.${field.key}");
            values.set(field.setting as Setting<String>, secret);
          }
          integration.settings = values;
        }
        configure(integration.children);
      }
    }

    configure(all);
    return file;
  }();

  Future<void> _set(String id, {required bool on}) =>
      _change((file) async => on ? file.on.add(id) : file.on.remove(id));

  /// Applies [change] to the file and writes it where it says it changed
  /// something, one change at a time.
  Future<void> _change(Future<bool> Function(_File file) change) {
    final next = _queue.then((_) async {
      final file = await _read();
      if (!await change(file)) return;
      await _write.write(
        _config.integrationsFile,
        jsonEncode({
          "on": file.on.toList()..sort(),
          if (file.settings.isNotEmpty) "settings": file.settings,
        }),
      );
    });
    _queue = next.catchError((_) {});
    return next;
  }
}

/// What `integrations.json` holds: the switches, and each integration's
/// settings but its secrets.
class _File {
  _File(this.on, this.settings);

  final Set<String> on;
  final Map<String, Map<String, Object?>> settings;
}

/// What switching an integration on came to: the system's word, which
/// integration said it — the one asked for, or one above it that had to be
/// switched on first — and which were switched on on the way.
class SwitchAnswer {
  const SwitchAnswer(this.integration, this.access, [this.switched = const []]);

  final Integration integration;
  final IntegrationAccess access;

  /// The integrations this switched on that were off, the topmost first.
  final List<Integration> switched;

  bool get granted => access == IntegrationAccess.granted;
}
