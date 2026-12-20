/// How voice mode is held, which the user picks rather than the models
/// deciding it.
enum VoiceStyle {
  /// What is said goes to the agent as a turn, and its reply is read out.
  turns,

  /// A chat model talks with the user through a model that hears and one
  /// that speaks, and hands the agent its work.
  conversation,

  /// A speech-to-speech model holds the conversation, and hands the agent
  /// its work.
  realtime,
}

/// How Cephalon's model sees the screen it drives.
enum DeskDriver {
  /// A chat model shown a picture with each ask, talking through voice
  /// mode's models that hear and speak.
  screenshots,

  /// A speech-to-speech model watching the screen as video.
  live,
}
