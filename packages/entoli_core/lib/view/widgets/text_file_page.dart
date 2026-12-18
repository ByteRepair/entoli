import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:re_editor/re_editor.dart";

import "../../model/l10n/translation.dart";
import "../code_grammars.dart" show grammarOfFile;
import "../../model/formatting.dart";
import "../../model/workspace.dart";
import "../../transcript/handoff.dart";
import "../../transcript/storage.dart";
import "../translation.dart";
import "busy.dart";
import "dialogs.dart";
import "discard_guard.dart";
import "document_view.dart";
import "editor_completion.dart";
import "editor_document.dart";
import "editor_kind.dart";
import "editor_toolbar.dart";
import "empty_pane.dart";
import "page_bar.dart";

export "editor_caret.dart";
export "editor_document.dart";
export "editor_kind.dart";
export "editor_look.dart";
export "editor_toolbar.dart";
export "editor_typing.dart";

/// Opens [path], on this device, in [TextFilePage]. With [popsBinary], answers
/// true where its bytes are not text, for the caller to hand it off.
Future<bool?> openTextFile(
  BuildContext context,
  String path,
  String name, {
  bool readOnly = false,
  bool popsBinary = false,
}) {
  final workspace = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(workspaceProvider);
  return Navigator.of(context).push(
    MaterialPageRoute<bool>(
      builder: (_) => TextFilePage(
        document: FileDocument(path, workspace: workspace),
        name: name,
        readOnly: readOnly,
        popsBinary: popsBinary,
      ),
    ),
  );
}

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
    this.kind = EditorKind.file,
  });

  final EditorDocument document;
  final String name;

  /// Whether a file whose bytes are not text pops `true` for the caller to
  /// hand off, rather than saying so here.
  final bool popsBinary;

  final bool readOnly;
  final CompletionSource? completions;
  final EditorKind kind;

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
    title: TextFileView.discardTitle.said(context.tr),
    message: TextFileView.discardMessage(context.tr, widget.name),
    child: TextFileView(
      document: widget.document,
      name: widget.name,
      readOnly: widget.readOnly,
      completions: widget.completions,
      kind: widget.kind,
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
    this.banner,
    this.completions,
    this.kind = EditorKind.file,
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

  /// Under the bar.
  final Widget? banner;

  /// What the editor offers as it is typed in: see `editor_completion.dart`.
  final CompletionSource? completions;

  final EditorKind kind;

  /// What leaving a file with unsaved edits asks, wherever it is left from.
  static final discardTitle = Phrase((tr) => tr.view.discardYourChanges);
  static String discardMessage(Translations tr, String name) =>
      tr.view.nameHasEditsThatHave(name: name);

  @override
  ConsumerState<TextFileView> createState() => _TextFileViewState();
}

class _TextFileViewState extends ConsumerState<TextFileView>
    implements EditorControls, DocumentHost {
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
    _load();
  }

  @override
  void didUpdateWidget(TextFileView old) {
    super.didUpdateWidget(old);
    if (widget.completions case final source?) _completion?.source = source;
  }

  @override
  void dispose() {
    _busy.dispose();
    _completion?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final content = await widget.document.read();
      if (!mounted) return;
      // The name said text and the bytes disagree. The caller hands it off,
      // and stays on screen to say so if that fails.
      if (content == null) {
        if (widget.onNotText case final notText?) return notText();
        return setState(() => _error = context.tr.view.itIsNotAText);
      }
      if (content.truncated) return setState(() => _content = content);
      final controller = documentController(content.text);
      widget.kind.caret.place(controller);
      // Placed before the editor is laid out, which is when it can scroll there.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => controller.makeCursorVisible(),
      );
      controller.addListener(_changed);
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

  @override
  Future<void> openElsewhere() async {
    if (document.pathOnDevice case final path?) {
      await whileBusy(
        context,
        _busy,
        () => ref.read(fileHandoffProvider).open(path),
      );
    }
  }

  @override
  Future<void> save() => document.save(_controller!.text, this);

  // What the document's save reports back.

  @override
  Future<void> whileWriting(Future<void> Function() write) =>
      whileBusy(context, _busy, write);

  @override
  void savedInPlace(String text) {
    if (!mounted) return;
    setState(() {
      _saved = text;
      _markDirty(_controller!.text != text);
    });
    notify(context, context.tr.view.savedName(name: widget.name));
  }

  @override
  void handBack(String text) {
    // Not edited any more, so leaving does not ask.
    _markDirty(false);
    Navigator.of(context).pop(text);
  }

  /// Past the cap only the head was read, which is not the file, so there is
  /// no controller and the document reads the whole for the clipboard.
  @override
  Future<void> copy() => whileBusy(context, _busy, () async {
    final text = await document.copyText(_controller?.text);
    if (mounted) {
      await copyToClipboard(
        context,
        text,
        said: context.tr.view.copiedName(name: widget.name),
      );
    }
  });

  // What the toolbar sees of the editor, beside save, copy and openElsewhere.

  @override
  EditorDocument get document => widget.document;

  @override
  EditorCompletion? get completion => _completion;

  @override
  bool get editable => !widget.readOnly;

  @override
  bool get canSave => editable && (_dirty || document.savableUnchanged);

  /// Markdown previews rendered; everything else is the editor, read-only
  /// until Edit.
  @override
  bool get showsSource => _editing || !_markdown;

  @override
  bool get editing => _editing;

  @override
  set editing(bool editing) => setState(() => _editing = editing);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PageBar(
        leading: widget.leading,
        onBack: widget.onBack,
        title: _dirty ? "${widget.name} •" : widget.name,
        actions: _controller == null
            ? const []
            : widget.kind.actions(
                context,
                ref,
                this,
                spread: widget.spreadMenu,
              ),
      ),
      body: Column(
        children: [
          ?widget.banner,
          BusyBar(_busy),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_error != null) {
      return EmptyPane(
        icon: Icons.error_outline,
        title: context.tr.view.thatFileCouldNotBe,
        detail: "$_error",
        action: TextButton(
          onPressed: _retry,
          child: Text(context.tr.common.tryAgain),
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
        title: context.tr.view.tooLargeToShowHere,
        detail: document.opensElsewhere
            ? context.tr.view.filesOverSizeOpenIn(
                size: formatSize(textViewLimit),
              )
            : context.tr.view.filesOverSizeAreNot(
                size: formatSize(textViewLimit),
              ),
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (document.opensElsewhere)
              FilledButton.icon(
                onPressed: openElsewhere,
                icon: const Icon(Icons.open_in_new),
                label: Text(context.tr.view.openInAnotherApp),
              ),
            OutlinedButton.icon(
              onPressed: copy,
              icon: const Icon(Icons.copy_all_outlined),
              label: Text(context.tr.view.copyText),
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
      look: widget.kind.look,
      typing: widget.kind.typing,
      placeholder: widget.document.hint,
      shortcuts: {
        SingleActivator(LogicalKeyboardKey.keyS, control: !mod, meta: mod): () {
          if (_editing && _dirty && editable) save();
        },
      },
    );
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }
}
