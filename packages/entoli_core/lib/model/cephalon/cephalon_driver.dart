import "../live_voice.dart" show LiveSession, PromptAnswered;

/// A [LiveSession] that drives the desktop: it sees it, acts on it, and
/// hands the agent what is not desktop work. Nothing above it knows whether
/// it watches a video feed or asks for pictures.
abstract interface class CephalonDriver implements LiveSession {
  /// The user typed [text], which is answered as if it had been heard.
  void tell(String text);

  /// Puts [prompt] to the user, who sees it on screen: what they say or type
  /// next may be their answer, reported as a [PromptAnswered]. Null once none
  /// waits.
  void ask(String? prompt);

  /// What the user asked that has no answer yet.
  String get asking;
}

/// Asked before an action runs, under the approval mode Settings > Cephalon
/// picked. True lets it run.
typedef CephalonApproval = Future<bool> Function(CephalonRequest request);

class CephalonRequest {
  const CephalonRequest(this.command, {required this.realPointer, this.on});

  /// The command as the model wrote it.
  final String command;

  /// It would take the user's own pointer or keyboard focus.
  final bool realPointer;

  /// The control it acts on, for a classifier to judge it by. Null where the
  /// system cannot name it, or nobody is to judge.
  final String? on;
}
