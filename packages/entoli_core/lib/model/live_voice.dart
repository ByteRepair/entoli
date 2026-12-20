import "dart:typed_data";

import "package:flutter/foundation.dart" show ValueListenable;
import "package:web_socket_channel/web_socket_channel.dart";

import "l10n/translation.dart";

/// Two-way audio with a service that hears and speaks, where this platform
/// can hold one, in the two shapes a service takes it. Each is one
/// conversation's.
abstract interface class LiveDevices {
  /// A call the platform carries the audio of.
  LiveCall call();

  /// The microphone and the speaker as samples, for a service that takes and
  /// sends those.
  LiveAudio audio();

  LiveDial get dial;
}

/// Opens the socket a service is reached over, under the trust the app's
/// other calls are made with.
typedef LiveDial =
    Future<WebSocketChannel> Function(Uri endpoint, {List<String>? protocols});

/// Why a conversation could not be opened, or went no further, in words for
/// the user.
final class LiveFailure implements Exception {
  const LiveFailure(this.message);

  /// It was closed while it opened.
  static final over = LiveFailure(Phrase((tr) => tr.model.theCallIsOver));

  static final notConnected = LiveFailure(
    Phrase((tr) => tr.model.theCallDidNotConnect),
  );

  static final microphoneRefused = LiveFailure(
    Phrase((tr) => tr.model.theMicrophoneWasRefused),
  );

  /// What the user is told of [error]: its own words where it is one of
  /// these, and its text as it is otherwise.
  static Phrase wordsOf(Object error) =>
      error is LiveFailure ? error.message : Verbatim("$error");

  final Phrase message;

  @override
  String toString() => message.english;
}

/// The device's half of a live conversation held in raw samples: 16-bit mono,
/// little-endian, both ways.
abstract interface class LiveAudio {
  static const heardRate = 16000;
  static const spokenRate = 24000;

  /// Opens the microphone, shut, and the [speaker] where anything is to be
  /// played.
  Future<void> open({bool speaker = true});

  /// What the open microphone hears, at [heardRate], in whole samples. An
  /// error is the microphone lost.
  Stream<Uint8List> get heard;

  /// Plays [samples], at [spokenRate], after what is already queued.
  void play(Uint8List samples);

  /// Drops what is queued and not yet played.
  void hush();

  /// Whether anything is being played, as that changes.
  Stream<bool> get speaking;

  /// How loud the microphone is, 0 to 1.
  ValueListenable<double> get level;

  /// Whether what it plays is taken out of what it hears.
  bool get cancelsEcho;

  /// Whether the user is heard. Off, the device is kept, so a mute does not
  /// disturb what is being played.
  void setMicrophone(bool on);

  /// Off, and the device let go. [setMicrophone] opens it again.
  void releaseMicrophone();

  Future<void> close();
}

/// The device's half of a live conversation: the microphone going out, the
/// service's voice coming in, and a channel of text beside them. It takes what
/// it plays out of what it hears, so the microphone can stay open under a
/// reply.
abstract interface class LiveCall {
  /// Opens the microphone, shut, and the speaker, and answers what this end
  /// offers the service, with a text channel named [channel].
  Future<String> offer(String channel);

  /// What the service answered the offer with. Completes once the text
  /// channel is open.
  Future<void> accept(String answer);

  /// What the service says on the text channel. Done when the call ends.
  Stream<String> get messages;

  void send(String message);

  /// How loud the microphone is, 0 to 1.
  ValueListenable<double> get level;

  /// See [LiveAudio.setMicrophone].
  void setMicrophone(bool on);

  /// See [LiveAudio.releaseMicrophone].
  void releaseMicrophone();

  Future<void> close();
}

/// A voice that holds a conversation by itself: it hears the user, answers
/// aloud what it can, and hands on what is work for the agent. One model that
/// does it all, or several put together; nothing above knows which.
abstract interface class LiveSession {
  /// Opens the devices, the microphone shut, and starts the conversation
  /// [brief] describes. Throws where something refused, or [close] came
  /// first; closing is the caller's either way.
  Future<void> open(LiveBrief brief);

