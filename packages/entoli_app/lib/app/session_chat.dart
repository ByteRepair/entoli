import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/room/room_state.dart" show ChatViewState;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../core/l10n/translation.dart";
import "devices/chat.dart";
import "hosted_chat.dart";
import "selection.dart";

/// The chat a voice or Cephalon session speaks into: the one it was opened
/// over, or one made on its first words. See "How a session talks".
class SessionChat {
  SessionChat(
    this._ref, {
    required this._meta,
    required this._current,
    required this._isOn,
    required this._fail,
    required this._adopt,
  });

  final Ref _ref;

  /// The settings a chat made on the first words is made with.
  final ChatMeta? _meta;
  final String? Function() _current;
  final bool Function() _isOn;
  final void Function(Phrase why) _fail;

  /// Takes a chat just made as the session's own, before it is selected: the
  /// seat closes over any other chat.
  final void Function(String id) _adopt;

  /// The chat being made, while it is being made.
  Future<String?>? _creating;

  /// The chat spoken into, null before there is one.
  HeldChat? get held => switch (_current()) {
    final id? when _ref.mounted => _ref.read(heldChatProvider(id)),
    _ => null,
  };

  /// What [held] shows.
  ChatViewState? get view => switch (held) {
    final held? => _ref.read(held.view),
    null => null,
  };

  /// The chat to write into, made first where there is none.
  Future<HostedChat?> hosted() async {
    final id = _current() ?? await _start();
    return id != null && _ref.mounted
        ? _ref.read(heldChatProvider(id)).hosted
        : null;
  }

  /// One at a time: a second utterance arrives while this is still writing.
  Future<String?> _start() async {
    final id = await (_creating ??= _ref
        .read(selectedChatIdProvider.notifier)
        .create(
          _ref.read(selectedProjectProvider),
          meta: _meta,
          select: false,
        ));
    // Made by the utterance that asked first, and its chat is this one's too.
    if (_current() != null || !_ref.mounted) return id;
    if (id == null) {
      _creating = null;
      _fail(Phrase((tr) => tr.shell.couldNotStartAChat));
      return null;
    }
    // Over meanwhile: what was heard is still said, into a chat the user has
    // moved on from.
    if (!_isOn()) return id;
    _adopt(id);
    _ref.read(selectedChatIdProvider.notifier).select(id);
    return id;
  }
}
