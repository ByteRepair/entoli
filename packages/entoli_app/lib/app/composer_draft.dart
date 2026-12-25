import "dart:async";

import "package:entoli_core/model/log.dart" show logFailure;
import "package:entoli_core/model/models.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../providers.dart" show appHiddenProvider;
import "composer.dart";

/// The unsent content of one composer, kept on disk while the screen is left:
/// read once when the composer opens, written when it is left or a send fails,
/// and cleared once a message actually goes.
class ComposerDraft {
  ComposerDraft({
    required this.composer,
    required this.load,
    required this.save,
    required this.what,
  });

  final ComposerModel composer;
  final Future<Draft?> Function() load;
  final Future<void> Function(Draft draft) save;

  /// What this draft is, for a log line: e.g. "chat abc's draft".
  final String what;

  Draft? _saved;
  bool _loaded = false;
  bool _stopped = false;
  bool _closed = false;

  Draft _current() =>
      (text: composer.field.message, attachments: composer.attachments);

  /// Open the draft: read what was left and keep it whenever the app goes out
  /// of sight, since a phone kills a hidden app without asking.
  void start(Ref ref) {
    unawaited(restore());
    ref.listen(appHiddenProvider, (_, hidden) {
      if (hidden) unawaited(keep());
    });
  }

  /// Read what was left and put it back, unless the user is already typing.
  Future<void> restore() async {
    try {
      final saved = await load();
      if (_stopped || saved == null) return;
      // Remember what is on disk even when not put back, so clearing the
      // composer later still clears it and replacing it drops its files.
      _saved = saved;
      if (composer.worthSending) return;
      composer.restore(saved);
    } catch (e) {
      logFailure("draft", "could not read $what", e);
    } finally {
      _loaded = true;
    }
  }

  /// A message is going, so a late read must not put itself in its way.
  void sending() => _stopped = true;

  /// The message went: what was saved is now nothing.
  Future<void> sent() async {
    _stopped = true;
    const empty = (text: "", attachments: <Attachment>[]);
    if (_loaded && sameDraft(empty, _saved)) return;
    await _write(empty);
  }

  /// Put a message that did not go back in the composer, and keep it as the
  /// draft since the composer cleared itself before sending.
  Future<void> restoreFailed(Draft draft) async {
    if (_closed) return;
    composer.restore(draft);
    // The user's message supersedes any draft still being read.
    _loaded = true;
    await keep();
  }

  /// Put what the composer holds on disk; called when leaving the screen.
  Future<void> keep() async {
    final draft = _current();
    // A session left before its draft was read must not overwrite what it
    // has not read yet.
    if (!_loaded) return;
    if (sameDraft(draft, _saved)) return;
    await _write(draft);
  }

  /// The session is going: keep what is composed and stop any late restore.
  Future<void> close() async {
    _closed = true;
    _stopped = true;
    await keep();
  }

  Future<void> _write(Draft draft) async {
    try {
      await save(draft);
      _saved = draft;
    } catch (e) {
      logFailure("draft", "could not save $what", e);
    }
  }
}
