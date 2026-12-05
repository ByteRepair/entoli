import "dart:async";
import "dart:convert";

import "../../model/config.dart";
import "../../model/documents.dart" show RenameWriter;
import "../../model/log.dart" show logFailure;
import "integration.dart";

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
  Future<void> _queue = Future.value();

  final List<Integration> all;

  /// The ids switched on, whatever the system says now.
  Future<Set<String>> switchedOn() async {
    try {
      final file = _config.fs.file(_config.integrationsFile);
      if (!file.existsSync()) return const {};
      final json = jsonDecode(await file.readAsString());
      return {...(json["on"] as List).cast<String>()};
    } catch (e) {
      logFailure(
        "integrations",
        "the integration switches could not be read",
        e,
      );
      return const {};
    }
  }

  /// What a turn may reach: switched on and granted.
  Future<List<Integration>> live() async {
    final on = await switchedOn();
    final granted = await Future.wait([
      for (final integration in all)
        if (on.contains(integration.kind.id))
          _granted(integration).then((yes) => yes ? integration : null),
    ]);
    return granted.nonNulls.toList();
  }

  /// Switches [integration] on, asking the system first where it has not
  /// been asked. Stays off unless access is granted, and answers the access
  /// so the caller can say what to do about a refusal.
  Future<IntegrationAccess> switchOn(Integration integration) async {
    var access = await integration.access();
    if (access == IntegrationAccess.notAsked) {
      access = await integration.requestAccess();
    }
    if (access == IntegrationAccess.granted) {
      await _change((on) => on..add(integration.kind.id));
    }
    return access;
  }

  Future<void> switchOff(Integration integration) =>
      _change((on) => on..remove(integration.kind.id));

  /// A read, an edit and a write in one queue, so two switches flipped at
  /// once do not each write back what the other had not seen.
  Future<void> _change(Set<String> Function(Set<String> on) edit) {
    final next = _queue.then((_) async {
      final on = edit({...await switchedOn()});
      await _write.write(
        _config.integrationsFile,
        jsonEncode({"on": on.toList()..sort()}),
      );
    });
    _queue = next.catchError((_) {});
    return next;
  }

  /// A platform that fails to answer has not granted anything.
  static Future<bool> _granted(Integration integration) async {
    try {
      return await integration.access() == IntegrationAccess.granted;
    } catch (e) {
      logFailure(
        "integrations",
        "${integration.kind.id} access check failed",
        e,
      );
      return false;
    }
  }
}
