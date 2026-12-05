import "dart:async";
import "dart:convert";

import "../../model/config.dart";
import "../../model/documents.dart" show RenameWriter;
import "../../model/log.dart" show logFailure;
import "integration.dart";

/// One of the device's integrations as it stands: whether the user switched
/// it on here, and what the system says about it now.
class IntegrationState {
  const IntegrationState({
    required this.integration,
    required this.switched,
    required this.access,
  });

  final Integration integration;
  final bool switched;
  final IntegrationAccess access;

  /// What a turn is handed: switched on, and granted.
  bool get live => switched && access == IntegrationAccess.granted;

  /// Switched on here, and the permission taken back in the system's
  /// settings since.
  bool get revoked => switched && access != IntegrationAccess.granted;

  /// What an agent may ask the user to switch on: not live, and not
  /// restricted, which the user cannot allow here.
  bool get switchable => !live && access != IntegrationAccess.restricted;
}

/// The integrations this device implements, and which of them the user
/// switched on here. The switches are `<dataDir>/integrations.json`, one of
/// the machine-local files: a backup leaves it out and sync never carries
/// it, since what a device lets the agent reach is that device's to say.
///
/// A switch is the app's own and the system's permission is the platform's,
/// and a turn is handed an integration only where both say yes: the
/// permission may have been granted for some other reason, and taken back in
/// the system's settings since.
class DeviceIntegrations {
  DeviceIntegrations(this._config, this.all)
    : _write = RenameWriter(_config.fs);

  final AppConfig _config;
  final RenameWriter _write;

  /// The only writer of the file, so it is read once and kept.
  Future<Set<String>>? _switched;

  /// Changes one at a time, so two flipped at once do not each write back
  /// what the other had not seen.
  Future<void> _queue = Future.value();

  final List<Integration> all;

  /// Every integration with its switch and the system's word, asked of each
  /// platform at once.
  Future<List<IntegrationState>> states() async {
    if (all.isEmpty) return const [];
    final switched = await _switchedOn();
    final access = await Future.wait(all.map(accessOf));
    return [
      for (var i = 0; i < all.length; i++)
        IntegrationState(
          integration: all[i],
          switched: switched.contains(all[i].kind.id),
          access: access[i],
        ),
    ];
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

  /// Switches [integration] on, asking the system first where it has not
  /// been asked. Stays off unless access is granted, and answers the access
  /// so the caller can say what to do about a refusal.
  Future<IntegrationAccess> switchOn(Integration integration) async {
    var access = await accessOf(integration);
    if (access == IntegrationAccess.notAsked) {
      access = await integration.requestAccess();
    }
    if (access == IntegrationAccess.granted) {
      await _set(integration.kind.id, on: true);
    }
    return access;
  }

  Future<void> switchOff(Integration integration) =>
      _set(integration.kind.id, on: false);

  Future<Set<String>> _switchedOn() => _switched ??= _read();

  Future<Set<String>> _read() async {
    try {
      final file = _config.fs.file(_config.integrationsFile);
      if (!file.existsSync()) return {};
      final json = jsonDecode(await file.readAsString());
      return {...(json["on"] as List).cast<String>()};
    } catch (e) {
      logFailure(
        "integrations",
        "the integration switches could not be read",
        e,
      );
      return {};
    }
  }

  Future<void> _set(String id, {required bool on}) {
    final next = _queue.then((_) async {
      final switched = await _switchedOn();
      final changed = on ? switched.add(id) : switched.remove(id);
      if (!changed) return;
      await _write.write(
        _config.integrationsFile,
        jsonEncode({"on": switched.toList()..sort()}),
      );
    });
    _queue = next.catchError((_) {});
    return next;
  }
}
