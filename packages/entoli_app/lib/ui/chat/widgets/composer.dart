import "dart:async";

import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/fonts.dart";
import "package:entoli_core/view/widgets/attachment_chip.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/paper.dart";
import "package:entoli_core/view/chat/widgets/code_block.dart";
import "package:entoli_core/model/mime.dart" show pastedAttachment;
import "package:entoli_core/view/translation.dart";

import "../../../core/l10n/translation.dart";
import "../../../providers.dart";
import "../../widgets/completion_field.dart";
import "../../../app/composer.dart";
import "composer_controller.dart";
import "composer_embed.dart";
import "composer_menu.dart";
import "composer_words.dart";
import "dictation_button.dart";
import "tucked.dart";
export "../../../app/composer.dart" show SendCallback;

/// Where the composer puts a [ComposerAction]: a button of its own,
/// laid out by hand, or an entry of the `+` menu, divided by [_Plus.group].
sealed class _Place {
  const _Place();
}

class _Button extends _Place {
  const _Button();
}

class _Plus extends _Place {
  const _Plus(this.label, {this.icon, this.hint, required this.group});

  final Phrase label;
  final IconData? icon;
  final String? hint;
  final int group;
}

/// Exhaustive, with no default: a new action does not compile until it has a
/// place here, or is left out on purpose.
_Place _place(ComposerAction action) => switch (action) {
  ComposerAction.send ||
  ComposerAction.queue ||
  ComposerAction.stop ||
  ComposerAction.voice ||
  ComposerAction.cephalon => const _Button(),
  ComposerAction.attachImage => _Plus(
    Phrase((tr) => tr.chat.image),
    icon: Icons.image_outlined,
    group: 0,
  ),
  ComposerAction.takePhoto => _Plus(
    Phrase((tr) => tr.chat.camera),
    icon: Icons.photo_camera_outlined,
    group: 0,
  ),
  ComposerAction.attachFile => _Plus(
    Phrase((tr) => tr.shell.file),
    icon: Icons.attach_file,
    group: 0,
  ),
  ComposerAction.insertSkill => _Plus(
    CompletionKind.skill.label,
    hint: CompletionKind.skill.trigger,
    group: 1,
  ),
  ComposerAction.insertAgent => _Plus(
    CompletionKind.agent.label,
    hint: CompletionKind.agent.trigger,
    group: 1,
  ),
  ComposerAction.newGoal => _Plus(
    Phrase((tr) => tr.chat.newGoal),
    icon: Icons.track_changes,
    group: 2,
  ),
};

class _SendIntent extends Intent {
  const _SendIntent();
}

class _QueueIntent extends Intent {
  const _QueueIntent();
}

/// Ctrl/Cmd+V, and the menu's Paste, over the field's own paste: files on the
/// clipboard are attached, and anything else goes to the field. The field's action is
/// captured before the await, since it is only set for the call.
class _PasteAction extends Action<PasteTextIntent> {
  _PasteAction(this.attach);

  final Future<bool> Function() attach;

  @override
  Future<void> invoke(PasteTextIntent intent) async {
    final paste = callingAction;
    if (!await attach()) paste?.invoke(intent);
  }
}

/// Message composer with send/abort toggle. Calls onSend with the typed text
/// and whatever is attached, then clears both; calls onAbort when a turn is
/// running. While one runs, Send steers it and [onQueue] — the outlined
/// button beside Send, or Alt+Enter — holds the message for after it.
/// Typing `/` or `@` opens a menu of the app's commands or agents
/// above the field — that is [CompletionField]'s — and the `+` button also
/// attaches files.
///
/// Nothing here asks for the field's focus but [ComposerState.embed]. On
/// Android that is the keyboard coming up, and it comes up when the field is
/// tapped, or when the user chose Reply on a passage — which is asking to
/// write — and at no other time.
/// Dropping it again when the keyboard goes is `FocusFollowsKeyboard`'s, at the
/// root of the app.
class Composer extends ConsumerStatefulWidget {
  const Composer({
    super.key,
    required this.model,
    required this.binding,
    this.extra = const [],
  });

  /// The page's composer model. A chat's session owns it, and the page keeps
  /// this state across a switch to another chat, so it is followed rather
  /// than held. Its field is a [ComposerController]: the quotes and other
  /// embeds are in it, and what is sent is its `message`, never its `text`.
  final ComposerModel model;

  /// The turn this sends into and where it is. A null `workspace` draws no
  /// shell bar at all; otherwise the bar is live as a `cd` moves it, and
  /// copied whole on a tap.
  final ComposerBinding binding;

