import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/file_tools.dart" show guestWorkspacePath;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/wired_skill.dart";

import "completion.dart";
import "voice/dictation.dart";

typedef SendCallback = void Function(String text, List<Attachment> attachments);

/// What the field is about to do with what is typed in it.
enum ComposerMode {
  /// Say it.
  message,

  /// Run it on the machine: a `!` command. Drawn rather than only obeyed,
  /// since `!` sends the message somewhere else entirely and nothing else in
  /// the composer would say so before Send is pressed.
  shell,

  /// Run a callback rather than ask for anything said: a `/skill` flagged
  /// `invocation: callback`, said the same way from the keystroke that
  /// decides it.
  callback,
}

/// What a user can do in the composer. The composer places every one of
/// these, or leaves it out, in an exhaustive switch.
enum ComposerAction {
  send,

  /// Hold what is typed for after the running turn rather than steer it.
  queue,
  stop,

  /// Start dictating into the field, or stop.
  transcribe,
  voice,
  attachImage,
  takePhoto,
  attachFile,
  insertSkill,
  insertAgent,

  /// `/goal ` at the head of the field.
  newGoal,
}

/// What the composer needs of the field that holds its text: the field is a
/// widget's controller, which the core cannot name. [message] is what is
/// sent, [text] what the field holds: the two differ by the embeds, each one
/// character of [text].
abstract interface class ComposerText implements Listenable {
  String get text;
  String get message;
  int get embedCount;

  /// The caret, or null where the field has none.
  int? get caret;

  /// Replace the whole text and put the caret at [caret].
  void edit(String text, int caret);

  /// Put [said] ahead of what the field holds.
  void prepend(String said);
  void clear();
}

/// Makes a field for a session's composer, bound where the app is assembled.
final composerTextProvider = Provider<ComposerText Function()>(
  (ref) => throw UnimplementedError("bound where the app is assembled"),
);

/// What stands where a chat's composer goes: the composer itself, or what
/// is drawn in its place.
sealed class ComposerSlot {
  const ComposerSlot();
}

/// The composer, sending through [binding].
final class ComposerReady extends ComposerSlot {
  const ComposerReady(this.binding);

  final ComposerBinding binding;
}

/// The project has a setup step still to take before anything is sent.
final class ComposerNeedsSetup extends ComposerSlot {
  const ComposerNeedsSetup();
}

/// Read, and nothing to type into: a mirror whose home device is away, or a
/// paired device's project gone frozen.
final class ComposerViewOnly extends ComposerSlot {
  const ComposerViewOnly();
}

/// Made from a share link and not yet enabled: someone else wrote it, so
/// nothing is sent until the user says they trust it.
final class ComposerImported extends ComposerSlot {
  const ComposerImported();
}

/// The turn waits on the user's answers, asked in the composer's place.
final class ComposerAnswering extends ComposerSlot {
  const ComposerAnswering();
}

/// A chat being made from the first message: nothing until it is.
final class ComposerStarting extends ComposerSlot {
  const ComposerStarting();
}

/// What a page binds its composer to: the turn it sends into and where it
/// is. One per page.
class ComposerBinding {
  const ComposerBinding({
    required this.agentSpeaking,
    required this.onSend,
    this.onAbort = _none,
    this.onQueue,
    this.steers,
    this.onVoice,
    this.project,
    this.device,
    this.workspace,
    this.workspaceHome,
  });

  /// A participant is speaking: Send becomes Stop.
  final bool agentSpeaking;
  final SendCallback onSend;

  /// Stop; nothing where there is no turn to stop.
  final VoidCallback onAbort;
  static void _none() {}

  /// Send for after the running turn rather than into it; null where there
  /// is no turn to wait on.
  final SendCallback? onQueue;

  /// The room's rule for whether what is typed would steer the running turn.
  final bool Function(String text)? steers;

  /// Opens voice mode; null is none from here.
  final VoidCallback? onVoice;

  /// The project the composer is in, null the default, on [device], null
  /// this one: what the `/` and `@` menus offer.
  final String? project;
  final String? device;

