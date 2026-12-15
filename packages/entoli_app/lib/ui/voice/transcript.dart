import "package:collection/collection.dart";
import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart" show LiveSpeaker;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/speech_text.dart";
import "package:entoli_core/transcript/activities/catalog.dart"
    show toolActivityFor;
import "package:entoli_core/transcript/activities/command.dart"
    show ranACommand;

/// Who a transcript line belongs to. Three rather than the issue's two: a turn
/// can spend half a minute inside a sub-agent, and a screen that says nothing
/// while it does reads as a broken app rather than a working one.
enum VoiceLineKind { said, replied, activity }

class VoiceLine {
  const VoiceLine(this.kind, this.text);

  VoiceLine.caption(Caption caption)
    : this(switch (caption.speaker) {
        LiveSpeaker.user => VoiceLineKind.said,
        LiveSpeaker.assistant => VoiceLineKind.replied,
      }, caption.text);

  final VoiceLineKind kind;
  final String text;
}

/// The conversation as something to read five lines of, message by message and
/// **kept between rebuilds**. A turn flushes its state around sixty times a
/// second, and turning every message ever said back into speech text each time
/// costs more the longer the conversation is, to redraw five lines.
///
/// `identical` on the parts is an exact check rather than a guess: a message is
/// rebuilt whole with a fresh part list whenever anything in it changes, so
/// the same list is the same lines.
class Transcript {
  /// Keyed on the part rather than the message: a reply is rebuilt part-list
  /// and all on every flush, but the parts themselves keep their identity, so
  /// only the one still being written has to be turned into lines again — and
  /// a reply with a tool call in it is several parts.
  var _cache = Map<MessagePart, List<VoiceLine>>.identity();
  List<Message>? _of;
  Map<String?, List<Caption>> _captions = const {};
  var _lines = const <VoiceLine>[];

  static const _same = MapEquality<String?, List<Caption>>(
    values: ListEquality(),
  );

  /// The one part identity cannot answer for: the part being written is a new
  /// object on every flush, so it is the whole reply stripped again each time.
  final _growing = SpeakableText();

  /// [captions] are what was said in a live conversation, by the message each
  /// followed. A say one handed over is left out, being what they ask for.
  List<VoiceLine> of(
    List<Message> messages,
    Translations tr, [
    Map<String?, List<Caption>> captions = const {},
  ]) {
    // The whole list, not only its pieces: the page rebuilds on every coalesced
    // delta, and flattening a conversation to draw five lines of it is the cost
    // this class exists to avoid.
    if (identical(_of, messages) && _same.equals(_captions, captions)) {
      return _lines;
    }
    final kept = Map<MessagePart, List<VoiceLine>>.identity();
    final out = <VoiceLine>[...?captions[null]?.map(VoiceLine.caption)];
    final last = messages.isEmpty ? null : messages.last;
    for (final message in messages) {
      final growing = identical(message, last) && message.parts.isNotEmpty
          ? message.parts.last
          : null;
      final parts = message.relayed == null
          ? message.parts
          : const <MessagePart>[];
      for (final part in parts) {
        final lines = identical(part, growing)
            ? linesOf(message.role, part, tr, _growing)
            : _cache[part] ?? linesOf(message.role, part, tr);
        kept[part] = lines;
        out.addAll(lines);
      }
      out.addAll([...?captions[message.id]?.map(VoiceLine.caption)]);
    }
    // Replaced rather than added to, so a rewound or re-threaded conversation
    // does not leave the parts it dropped in here for the session.
    _cache = kept;
    _of = messages;
    _captions = captions;
    return _lines = out;
  }
}

/// What one part reads as. What was said and what was replied, in the words
/// they were said in, and a line for each thing the agent did in between.
///
/// The reply is put through [speakable] rather than shown raw, so the lines on
/// screen are the ones being read out — a heading's hashes and a fenced command
/// belong to the chat page, which is still there.
List<VoiceLine> linesOf(
  MessageRole role,
  MessagePart part,
  Translations tr, [
  SpeakableText? growing,
]) {
  if (role == MessageRole.user) {
    if (part is! TextPart) return const [];
    final said = part.text.trim();
    return said.isEmpty ? const [] : [VoiceLine(VoiceLineKind.said, said)];
  }
  if (role != MessageRole.assistant) return const [];

  switch (part) {
    case TextPart(:final text):
      final spoken = growing?.of(text) ?? speakable(text);
      return spoken.isEmpty
          ? const []
          : [VoiceLine(VoiceLineKind.replied, spoken)];
    case ToolCallPart(:final toolCall):
      final doing = toolActivityFor(toolCall.name).spoken(tr);
      return doing == null
          ? const []
          : [VoiceLine(VoiceLineKind.activity, doing)];
    case ErrorPart(:final message):
      return [VoiceLine(VoiceLineKind.activity, message)];
    // Typed rather than said — a `!` message from before voice mode was
    // opened. It reads as what the agent's own command reads as.
    case ShellRunPart():
      return [VoiceLine(VoiceLineKind.activity, ranACommand.said(tr))];
    // The user's own words, where they landed in the reply.
    case SteerPart(:final message):
      return [
        if (message.relayed == null)
          for (final p in message.parts) ...linesOf(MessageRole.user, p, tr),
      ];
    case ReasoningPart():
    case ToolResultPart():
    case FilePart():
    case ArtifactPart():
    case SkillInstallPart():
    case IntegrationRequestPart():
    case IntegrationAnswerPart():
    case ApprovalPart():
    case InstructionsPart():
    case ReactionPart():
      return const [];
  }
}