  /// Buttons of the page's own, before Send.
  final List<Widget> extra;

  @override
  ConsumerState<Composer> createState() => ComposerState();
}

class ComposerState extends ConsumerState<Composer> {
  final GlobalKey<CompletionFieldState> _field = GlobalKey();

  /// Held only so [embed] can put the caret in the field.
  final FocusNode _focus = FocusNode();

  /// This build resolves the field's decoration and the buttons either side
  /// of it, so it follows the model's shape and leaves Send's flips to the
  /// buttons' own builders.
  ComposerModel get _model => widget.model;
  ComposerController get _controller => _model.field.controller;
  late Listenable _sendState;

  void _adopt() {
    _model.addListener(_reshaped);
    _sendState = Listenable.merge([_model.canSend, _model.queues]);
  }

  /// Let [model] go, and the microphone with it: one left open over a message
  /// nobody is looking at is the bug.
  void _release(ComposerModel model) {
    model.removeListener(_reshaped);
    unawaited(model.dictation?.stop());
  }

  @override
  void initState() {
    super.initState();
    _adopt();
    _model.bind(widget.binding);
  }

  @override
  void didUpdateWidget(Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.model != oldWidget.model) {
      _release(oldWidget.model);
      _adopt();
    }
    _model.bind(widget.binding);
  }

  @override
  void dispose() {
    _release(_model);
    _focus.dispose();
    super.dispose();
  }

  void _reshaped() {
    if (mounted) setState(() {});
  }

  /// Attach what the clipboard holds other than text. False where it held
  /// none, and the paste is the field's.
  Future<bool> _pasteFiles() async {
    if (!widget.binding.attachments) return false;
    final files = await ref.read(clipboardFilesProvider).read();
    _add(files);
    return files.isNotEmpty;
  }

  /// A keyboard's image, which Android's keyboards hand over as content
  /// rather than through the clipboard.
  void _inserted(KeyboardInsertedContent content) {
    if (!widget.binding.attachments) return;
    final bytes = content.data;
    if (bytes == null) return;
    final name = Uri.tryParse(content.uri)?.pathSegments.lastOrNull;
    _add([
      pastedAttachment(
        bytes,
        name: name == null || name.isEmpty ? null : name,
        declared: content.mimeType,
      ),
    ]);
  }

  void _add(List<Attachment> files) {
    if (mounted) _model.attach(files);
  }

  /// Add [embed] to the message and put the caret on the line under it, so
  /// what is typed next answers it. Focused, unlike everything else here:
  /// choosing Reply is asking to write, and a caret left wherever the field
  /// last had one lands what is typed beside the card.
  void embed(ComposerEmbed embed) {
    _controller.append(embed);
    _focus.requestFocus();
  }

  void _submit({bool queue = false}) {
    if (!widget.binding.enabled || widget.binding.listening) return;
    _model.submit(queue: queue);
  }

  /// How many lines the field grows to before it scrolls: two more per embed,
  /// each taller than a line, up to four of them.
  int get _maxLines => 6 + 2 * _model.embeds.clamp(0, 4);

  Future<void> _run(ComposerAction action) async {
    await _model.run(action);
    if (action == ComposerAction.insertSkill ||
        action == ComposerAction.insertAgent) {
      _field.currentState?.reopen();
    }
  }

  bool _offered(ComposerAction action) => switch (action) {
    ComposerAction.attachImage ||
    ComposerAction.takePhoto ||
    ComposerAction.attachFile => widget.binding.attachments,
    ComposerAction.insertSkill ||
    ComposerAction.insertAgent ||
    ComposerAction.newGoal => widget.binding.commands,
    _ => true,
  };

  List<PopupMenuEntry<ComposerAction>> _plusMenu(BuildContext context) {
    final theme = Theme.of(context);
    final entries = <PopupMenuEntry<ComposerAction>>[];
    int? group;
    for (final action in ComposerAction.values) {
      if (action == ComposerAction.takePhoto && !_model.camera) continue;
      if (!_offered(action)) continue;
      if (_place(action) case final _Plus entry) {
        if (group != null && entry.group != group) {
          entries.add(const PopupMenuDivider());
        }
        group = entry.group;
        entries.add(_plusItem(theme, action, entry));
      }
    }
    return entries;
  }

  PopupMenuItem<ComposerAction> _plusItem(
    ThemeData theme,
    ComposerAction action,
    _Plus entry,
  ) => PopupMenuItem(
    value: action,
    child: Row(
      mainAxisAlignment: entry.hint == null
          ? MainAxisAlignment.start
          : MainAxisAlignment.spaceBetween,
      children: [
        if (entry.icon case final icon?) ...[
          Icon(icon, size: 18),
          const SizedBox(width: 12),
        ],
        Text(entry.label.said(context.tr)),
        if (entry.hint case final hint?) ...[
          const SizedBox(width: 24),
          Text(
            hint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shell = _model.mode == ComposerMode.shell;
    final wired = _model.mode == ComposerMode.callback;
    final embeds = _model.embeds;

    // A card floating over the foot of the conversation rather than a bar
    // ruled off under it; the card is the field's border.
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Paper(
        radius: Corners.composer,
        outlined: true,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: CompletionField(
            key: _field,
            focusNode: _focus,
            enabled: widget.binding.enabled && !_model.listening,
            controller: _controller,
            project: widget.binding.project,
            device: widget.binding.device,
            minLines: 1,
            maxLines: _maxLines,
            // The command in the face a command is read in, so what is about to
            // run looks like what it is while it is still being typed.
            style: shell ? codeBlockStyle(theme) : null,
            // A field's lines are held to the text's height unless told
            // otherwise, which would lay a card over the lines either side of
            // it; the strut is then a floor rather than the height.
            strutStyle: embeds > 0
                ? const StrutStyle(forceStrutHeight: false)
                : null,
            decoration: shell
                ? _shellField(theme)
                : wired
                ? _wiredField(theme)
                : _messageField.copyWith(
                    hintText: _model.listening
                        ? context.tr.chat.listening
                        : context.tr.chat.messageSentence,
                  ),
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter, control: true):
                  _SendIntent(),
              SingleActivator(LogicalKeyboardKey.enter, meta: true):
                  _SendIntent(),
              SingleActivator(LogicalKeyboardKey.enter, alt: true):
                  _QueueIntent(),
            },
            actions: {
              PasteTextIntent: _PasteAction(_pasteFiles),
              _SendIntent: CallbackAction<_SendIntent>(
                onInvoke: (_) =>
                    widget.binding.listening || !widget.binding.enabled
                    ? null
                    : _submit(),
              ),
              _QueueIntent: CallbackAction<_QueueIntent>(
                onInvoke: (_) => _submit(queue: true),
              ),
            },
            contentInsertionConfiguration: ContentInsertionConfiguration(
              onContentInserted: _inserted,
            ),
            contextMenuBuilder: (_, field) => ComposerMenu(field: field),
            // The menu spans the composer rather than the field, so what it
            // offers is not squeezed by the buttons either side.
            layout: CompletionLayout.menuOver(
              (menu, field) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  menu,
                  if (shell) _cwdBar(theme),
                  if (widget.binding.attachments &&
                      _model.attachments.isNotEmpty)
                    AttachmentStrip(
                      children: [
                        for (final (i, attachment)
                            in _model.attachments.indexed)
                          AttachmentChip.pending(
                            attachment,
                            onRemove: () => _model.unattach(i),
                          ),
                      ],
                    ),
                  Row(
                    children: [
                      if (widget.binding.attachments || widget.binding.commands)
                        Tucked(
                          shown: !_model.dictating,
                          alignment: Alignment.centerLeft,
                          // Each entry carries its action as its value, so it
                          // runs once the menu has closed rather than under it.
                          child: PopupMenuButton<ComposerAction>(
                            icon: const Icon(Icons.add),
                            tooltip: context.tr.chat.attachOrInsert,
                            onSelected: _run,
                            itemBuilder: _plusMenu,
                          ),
                        ),
                      Expanded(child: field),
                      if (widget.binding.dictation)
                        if (_model.dictation case final dictation?)
                          Tucked(
                            shown: _model.offersDictation,
                            child: DictationButton(
                              dictation,
                              key: ObjectKey(dictation),
                            ),
                          ),
                      ValueListenableBuilder<bool>(
                        valueListenable: _model.offersLaunch,
                        builder: (context, offered, child) => Tucked(
                          shown: offered && _model.voice,
                          child: child!,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: IconButton(
                            onPressed: _model.dictating
                                ? null
                                : () => _run(ComposerAction.voice),
                            icon: const Icon(Icons.graphic_eq),
                            tooltip: context.tr.chat.voiceMode,
                          ),
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: _model.offersLaunch,
                        builder: (context, offered, child) => Tucked(
                          shown: offered && _model.cephalon,
                          child: child!,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: IconButton(
                            onPressed: _model.dictating
                                ? null
                                : () => _run(ComposerAction.cephalon),
                            icon: const Icon(Icons.mouse_outlined),
                            tooltip: context.tr.chat.cephalonMode,
                          ),
                        ),
                      ),
                      // The quieter of the two ways to say something over a
                      // running turn, in the slot the voice button gives up:
                      // outlined beside the filled Send, which steers.
                      ValueListenableBuilder<bool>(
                        valueListenable: _model.queues,
                        builder: (context, queues, child) =>
                            Tucked(shown: queues, child: child!),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: IconButton.outlined(
                            onPressed: () => _run(ComposerAction.queue),
                            icon: const Icon(Icons.schedule_send),
                            tooltip: context.tr.chat.sendAfterThisTurnAlt,
                          ),
                        ),
                      ),
                      ...widget.extra,
                      const SizedBox(width: 8),
                      // Empty field while the agent speaks is Stop; anything
                      // typed is Send, which the turn reads at its next step —
                      // the room's rule is the controller's, and the button
                      // only names which of the two is on offer.
                      ListenableBuilder(
                        listenable: _sendState,
                        builder: (context, _) =>
                            widget.binding.agentSpeaking &&
                                !_model.canSend.value
                            ? IconButton.filled(
                                onPressed: () => _run(ComposerAction.stop),
                                icon: const Icon(Icons.stop),
                                tooltip: context.tr.common.stop,
                              )
                            : IconButton.filled(
                                onPressed:
                                    _model.canSend.value &&
                                        !widget.binding.listening &&
                                        widget.binding.enabled
                                    ? () => _run(ComposerAction.send)
                                    : null,
                                icon: Icon(
                                  shell
                                      ? Icons.play_arrow
                                      : wired
                                      ? Icons.auto_awesome
                                      : Icons.send,
                                ),
                                tooltip: _model.mode
                                    .sendLabel(
                                      queues: _model.queues.value,
                                      callback: _model.callback,
                                    )
                                    .said(context.tr),
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _messageField = InputDecoration(
    border: InputBorder.none,
    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    hintMaxLines: 1,
  );

  /// The same field, dressed as what it is about to do. Both borders are
  /// given, or it goes back to the ordinary outline the moment it takes focus —
  /// which is exactly while a command is being typed.
  InputDecoration _shellField(ThemeData theme) {
    OutlineInputBorder outline(double width) => OutlineInputBorder(
      borderSide: BorderSide(color: theme.colorScheme.tertiary, width: width),
    );
    return _messageField.copyWith(
      hintText: ComposerMode.shell.hint!.said(context.tr),
      prefixIcon: Icon(
        Icons.terminal,
        size: 18,
        color: theme.colorScheme.tertiary,
      ),
      filled: true,
      fillColor: theme.colorScheme.surfaceContainerHighest,
      enabledBorder: outline(1),
      focusedBorder: outline(2),
    );
  }

  /// The field dressed for a callback: a hint and an icon, nothing more. A
  /// callback is not sent to a model and runs nothing on the machine — the
  /// command's dressing would say more than is true.
  InputDecoration _wiredField(ThemeData theme) => _messageField.copyWith(
    hintText: ComposerMode.callback.hint?.said(context.tr),
    prefixIcon: Icon(
      Icons.auto_awesome,
      size: 18,
      color: theme.colorScheme.primary,
    ),
  );

  /// Where a `!` command is about to run: the shell's own directory, live,
  /// since a `cd` in an earlier one moved it. The completion menu's dressing,
  /// one row of it, and a tap copies the whole path out.
  Widget _cwdBar(ThemeData theme) {
    final workspace = widget.binding.workspace;
    if (workspace == null) return const SizedBox.shrink();
    final notifier = ref.watch(
      chatShellCwdProvider((
        workspace: workspace,
        workspaceHome: widget.binding.workspaceHome,
      )),
    );
    // What stands in for the shell having said nothing yet, in the row's own
    // words: the guest's vocabulary where this shell has one, so a chat
    // reopened before its next command says where the command will run and
    // not the host path it is keyed by.
    final fallback = workingDirectoryFallback(
      workspace: workspace,
      guestRoot: ref.watch(shellProvider).guestRoot,
      home: widget.binding.workspaceHome,
    );
    Widget row(String? live) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      constraints: const BoxConstraints(minHeight: 32),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => copyToClipboard(
          context,
          live ?? fallback,
          said: context.tr.chat.copiedWorkingDirectory,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(
                Icons.terminal,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  live ?? fallback,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: monoFamily,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (notifier == null) return row(null);
    return ValueListenableBuilder<String?>(
      valueListenable: notifier,
      builder: (context, value, _) => row(value),
    );
  }
}