  /// Where this chat's shell starts, and the project workspace its turns
  /// call home; null where the chat does not exist yet.
  final String? workspace;
  final String? workspaceHome;
}

/// The composer's business, apart from how it is drawn: what is attached,
/// which [ComposerMode] the text puts it in, whether Send would do anything,
/// whether Queue is on offer, and every [ComposerAction]. The `Composer`
/// widget runs on it.
///
/// It notifies when the mode, the callback, the embeds, the attachments or the
/// dictation change. [canSend], [queues] and [offersVoice] are notifiers of
/// their own, since they flip on keystrokes and only the buttons draw them.
class ComposerModel extends ChangeNotifier {
  ComposerModel(
    this.field, {
    required this.pick,
    this.camera = false,
    this.dictation,
  }) {
    field.addListener(_sync);
    dictation
      ?..pad = DictatedWords(field)
      ..addListener(_changed);
    _sync();
  }

  /// Runs the platform's picker: the files the user chose.
  final Future<List<Attachment>> Function(AttachmentKind kind) pick;

  /// Whether [ComposerAction.takePhoto] has a camera to open.
  final bool camera;

  /// What [ComposerAction.transcribe] listens with, null for none. This
  /// model's own, and disposed with it.
  final Dictation? dictation;

  final ComposerText field;

  ComposerBinding _turn = const ComposerBinding(
    agentSpeaking: false,
    onSend: _nothing,
  );

  static void _nothing(String text, List<Attachment> attachments) {}

  /// What the composer sends to: the binding's `agentSpeaking` makes an
  /// empty field's button Stop, and over it `steers` — the room's rule,
  /// asked rather than copied, since only it knows who is speaking — says
  /// whether what is typed would steer, putting `onQueue` on offer beside
  /// Send. No `onVoice` is no voice mode from here.
  void bind(ComposerBinding binding) {
    final changed =
        binding.agentSpeaking != _turn.agentSpeaking ||
        (binding.onVoice == null) != (_turn.onVoice == null);
    _turn = binding;
    if (changed) _changed();
  }

  /// A participant is speaking: an empty field's button is Stop.
  bool get speaking => _turn.agentSpeaking;

  /// Voice mode can be opened from here.
  bool get voice => _turn.onVoice != null;

  final List<Attachment> _attachments = [];
  List<Attachment> get attachments => List.unmodifiable(_attachments);

  ComposerMode _mode = ComposerMode.message;
  ComposerMode get mode => _mode;

  /// The callback typed, which Send is named after; null where there is none.
  WiredCall? _callback;
  WiredCall? get callback => _callback;

  int _embeds = 0;
  int get embeds => _embeds;

  /// Whether Send would do anything.
  final ValueNotifier<bool> canSend = ValueNotifier(false);

  /// Whether what is typed would steer the running turn, so the queue button
  /// is on offer beside Send.
  final ValueNotifier<bool> queues = ValueNotifier(false);

  /// Whether the voice button is drawn: over an empty field with no turn
  /// running. Held as it was while [dictating], since words landing would take
  /// it away and slide the X beside it out from under the pointer.
  final ValueNotifier<bool> offersVoice = ValueNotifier(false);

  /// The field is the microphone's: nothing else edits it meanwhile.
  bool get dictating => dictation?.isOn ?? false;

  /// Whether the dictation button is drawn.
  bool get offersDictation => dictation != null && (dictating || !speaking);

  @override
  void dispose() {
    field.removeListener(_sync);
    dictation?.dispose();
    canSend.dispose();
    queues.dispose();
    offersVoice.dispose();
    super.dispose();
  }

  /// Run [action]. Exhaustive, so a new action does not compile until it
  /// does something here.
  Future<void> run(ComposerAction action) async {
    switch (action) {
      case ComposerAction.send:
        submit();
      case ComposerAction.queue:
        submit(queue: true);
      case ComposerAction.stop:
        _turn.onAbort();
      case ComposerAction.transcribe:
        await dictation?.toggle();
      case ComposerAction.voice:
        _turn.onVoice?.call();
      case ComposerAction.attachImage:
        attach(await pick(AttachmentKind.image));
      case ComposerAction.takePhoto:
        if (camera) attach(await pick(AttachmentKind.photo));
      case ComposerAction.attachFile:
        attach(await pick(AttachmentKind.file));
      case ComposerAction.insertSkill:
        _openTrigger(CompletionKind.skill);
      case ComposerAction.insertAgent:
        _openTrigger(CompletionKind.agent);
      case ComposerAction.newGoal:
        final goal = goalStarted(field.text);
        field.edit(goal, goal.length);
    }
  }