  /// Done after the one [LiveEnded], where it ends by itself.
  Stream<LiveEvent> get events;

  /// How loud the microphone is, 0 to 1. Null where that is not known.
  ValueListenable<double>? get level;

  /// Whether it watches what it is shown as video, rather than a picture at a
  /// time.
  bool get watches;

  /// Whether the microphone may stay open while the voice speaks, the echo of
  /// it taken out before it is heard. Where it may not, an open microphone
  /// would have the voice answering itself.
  bool get canBeSpokenOver;

  /// [finish] where the user shut it having finished talking, so what was
  /// being said is still answered.
  void setMicrophone(bool on, {bool finish = false});

  /// Tells the voice how the agent's work goes, which it then says. [to] is
  /// the call this answers, null for what it did not ask for.
  void report(String result, {ToolCalled? to});

  /// Stops what the voice is saying, the conversation going on.
  void hush();

  Future<void> close();
}

/// What a [LiveSession] is opened on: its [instructions], and beyond voice
/// mode's own tools, the [tools] its model is lent and the [sight] it sees
/// through. Voice mode lends none and shows nothing.
class LiveBrief {
  const LiveBrief(this.instructions, {this.tools = const [], this.sight});

  final String instructions;
  final List<LiveTool> tools;
  final LiveSight? sight;

  /// Every tool the model is given: voice mode's own, then those lent.
  List<({String name, String description, Map<String, dynamic> schema})>
  get declared => [
    ...liveTools,
    for (final tool in tools)
      (name: tool.name, description: tool.description, schema: tool.schema),
  ];

  /// The lent tool named [name], null for voice mode's own.
  LiveTool? lent(String name) =>
      tools.where((tool) => tool.name == name).firstOrNull;
}

/// What a live conversation is held for beyond talking: its own
/// [instructions], the [tools] its model is lent and the [sight] it sees
/// through, from [begin] to [end]. Voice mode has none; Cephalon's is the
/// desk it drives the desktop at.
abstract interface class LiveWork {
  /// Read after [begin].
  String get instructions;
  List<LiveTool> get tools;
  LiveSight? get sight;

  /// Before the session opens, for one that [watches] what it sees as video.
  /// Throws where it cannot be done here.
  Future<void> begin({required bool watches});

  Future<void> end();
}

/// A tool lent to a session's model, run here when the model calls it. The
/// session answers the call with what [run] returns, and the model goes on.
abstract interface class LiveTool {
  String get name;
  String get description;
  Map<String, dynamic> get schema;

  /// What came of the call, in words for the model.
  Future<String> run(Map<dynamic, dynamic> arguments);
}

/// What a session's model sees. A model that is shown a picture at a time
/// gets a fresh one with every ask; one that watches is shown one every
/// [cadence].
abstract interface class LiveSight {
  /// The screen now, null where it cannot be seen.
  Future<LivePicture?> look();

  Duration get cadence;
}

/// One picture, and the words that go with it: what a model shown a picture
/// at a time reads beside it.
class LivePicture {
  const LivePicture(this.jpeg, {this.caption = ""});

  final Uint8List jpeg;
  final String caption;
}

/// What a [LiveSession] reports.
sealed class LiveEvent {
  const LiveEvent();
}

/// The voice started talking, or stopped.
final class VoiceSpeaking extends LiveEvent {
  const VoiceSpeaking(this.speaking);
  final bool speaking;
}

/// The voice answered what the user said by itself.
final class Answered extends LiveEvent {
  const Answered({required this.heard, required this.said});

  /// The user's words, as heard.
  final String heard;

  /// Empty where it chose to say nothing.
  final String said;
}

/// The voice called a tool, and waits to be answered by [LiveSession.report].
sealed class ToolCalled extends LiveEvent {
  const ToolCalled(this.id, {required this.heard});

