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
