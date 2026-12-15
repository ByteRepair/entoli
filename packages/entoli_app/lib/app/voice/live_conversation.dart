import "dart:async";

import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/room/room_state.dart";

import "live_captions.dart";
import "live_hand_offs.dart";
import "live_reports.dart";
import "voice_dialogue.dart";
import "voice_state.dart";

/// A live session and the chat whose agent does its work, in the one place
/// they meet: the model hands work over, and is told what comes of it.
class LiveConversation {
  LiveConversation(this._session, this._stage, {required this.onEnded})
    : captions = LiveCaptions(_stage) {
    _handOffs = LiveHandOffs(_session, _stage, captions);
    _reports = LiveReports(_session, _handOffs);
    if (_stage.view case final view?) _join(view);
    _events = _session.events.listen(_onEvent);
  }

  final LiveSession _session;
  final VoiceStage _stage;

  /// The session ended by itself, with its reason where it gave one.
  final void Function(String? error) onEnded;

  final LiveCaptions captions;
  late final LiveHandOffs _handOffs;
  late final LiveReports _reports;
  late final StreamSubscription<LiveEvent> _events;

  /// A reply is being heard.
  var _replying = false;

  void _onEvent(LiveEvent event) {
    switch (event) {
      case UserSpoke(:final captionId):
        captions.open(captionId, LiveSpeaker.user);
      case final CaptionHeard caption:
        captions.heard(caption);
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
        close();
        onEnded(error);
    }
  }

  /// What [view] already holds was there before the conversation.
  void _join(ChatViewState view) {
    _handOffs.join(view);
    _reports.join(view);
  }

  void follow(ChatViewState? was, ChatViewState now) {
    // Read off the disk only now.
    if (was?.chat == null && now.chat != null) return _join(now);
    _handOffs.follow(now);
    _reports.follow(was, now);
    if (was?.isRunning != now.isRunning) _show();
  }

  /// Cuts the reply alone: the agent's turn is not its to stop.
  void hush() {
    if (_replying) _session.cutReply();
  }

  VoiceStatus get _status => _replying
      ? VoiceStatus.speaking
      : _stage.view?.isRunning ?? false
      ? VoiceStatus.thinking
      : VoiceStatus.listening;

  void _show() {
    // The chat may change while the session is still opening.
    if (_stage.status != VoiceStatus.starting) _stage.show(_status);
  }

  /// Stops telling the model anything. The session is whoever opened it's to
  /// close.
  void close() {
    _reports.close();
    unawaited(_events.cancel());
  }
}
