import "dart:async";
import "dart:convert";

import "../../model/config.dart";
import "../../model/documents.dart" show RenameWriter;
import "../../model/log.dart" show logFailure;
import "integration.dart";

/// One of the device's integrations as it stands: whether the user switched
/// it on here, what the system says about it now, and the same of its
/// sub-integrations, which are live only while it is.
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

  /// Its sub-integrations' states, filled by [DeviceIntegrations.states].
  final List<IntegrationState> children = [];

  /// This state and every one under it, each before its children.
  Iterable<IntegrationState> get tree sync* {
    yield this;
    for (final child in children) {
      yield* child.tree;
    }
  }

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

  /// Every integration and sub-integration this device implements, each
  /// before its children.
  Iterable<Integration> get every sync* {
    Iterable<Integration> below(Integration integration) sync* {
      yield integration;
      for (final child in integration.children) {
        yield* below(child);
      }
    }

    for (final integration in all) {
      yield* below(integration);
    }
  }

  /// Every integration with its switch and the system's word, asked of each
  /// platform at once: the top-level ones, their sub-integrations under
  /// them. One the device turns out not to have is left out, and so is
  /// everything under it.
  Future<List<IntegrationState>> states() async {
    if (all.isEmpty) return const [];
    final switched = await _switchedOn();
    final every = this.every.toList();
    final answers = await Future.wait([
      for (final integration in every) _stand(integration),
    ]);
    final standing = {
      for (var i = 0; i < every.length; i++) every[i]: answers[i],
    };
    IntegrationState? stateOf(
      Integration integration,
      IntegrationState? parent,
    ) {
      final access = standing[integration];
      if (access == null) return null;
      final state = IntegrationState(
        integration: integration,
        switched: switched.contains(integration.kind.id),
        access: access,
        parent: parent,
      );
      state.children.addAll([
        for (final child in integration.children) ?stateOf(child, state),
      ]);
      return state;
    }

    return [for (final integration in all) ?stateOf(integration, null)];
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
      for (final top in await this.states())
        for (final state in top.tree) state.integration: state,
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
