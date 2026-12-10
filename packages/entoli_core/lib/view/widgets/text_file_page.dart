import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:re_editor/re_editor.dart";

import "../../model/l10n/phrases.dart";
import "../code_grammars.dart" show grammarOfFile;
import "../../model/formatting.dart";
import "../../model/l10n/translation.dart";
import "../../model/workspace.dart";
import "../../transcript/handoff.dart";
import "../translation.dart";
import "busy.dart";
import "dialogs.dart";
import "discard_guard.dart";
import "document_view.dart";
import "editor_completion.dart";
import "editor_document.dart";
import "empty_pane.dart";
import "page_bar.dart";

export "editor_document.dart";

/// Opens [path] in [TextFilePage] where no caller is left to hand a file
/// whose bytes are not text to another app.
Future<void> openTextFile(BuildContext context, String path, String name) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TextFilePage(
          document: FileDocument(path),
          name: name,
          popsBinary: false,
        ),
      ),
    );

/// [TextFileView] as a page of its own, which asks before leaving with
/// unsaved edits.
class TextFilePage extends StatefulWidget {
  const TextFilePage({
    super.key,
    required this.document,
    required this.name,
    this.popsBinary = true,
    this.readOnly = false,
    this.completions,
  });

  final EditorDocument document;
  final String name;

  /// Whether a file whose bytes are not text pops `true` for the caller to
  /// hand off, rather than saying so here.
  final bool popsBinary;

  final bool readOnly;
  final CompletionSource? completions;

  @override
  State<TextFilePage> createState() => _TextFilePageState();
}

class _TextFilePageState extends State<TextFilePage> {
  final _edited = ValueNotifier(false);

  @override
  void dispose() {
    _edited.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DiscardGuard(
    edited: () => _edited.value,
    title: context.tr(TextFileView.discardTitle),
    message: TextFileView.discardMessage(context.tr, widget.name),
    child: TextFileView(
      document: widget.document,
      name: widget.name,
      readOnly: widget.readOnly,
      completions: widget.completions,
      edited: _edited,
      onNotText: widget.popsBinary
          ? () => Navigator.of(context).pop(true)
          : null,
    ),
  );
}

/// A text file, read and edited in the app rather than handed to another —
/// a workspace file, or an instruction file the user linked — with its own
/// bar. Wherever it is shown: a page of its own ([TextFilePage]) or the
/// workspace explorer's main view. See
/// `packages/entoli_core/lib/view/workspace/AGENTS.md`, "The workspace
/// explorer".
class TextFileView extends ConsumerStatefulWidget {
  const TextFileView({
    super.key,
    required this.document,
    required this.name,
    this.readOnly = false,
    this.edited,
    this.onNotText,
    this.leading = PageLeading.back,
    this.onBack,
    this.spreadMenu = false,
    this.completions,
  });

  final EditorDocument document;

  /// What the bar says. The caller already has it.
  final String name;

  /// Read and never edited: a file of a chat shared from someone else.
  final bool readOnly;

  /// Kept saying whether there are unsaved edits, for whoever has to ask
  /// before the file is left.
  final ValueNotifier<bool>? edited;

  /// What a file whose bytes are not text does, the name having said text:
  /// handed back to the caller to hand off. Null says so here.
  final VoidCallback? onNotText;

  /// The bar's way out, as `PageBar` takes it.
  final PageLeading leading;
  final VoidCallback? onBack;

  /// Every entry of the More menu as a button of its own in the bar: where
  /// the view has the width, beside a docked sidebar.
  final bool spreadMenu;

  /// What the editor offers as it is typed in: see `editor_completion.dart`.
  final CompletionSource? completions;

  /// What leaving a file with unsaved edits asks, wherever it is left from.
  static const discardTitle = ViewPhrase.discardYourChanges;
  static String discardMessage(Translation tr, String name) =>
      tr(ViewPhrase.nameHasEditsThatHave, {"name": name});

  @override
  ConsumerState<TextFileView> createState() => _TextFileViewState();
}

class _TextFileViewState extends ConsumerState<TextFileView> {
  WorkspaceText? _content;
  Object? _error;
  final _busy = ValueNotifier(false);
  CodeLineEditingController? _controller;
  EditorCompletion? _completion;
  late final _grammarName = widget.document.grammarName(widget.name);
  late final _markdown = grammarOfFile(_grammarName)?.name == "markdown";

