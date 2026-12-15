import "dart:async";

import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:flutter/foundation.dart";
import "package:uuid/uuid.dart";

import "voice_dialogue.dart";

/// Both sides' words: on screen as they are said, and in the chat once they
/// have been.
class LiveCaptions {
  LiveCaptions(this._stage);

  final VoiceStage _stage;

  /// By the session's id for each, in the order they started being said.
  final _open = <String, Caption>{};

  /// Finished, and waiting for a chat to be kept in.
  final _unkept = <Caption>[];

  /// Whether one is being written, which takes the rest along.
  var _keeping = false;

  /// Finished since the last hand-off.
  final _untold = <Caption>[];

  final _saying = ValueNotifier<List<Caption>>(const []);

  /// What is not in the chat yet, oldest first.
  ValueListenable<List<Caption>> get saying => _saying;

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
    if (!heard.finished) {
      _open[heard.id] = caption;
    } else {
      _open.remove(heard.id);
      // A cough is an utterance to the service and nothing to a conversation.
      if (caption.text.isNotEmpty) {
        _unkept.add(caption);
        _untold.add(caption);
        unawaited(_keep());
      }
    }
    _publish();
  }

  /// What was said since this was last asked.
  List<Caption> takeUntold() {
    final said = [..._untold]..sort((a, b) => a.at.compareTo(b.at));
    _untold.clear();
    return said;
  }

  /// Only the user's words make a chat: a greeting nobody answered is not one.
  Future<void> _keep() async {
    if (_keeping) return;
    _keeping = true;
    final chat = _unkept.any((c) => c.speaker == LiveSpeaker.user)
        ? await _stage.openChat()
        : _stage.chat;
    while (chat != null && _unkept.isNotEmpty) {
      final caption = _unkept.first;
      try {
        await chat.keepCaption(caption);
      } catch (e) {
        logFailure("voice", "a caption was not kept", e);
      }
      _unkept.remove(caption);
      _publish();
    }
    _keeping = false;
  }

  void _publish() => _saying.value = [
    ..._unkept,
    for (final caption in _open.values)
      if (caption.text.isNotEmpty) caption,
  ]..sort((a, b) => a.at.compareTo(b.at));
}
