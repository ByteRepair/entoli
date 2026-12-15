import "dart:async";

import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "live_captions.dart";
import "live_hand_offs.dart";
import "live_reports.dart";
import "voice_dialogue.dart";
import "voice_state.dart";

/// Talking with a model that answers by itself while the agent works in the
/// chat. The one place the two meet: the model hands work over, and is told
/// what comes of it.
class LiveDialogue implements VoiceDialogue {
  LiveDialogue(
    this._stage,
    this._session, {
    required this._briefing,
    required this._ended,
  });

  final VoiceStage _stage;
  final LiveSession _session;

  /// Writes what the model is told as it starts.
  final Future<String> Function() _briefing;

  /// What the user is told where the session ends without them.
  final String _ended;

  late final _captions = LiveCaptions(_stage);
  late final _handOffs = LiveHandOffs(_session, _stage, _captions);
  late final _reports = LiveReports(_session, _handOffs);

  /// Null until the session is open, before which nothing is told to it.
  StreamSubscription<LiveEvent>? _events;

  /// A reply is being heard.
  var _replying = false;
  var _closed = false;

  @override
  ValueListenable<double>? levelIn(VoiceStatus status) =>
      status == VoiceStatus.speaking
      ? _session.speakerLevel
      : _session.microphoneLevel;

  @override
  Future<void> open() async {
    final instructions = await _briefing();
    if (_closed) return;
    await _session.open(instructions);
    if (_closed) return;
    if (_stage.view case final view?) _join(view);
    _events = _session.events.listen(_onEvent);
  }

  /// The whole time, the agent's turn included, but for a reply it would hear
  /// itself say.
  @override
  bool hearsDuring(VoiceStatus status) =>
      _session.canBeSpokenOver || status != VoiceStatus.speaking;

  @override
  void setMicrophone(bool on, {required bool finish}) =>
      _session.setMicrophone(on, finish: finish);

  void _onEvent(LiveEvent event) {
    switch (event) {
      case UserSpoke(:final captionId):
        _captions.open(captionId, LiveSpeaker.user);
      case final CaptionHeard caption:
        _captions.heard(caption);
      case final HandOffAsked asked:
        unawaited(_handOffs.take(asked));
      case ReplyStarted():
        _replying = true;
        _show();
      case ReplyEnded():
        _replying = false;
        _show();
      case ReplyFailed(:final error):
        _stage.show(_status, error: error);
      case LiveEnded(:final error):
        unawaited(_stage.fail(error ?? _ended));
    }
  }

  /// What [view] already holds was there before the conversation.
  void _join(ChatViewState view) {
    _handOffs.join(view);
    _reports.join(view);
  }

  @override
  void follow(ChatViewState? was, ChatViewState now) {
    if (_events == null) return;
    // Read off the disk only now.
    if (was?.chat == null && now.chat != null) return _join(now);
    _handOffs.follow(now);
    _reports.follow(was, now);
    if (was?.isRunning != now.isRunning) _show();
  }

  /// Cuts the reply alone: the agent's turn is not its to stop.
  @override
  Future<void> hush() async {
    if (_replying) _session.cutReply();
  }

  VoiceStatus get _status => _replying
      ? VoiceStatus.speaking
      : _stage.view?.isRunning ?? false
      ? VoiceStatus.thinking
      : VoiceStatus.listening;

  void _show() {
    // The session opens with this still starting.
    if (_stage.status != VoiceStatus.starting) _stage.show(_status);
  }

  @override
  Future<void> close() async {
    _closed = true;
    _reports.close();
    unawaited(_events?.cancel());
    _events = null;
    await Future.wait([_captions.close(), _session.close()]);
  }
}
