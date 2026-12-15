import "dart:async";

import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/room/room_state.dart";

import "live_captions.dart";
import "live_hand_offs.dart";
import "live_reply.dart";
import "live_reports.dart";
import "voice_dialogue.dart";
import "voice_state.dart";

/// A live session and the chat whose agent does its work, in the one place
/// they meet: the model hands work over, and is told what comes of it.
class LiveConversation {
  LiveConversation(
    LiveSession session,
    LiveCall call,
    this._stage, {
    required this.onEnded,
  }) : captions = LiveCaptions(_stage),
       _reply = LiveReply(session, call) {
    _handOffs = LiveHandOffs(session, _stage, captions);
    _reports = LiveReports(session, _handOffs);
    if (_stage.view case final view?) _join(view);
    _events = session.events.listen(_onEvent);
  }

  final VoiceStage _stage;

  /// The session ended by itself, with its reason where it gave one.
  final void Function(String? error) onEnded;

  final LiveCaptions captions;
  final LiveReply _reply;
  late final LiveHandOffs _handOffs;
  late final LiveReports _reports;
  late final StreamSubscription<LiveEvent> _events;

  void _onEvent(LiveEvent event) {
    switch (event) {
      case UserSpoke(:final captionId):
        _reply.spokenOver();
        captions.open(captionId, LiveSpeaker.user);
      case final CaptionHeard caption:
        captions.heard(caption);
      case final HandOffAsked asked:
        unawaited(_handOffs.take(asked));
      case ReplyStarted():
        _reply.started();
        _show();
      case ReplyEnded():
        _reply.ended();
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

  void hush() => _reply.cut();

  VoiceStatus get _status => _reply.isPlaying
      ? VoiceStatus.speaking
      : _stage.view?.isRunning ?? false
      ? VoiceStatus.thinking
      : VoiceStatus.listening;

  void _show() {
    // The chat may change while the call is still being placed.
    if (_stage.status != VoiceStatus.starting) _stage.show(_status);
  }

  /// Stops telling the model anything. The call is whoever placed it's to
  /// close.
  void close() {
    _reports.close();
    unawaited(_events.cancel());
  }
}