  /// A draft is opened to be written; a file to be read first.
  late bool _editing = widget.document.opensEditing;

  /// What is on disk, as the editor would write it back: the controller
  /// normalises line breaks to the one it was given, so comparing against the
  /// file as read would call a mixed-break file changed before a key was
  /// pressed.
  String _saved = "";
  CodeLines? _lines;
  bool _dirty = false;

  /// [_dirty] for whoever holds [TextFileView.edited] too.
  void _markDirty(bool dirty) {
    _dirty = dirty;
    widget.edited?.value = dirty;
  }

  @override
  void initState() {
    super.initState();
    DocumentReading.wrap.addListener(_rewrap);
    _load();
  }

  /// Alt+W flips it in the editor, and the menu's tick follows.
  void _rewrap() => setState(() {});

  @override
  void didUpdateWidget(TextFileView old) {
    super.didUpdateWidget(old);
    if (widget.completions case final source?) _completion?.source = source;
  }

  @override
  void dispose() {
    DocumentReading.wrap.removeListener(_rewrap);
    _busy.dispose();
    _completion?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final content = await widget.document.read(ref);
      if (!mounted) return;
      // The name said text and the bytes disagree. The caller hands it off,
      // and stays on screen to say so if that fails.
      if (content == null) {
        if (widget.onNotText case final notText?) return notText();
        return setState(() => _error = context.tr(ViewPhrase.itIsNotAText));
      }
      if (content.truncated) return setState(() => _content = content);
      final controller = documentController(content.text)
        ..addListener(_changed);
      _completion?.dispose();
      _controller?.dispose();
      setState(() {
        _content = content;
        _controller = controller;
        _completion = switch (widget.completions) {
          final source? => EditorCompletion(controller, source),
          null => null,
        };
        _lines = controller.codeLines;
        _saved = controller.text;
        _markDirty(false);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _changed() {
    // The controller notifies on every caret move too, and `text` joins the
    // whole document; a selection change keeps the same lines.
    final lines = _controller!.codeLines;
    if (identical(lines, _lines)) return;
    _lines = lines;
    final dirty = _controller!.text != _saved;
    if (dirty != _dirty) setState(() => _markDirty(dirty));
  }

  /// Only a file has somewhere else to open.
  Future<void> _handOff() async {
    if (widget.document case final FileDocument file) {
      await whileBusy(
        context,
        _busy,
        () => ref.read(fileHandoffProvider).open(file.path),
      );
    }
  }

  /// A file is written and stays open; a draft goes back to its page.
  Future<void> _save() async {
    final text = _controller!.text;
    switch (widget.document) {
      case FileDocument file:
        await whileBusy(context, _busy, () async {
          await file.write(ref, text);
          if (!mounted) return;
          setState(() {
            _saved = text;
            _markDirty(_controller!.text != text);
          });
          notify(
            context,
            context.tr(ViewPhrase.savedName, {"name": widget.name}),
          );
        });
      case DraftDocument():
        // Not edited any more, so leaving does not ask.
        _markDirty(false);
        Navigator.of(context).pop(text);
    }
  }

  /// Past the cap only the head was read, which is not the file, so nothing of
  /// it is shown or edited.
  bool get _tooLarge => _content?.truncated ?? false;

  /// The whole file, read now for the clipboard alone when it is too large to
  /// have been read for the page.
  Future<void> _copy() => whileBusy(context, _busy, () async {
    final text = switch (widget.document) {
      FileDocument file when _tooLarge => await file.readWhole(ref),
      _ => _controller!.text,
    };
    if (mounted) {
      await copyToClipboard(
        context,
        text,
        said: context.tr(ViewPhrase.copiedName, {"name": widget.name}),
      );
    }
  });

  /// Markdown previews rendered; everything else is the editor, read-only
  /// until Edit.
  bool get _showsEditor => _editing || !_markdown;

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final starters = _completion?.starters ?? const [];
    return Scaffold(
      appBar: PageBar(
        leading: widget.leading,
        onBack: widget.onBack,
        title: _dirty ? "${widget.name} •" : widget.name,
        actions: [
          if (_editing && starters.isNotEmpty)
            PageAction.menu(
              icon: Icons.add,
              label: context.tr(ViewPhrase.insert),
              items: [
                for (final starter in starters)
                  PageMenuItem(
                    label: starter.label,
                    hint: starter.hint,
                    onSelected: () => _completion!.start(starter),
                  ),
              ],
            ),
          if (controller != null)
            PageAction.overflow(
              pinned: [
                if (_editing) ...[
                  PageMenuItem(
                    label: context.tr(widget.document.saveLabel),
                    icon: Icons.save_outlined,
                    enabled: _dirty || widget.document.savableUnchanged,
                    onSelected: _save,
                  ),
                  PageMenuItem(
                    label: context.tr(ViewPhrase.preview),
                    icon: Icons.visibility_outlined,
                    onSelected: () => setState(() => _editing = false),
                  ),
                ] else if (!widget.readOnly)
                  PageMenuItem(
                    label: context.tr(CommonPhrase.edit),
                    icon: Icons.edit_outlined,
                    onSelected: () => setState(() => _editing = true),
                  ),
              ],
              items: _moreItems(),
              spread: widget.spreadMenu,
            ),
        ],
      ),
      body: Column(
        children: [
          BusyBar(_busy),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  /// Each with an icon, for when they are spread over the bar.
  List<PageMenuItem> _moreItems() => [
    if (_showsEditor)
      PageMenuItem(
        label: context.tr(ViewPhrase.wrapLines),
        icon: Icons.wrap_text,
        checked: DocumentReading.wrap.value,
        onSelected: () =>
            DocumentReading.wrap.value = !DocumentReading.wrap.value,
      ),
    PageMenuItem(
      label: context.tr(ViewPhrase.textSize),
      icon: Icons.format_size,
      onSelected: _pickTextSize,
    ),
    PageMenuItem(
      label: context.tr(CommonPhrase.copy),
      icon: Icons.copy_all_outlined,
      onSelected: _copy,
    ),
    if (widget.document is FileDocument)
      PageMenuItem(
        label: context.tr(ViewPhrase.openInAnotherApp),
        icon: Icons.open_in_new,
        onSelected: _handOff,
      ),
  ];

  /// A slider rather than two menu entries, since a menu closes on every step.
  void _pickTextSize() => showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: ValueListenableBuilder(
          valueListenable: DocumentReading.textScale,
          builder: (context, scale, _) => Row(
            children: [
              const Icon(Icons.text_decrease),
              Expanded(
                child: Slider(
                  value: scale,
                  min: DocumentReading.minScale,
                  max: DocumentReading.maxScale,
                  divisions: 18,
                  label: "${(scale * 100).round()}%",
                  onChanged: DocumentReading.scaleTo,
                ),
              ),
              const Icon(Icons.text_increase),
              TextButton(
                onPressed: () => DocumentReading.scaleTo(1),
                child: Text(context.tr(CommonPhrase.reset)),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _body() {
    if (_error != null) {
      return EmptyPane(
        icon: Icons.error_outline,
        title: context.tr(ViewPhrase.thatFileCouldNotBe),
        detail: "$_error",
        action: TextButton(
          onPressed: _retry,
          child: Text(context.tr(CommonPhrase.tryAgain)),
        ),
      );
    }
    final content = _content;
    if (content == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (content.truncated) {
      return EmptyPane(
        icon: Icons.description_outlined,
        title: context.tr(ViewPhrase.tooLargeToShowHere),
        detail: context.tr(ViewPhrase.filesOverSizeOpenIn, {
          "size": formatSize(textViewLimit),
        }),
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: _handOff,
              icon: const Icon(Icons.open_in_new),
              label: Text(context.tr(ViewPhrase.openInAnotherApp)),
            ),
            OutlinedButton.icon(
              onPressed: _copy,
              icon: const Icon(Icons.copy_all_outlined),
              label: Text(context.tr(ViewPhrase.copyText)),
            ),
          ],
        ),
      );
    }
    final mod = Theme.of(context).platform == TargetPlatform.macOS;
    return DocumentEditor(
      controller: _controller!,
      name: _grammarName,
      markdown: _markdown,
      editing: _editing,
      completion: _completion,
      placeholder: widget.document.hint,
      shortcuts: {
        SingleActivator(LogicalKeyboardKey.keyS, control: !mod, meta: mod): () {
          if (_editing && _dirty) _save();
        },
      },
    );
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }
}