  void _openTrigger(CompletionKind kind) {
    final (:text, :caret) = triggerOpened(field.text, field.caret, kind);
    field.edit(text, caret);
  }

  void _sync() {
    _refresh();
    // The field's text rather than the message: an embed is never `!` or a
    // `/skill`, so the answer is the same without writing the message out.
    final text = field.text;
    final shell = shellBypassCommand(text) != null;
    final wired = shell ? null : wiredSkillFromText(text);
    final mode = shell
        ? ComposerMode.shell
        : wired != null
        ? ComposerMode.callback
        : ComposerMode.message;
    final embeds = field.embedCount;
    final reshaped = mode != _mode || embeds != _embeds || wired != _callback;
    _mode = mode;
    _callback = wired;
    _embeds = embeds;
    if (reshaped) notifyListeners();
  }

  void _refresh() {
    final worth = worthSending;
    canSend.value = worth;
    if (!dictating) offersVoice.value = voice && !speaking && !worth;
    // Only asked with something typed: the room composes a message to answer,
    // and a streaming reply rebuilds the page every frame.
    queues.value =
        worth &&
        _turn.agentSpeaking &&
        _turn.onQueue != null &&
        (_turn.steers?.call(field.message) ?? false);
  }

  /// A file on its own is worth sending, and whitespace on its own is not. An
  /// embed's character is not whitespace, so a quote alone is worth sending.
  bool get worthSending =>
      field.text.trim().isNotEmpty || _attachments.isNotEmpty;

  void attach(List<Attachment> files) {
    if (files.isEmpty) return;
    _attachments.addAll(files);
    _changed();
  }

  void unattach(int index) {
    if (index < 0 || index >= _attachments.length) return;
    _attachments.removeAt(index);
    _changed();
  }

  /// Put back a message that was sent and taken back, ahead of whatever has
  /// been typed or attached since.
  void restore(Draft said) {
    final (:text, :attachments) = said;
    field.prepend(text);
    _attachments.insertAll(0, attachments);
    _changed();
  }

  /// Send what is composed, or with [queue] hold it for after the running
  /// turn where [queues] says that is on offer; then clear both. Nothing where
  /// nothing is worth sending, since a key reaches here without passing the
  /// button.
  void submit({bool queue = false}) {
    if (!worthSending) return;
    // What is still being transcribed belonged to the message that has gone.
    unawaited(dictation?.cancel());
    final send = queue && queues.value ? _turn.onQueue! : _turn.onSend;
    send(field.message.trim(), List.of(_attachments));
    field.clear();
    _attachments.clear();
    _changed();
  }

  void _changed() {
    _refresh();
    notifyListeners();
  }
}

/// Where [kind]'s trigger goes: a skill's at the start of the message, since
/// that is the only place `prompt_library.dart`'s `_skillReference` reads one
/// from, and a mention's wherever the caret is.
int triggerPosition(String text, int? caret, CompletionKind kind) =>
    switch (kind) {
      CompletionKind.skill => 0,
      CompletionKind.agent => caret ?? text.length,
    };

/// [text] with [kind]'s trigger typed where it goes, and the caret after it.
/// A skill's already at the start is reused rather than doubled.
({String text, int caret}) triggerOpened(
  String text,
  int? caret,
  CompletionKind kind,
) {
  if (kind == CompletionKind.skill && text.startsWith(kind.trigger)) {
    return (text: text, caret: 1);
  }
  return _typedAt(text, triggerPosition(text, caret, kind), kind.trigger);
}