  /// The call [id] of [tool], which is [HandOffTool] or [AnswerTool].
  factory ToolCalled.of(
    String tool,
    String id, {
    required Map<dynamic, dynamic>? arguments,
    required String heard,
  }) => switch (tool) {
    AnswerTool.name => PromptAnswered(
      id,
      heard: heard,
      prompt: switch (arguments?["prompt"]) {
        final num number => number.toInt(),
        final String number => int.tryParse(number),
        _ => null,
      },
      answer: "${arguments?["answer"] ?? ""}",
    ),
    _ => HandedOff(id, heard: heard),
  };

  final String id;

  /// The user's words, as heard. Empty where an earlier call answered them.
  final String heard;

  String get tool;
}

/// The voice takes what the user said for the agent's work.
final class HandedOff extends ToolCalled {
  const HandedOff(super.id, {required super.heard});

  @override
  String get tool => HandOffTool.name;
}

/// The voice takes what the user said for their answer to a prompt.
final class PromptAnswered extends ToolCalled {
  const PromptAnswered(
    super.id, {
    required super.heard,
    required this.prompt,
    required this.answer,
  });

  /// The number the voice was told the prompt by. Null where it gave none.
  final int? prompt;

  /// One of the answers the prompt takes, as the voice named it.
  final String answer;

  @override
  String get tool => AnswerTool.name;
}

/// The conversation is over, with [error] where it did not end by being
/// closed.
final class LiveEnded extends LiveEvent {
  const LiveEnded([this.error]);
  final Phrase? error;
}

/// The tool a [LiveSession]'s model hands on what the user asked for with,
/// which is the agent's to do. It takes nothing, since the agent is given the
/// user's own words.
abstract final class HandOffTool {
  static const name = "hand_off";
  static const description =
      "Get what the user just said done, with all of your tools: files, "
      "commands, the web, the user's apps and the rest. It receives the "
      "user's own words. Call it by default: for anything that needs doing, "
      "looking up or checking, for questions about what you can do, and "
      "whenever the user speaks to the work under way.";
  static const schema = <String, dynamic>{
    "type": "object",
    "properties": <String, dynamic>{},
  };
}

/// The tool a [LiveSession]'s model answers a prompt with, a permission or a
/// question the work waits on, once the user has said what their answer is.
abstract final class AnswerTool {
  static const name = "answer_prompt";
  static const description =
      "Answer the prompt the work is waiting on, with what the user chose. "
      "Call it only once they have answered in their own voice, after you "
      "told them what is asked. Never choose for them, and where you are "
      "unsure what they chose, ask.";
  static const schema = <String, dynamic>{
    "type": "object",
    "properties": {
      "prompt": {"type": "integer", "description": "The number of the prompt."},
      "answer": {
        "type": "string",
        "description": "The answer they chose, exactly as the prompt lists it.",
      },
    },
    "required": ["prompt", "answer"],
  };
}

/// The tool a [LiveSession]'s model says nothing with: everything it is told
/// asks it for a reply, and how the work is going is not always worth one.
/// The session answers it, without asking for another reply.
abstract final class SilenceTool {
  static const name = "remain_silent";
  static const description =
      "Say nothing this time. Call it instead of speaking when an update on "
      "the work is not worth saying aloud: it adds little to what you last "
      "said, or the user is busy with something else or wants quiet. Never "
      "call it when the user is waiting for your answer, or when the work "
      "has ended or needs them.";
  static const schema = HandOffTool.schema;
  static const result = "Nothing was said.";
}

/// Every tool a [LiveSession] gives its model.
const liveTools = [
  (
    name: HandOffTool.name,
    description: HandOffTool.description,
    schema: HandOffTool.schema,
  ),
  (
    name: AnswerTool.name,
    description: AnswerTool.description,
    schema: AnswerTool.schema,
  ),
  (
    name: SilenceTool.name,
    description: SilenceTool.description,
    schema: SilenceTool.schema,
  ),
];
