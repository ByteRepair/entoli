import "package:entoli_core/model/live_voice.dart";

/// The reply being heard, and cutting it. The agent's turn is not its to stop.
class LiveReply {
  LiveReply(this._session, this._call);

  final LiveSession _session;
  final LiveCall _call;

  var _playing = false;

  bool get isPlaying => _playing;

  void started() {
    _playing = true;
    _call.setSpeaker(true);
  }

  /// The speaker comes back here rather than with the next reply, whose first
  /// sound would race it.
  void ended() {
    _playing = false;
    _call.setSpeaker(true);
  }

  /// The user spoke over it: the service has stopped making it, and the rest
  /// of what it sent is not to be heard.
  void spokenOver() {
    if (_playing) _call.setSpeaker(false);
  }

  /// The user asked for silence.
  void cut() {
    if (!_playing) return;
    _call.setSpeaker(false);
    _session.cutReply();
  }
}