/// [text] with a whole completion typed where [kind]'s trigger goes: the
/// trigger, [name], and the trailing space that makes what follows arguments
/// rather than more name.
({String text, int caret}) completionInserted(
  String text,
  int? caret,
  CompletionKind kind,
  String name,
) =>
    _typedAt(text, triggerPosition(text, caret, kind), "${kind.trigger}$name ");

/// [text] with [token], up to [caret], replaced by [name] as its whole name.
({String text, int caret}) completionAccepted(
  String text,
  CompletionToken token,
  int caret,
  String name,
) {
  final typed = "${token.kind.trigger}$name ";
  return (
    text: text.replaceRange(token.start, caret, typed),
    caret: token.start + typed.length,
  );
}

/// What is dictated into a field at its caret. The utterance still being said
/// stands there as a draft, replaced as more of it is heard.
class DictatedWords implements DictationPad {
  DictatedWords(this._field);

  final ComposerText _field;
  ({int start, String text})? _draft;

  /// Short enough for any service: some refuse a long one outright.
  static const _longest = 400;

  /// The characters that stand for embeds in a field.
  static final _embeds = RegExp("[\uE000-\uF8FF]");

  @override
  String? get before {
    final text = _field.text;
    final end = _draft?.start ?? _field.caret ?? text.length;
    var start = 0;
    if (end > _longest) {
      start = end - _longest;
      // From a whole word on.
      while (start < end && !isCompletionSpace(text.codeUnitAt(start))) {
        start++;
      }
    }
    final written = text.substring(start, end).replaceAll(_embeds, " ").trim();
    return written.isEmpty ? null : written;
  }

  @override
  void hearing(String words) => _draft = _write(words);

  @override
  void heard(String words) {
    _write(words);
    settle();
  }

  @override
  void settle() => _draft = null;

  /// Puts [words] in the draft's place, and answers where they are. A draft
  /// the user has edited since is theirs, and is left alone.
  ({int start, String text})? _write(String words) {
    final draft = _draft;
    if (draft == null && words.isEmpty) return null;
    final text = _field.text;
    final caret = _field.caret ?? text.length;
    final start = draft?.start ?? caret;
    final end = start + (draft?.text.length ?? 0);
    if (end > text.length ||
        text.substring(start, end) != (draft?.text ?? "")) {
      return draft;
    }
    final rest = text.replaceRange(start, end, "");
    final written = words.isEmpty
        ? (text: rest, caret: start)
        : dictationInserted(rest, start, words);
    _field.edit(written.text, switch (caret) {
      _ when caret < start => caret,
      _ when caret > end => caret + written.caret - end,
      _ => written.caret,
    });
    return (start: start, text: written.text.substring(start, written.caret));
  }
}

/// [text] with [words] said at the [caret], or at the end where there is none,
/// spaced off what is either side.
({String text, int caret}) dictationInserted(
  String text,
  int? caret,
  String words,
) {
  final at = caret ?? text.length;
  final runsOn = at < text.length && !isCompletionSpace(text.codeUnitAt(at));
  return _typedAt(text, at, runsOn ? "$words " : words);
}

/// [typed] inserted at [at], spaced off a word it would otherwise run into.
({String text, int caret}) _typedAt(String text, int at, String typed) {
  final spaced = at > 0 && !isCompletionSpace(text.codeUnitAt(at - 1))
      ? " $typed"
      : typed;
  return (text: text.replaceRange(at, at, spaced), caret: at + spaced.length);
}

/// [text] as a goal: `/goal ` at its head, so what is already typed becomes
/// the objective. A message already a goal is left as it is.
String goalStarted(String text) {
  const head = "/goal ";
  if (text == "/goal") return head;
  if (text.startsWith(head)) return text;
  return "$head${text.trimLeft()}";
}

/// Where a `!` command runs before the shell has said: [workspace], in the
/// guest's own words where commands run in one under [guestRoot]. [home] is
/// the project workspace beside it, what the guest path is worded from.
String workingDirectoryFallback({
  required String workspace,
  required String? guestRoot,
  required String? home,
}) => guestRoot != null && home != null
    ? guestWorkspacePath(guestRoot, home, workspace)
    : workspace;
