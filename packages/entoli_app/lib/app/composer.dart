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
  voice,

  /// Hand the desktop to Cephalon, from the chat.
  cephalon,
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

/// Whether a composer can be written in now.
enum Intake {
  open,

  /// Nothing is there to take it yet, as while Cephalon's driver starts.
  closed,

  /// A microphone outside the composer has it: no typing and no Send.
  listening,
}

/// What may be composed, and so what the composer offers.
sealed class ComposerInput {
  const ComposerInput();

  Intake get intake;

  /// Whether [action] makes something that can be sent from here.
  bool offers(ComposerAction action);

  /// What [text] is.
  ({ComposerMode mode, WiredCall? callback}) read(String text);

  /// Those of [files] that can go with it.
  List<Attachment> taken(List<Attachment> files);
}

/// A message to the agent: files, `/` commands and `!` shell lines too.
final class MessageInput extends ComposerInput {
  const MessageInput();

  @override
  Intake get intake => Intake.open;

  @override
  bool offers(ComposerAction action) => true;

  @override
  ({ComposerMode mode, WiredCall? callback}) read(String text) {
    if (shellBypassCommand(text) != null) {
      return (mode: ComposerMode.shell, callback: null);
    }
    final wired = wiredSkillFromText(text);
    return (
      mode: wired == null ? ComposerMode.message : ComposerMode.callback,
      callback: wired,
    );
  }

  @override
  List<Attachment> taken(List<Attachment> files) => files;
}

/// Words and nothing else, as Cephalon's bar takes.
final class WordsInput extends ComposerInput {
  const WordsInput(this.intake);

  @override
  final Intake intake;

  @override
  bool offers(ComposerAction action) => switch (action) {
    ComposerAction.attachImage ||
    ComposerAction.takePhoto ||
    ComposerAction.attachFile ||
    ComposerAction.insertSkill ||
    ComposerAction.insertAgent ||
    ComposerAction.newGoal => false,
    ComposerAction.send ||
    ComposerAction.queue ||
    ComposerAction.stop ||
    ComposerAction.voice ||
    ComposerAction.cephalon => true,
  };

  @override
  ({ComposerMode mode, WiredCall? callback}) read(String text) =>
      (mode: ComposerMode.message, callback: null);

  @override
  List<Attachment> taken(List<Attachment> files) => const [];

  @override
  bool operator ==(Object other) =>
      other is WordsInput && other.intake == intake;

  @override
  int get hashCode => intake.hashCode;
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
    this.onCephalon,
    this.input = const MessageInput(),
    this.project,
    this.device,
    this.workspace,
    this.workspaceHome,
  });

  /// A participant is speaking: Send becomes Stop.
  final bool agentSpeaking;

  /// What may be composed here.
  final ComposerInput input;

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

  /// Launches Cephalon; null where this device cannot be driven.
  final VoidCallback? onCephalon;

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
/// dictation change. [canSend], [queues] and [offersLaunch] are notifiers of
/// their own, since they flip on keystrokes and only the buttons draw them.
class ComposerModel extends ChangeNotifier {
  ComposerModel(
    this.field, {
    required this.pick,
    this.camera = false,
    this.dictation,
  }) {
    field.addListener(_sync);
    dictation?.addListener(_changed);
    _sync();
  }

  /// Runs the platform's picker: the files the user chose.
  final Future<List<Attachment>> Function(AttachmentKind kind) pick;

  /// Whether [ComposerAction.takePhoto] has a camera to open.
  final bool camera;

  /// What is spoken into [field] rather than typed, null for none. This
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
        binding.input != _turn.input ||
        (binding.onVoice == null) != (_turn.onVoice == null) ||
        (binding.onCephalon == null) != (_turn.onCephalon == null);
    _turn = binding;
    if (changed) {
      _sync(notify: false);
      notifyListeners();
    }
  }

  /// Whether [action] is offered under this binding and model.
  bool offers(ComposerAction action) =>
      _turn.input.offers(action) &&
      (action != ComposerAction.takePhoto || camera);

  /// A participant is speaking: an empty field's button is Stop.
  bool get speaking => _turn.agentSpeaking;

  /// Voice mode can be opened from here.
  bool get voice => _turn.onVoice != null;

  /// Cephalon can be launched from here.
  bool get cephalon => _turn.onCephalon != null;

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

  /// Whether a launcher, voice mode's or Cephalon's, may be drawn where its
  /// callback is bound: over an empty field with no turn running. Held as it
  /// was while [dictating], since words landing would take it away and slide
  /// the X beside it out from under the pointer.
  final ValueNotifier<bool> offersLaunch = ValueNotifier(false);

  /// [dictation] is on.
  bool get dictating => dictation?.isOn ?? false;

  /// The field is a microphone's, [dictation] or one outside: nothing else
  /// edits it meanwhile.
  bool get listening => dictating || _turn.input.intake == Intake.listening;

  /// Whether the field can be typed in and sent from.
  bool get acceptsInput => _turn.input.intake == Intake.open;

  /// Whether the dictation button is drawn.
  bool get offersDictation => dictation != null && (dictating || !speaking);

  @override
  void dispose() {
    field.removeListener(_sync);
    dictation?.dispose();
    canSend.dispose();
    queues.dispose();
    offersLaunch.dispose();
    super.dispose();
  }

  /// Run [action]. Exhaustive, so a new action does not compile until it
  /// does something here.
  Future<void> run(ComposerAction action) async {
    if (!offers(action)) return;
    switch (action) {
      case ComposerAction.send:
        submit();
      case ComposerAction.queue:
        submit(queue: true);
      case ComposerAction.stop:
        _turn.onAbort();
      case ComposerAction.voice:
        _turn.onVoice?.call();
      case ComposerAction.cephalon:
        _turn.onCephalon?.call();
      case ComposerAction.attachImage:
        attach(await pick(AttachmentKind.image));
      case ComposerAction.takePhoto:
        attach(await pick(AttachmentKind.photo));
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

  void _sync({bool notify = true}) {
    _refresh();
    // The field's text rather than the message: an embed is never `!` or a
    // `/skill`, so the answer is the same without writing the message out.
    final (:mode, callback: wired) = _turn.input.read(field.text);
    final embeds = field.embedCount;
    final reshaped = mode != _mode || embeds != _embeds || wired != _callback;
    _mode = mode;
    _callback = wired;
    _embeds = embeds;
    if (reshaped && notify) notifyListeners();
  }

  void _refresh() {
    final worth = worthSending;
    canSend.value = worth;
    if (!dictating) offersLaunch.value = !speaking && !worth;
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
    final taken = _turn.input.taken(files);
    if (taken.isEmpty) return;
    _attachments.addAll(taken);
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
    _attachments.insertAll(0, _turn.input.taken(attachments));
    _changed();
  }

  /// Send what is composed, or with [queue] hold it for after the running
  /// turn where [queues] says that is on offer; then clear both. Nothing where
  /// nothing is worth sending, since a key reaches here without passing the
  /// button.
  void submit({bool queue = false}) {
    if (!acceptsInput || !worthSending) return;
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

/// [text] with [words] put [at] a caret, spaced off what is either side.
({String text, int caret}) wordsInserted(String text, int at, String words) {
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
