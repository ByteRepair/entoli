import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:uuid/uuid.dart";

import "../hosted_chat.dart";
import "voice_dialogue.dart";

/// Both sides' words, in the chat: shown as they are said, and kept once they
/// have been.
class LiveCaptions {
  LiveCaptions(this._stage);

  final VoiceStage _stage;

  /// By the session's id for each, in the order they started being said.
  final _open = <String, Caption>{};

  /// Finished, and waiting for a chat to be kept in.
  final _unkept = <Caption>[];

  /// Done once every one so far that can be is in the chat.
  Future<void> _kept = Future.value();

  /// Finished since the last hand-off.
  final _untold = <Caption>[];

  var _last = DateTime.fromMicrosecondsSinceEpoch(0);

  /// A caption's place is where it started, so the user's, which is written
  /// down after they finish, still comes before the answer to it.
  Caption open(String id, LiveSpeaker speaker) => _open.putIfAbsent(
    id,
    () => Caption(
      id: const Uuid().v4(),
      speaker: speaker,
      text: "",
      at: _now(),
      after: _stage.view?.chat?.messages.lastOrNull?.id,
    ),
  );

  /// Never the same twice, since it is what orders them.
  DateTime _now() {
    final now = DateTime.now();
    return _last = now.isAfter(_last)
        ? now
        : _last.add(const Duration(microseconds: 1));
  }

  void heard(CaptionHeard heard) {
    final caption = open(heard.id, heard.speaker).saying(heard.text);
    _stage.chat?.showCaption(caption);
    if (!heard.finished) {
      _open[heard.id] = caption;
      return;
    }
    _open.remove(heard.id);
    // A cough is an utterance to the service and nothing to a conversation.
    if (caption.text.isEmpty) return;
    _unkept.add(caption);
    _untold.add(caption);
    _kept = _kept.then((_) => _keep());
  }

  /// What was said since this was last asked.
  List<Caption> takeUntold() {
    final said = [..._untold]..sort((a, b) => a.at.compareTo(b.at));
    _untold.clear();
    return said;
  }

  /// Only the user's words make a chat: a greeting nobody answered is not one.
  Future<void> _keep() async {
    while (_unkept.isNotEmpty) {
      final chat =
          _stage.chat ??
          (_unkept.any((c) => c.speaker == LiveSpeaker.user)
              ? await _stage.openChat()
              : null);
      if (chat == null) return;
      await _write(chat, _unkept.removeAt(0));
    }
  }

  static Future<void> _write(HostedChat chat, Caption caption) async {
    try {
      await chat.keepCaption(caption);
    } catch (e) {
      logFailure("voice", "a caption was not kept", e);
    }
  }

  /// The conversation is over: what was half said is kept as it stands, where
  /// there is a chat to show it.
  Future<void> close() async {
    final chat = _stage.chat;
    final cut = _open.values.where((c) => c.text.isNotEmpty).toList();
    _open.clear();
    await _kept;
    if (chat == null) return;
    for (final caption in cut) {
      await _write(chat, caption);
    }
  }
}
