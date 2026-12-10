import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:re_editor/re_editor.dart";
import "package:re_highlight/styles/github-dark.dart";
import "package:re_highlight/styles/github.dart";

import "../../model/editor_preferences.dart";
import "../../transcript/editor_preferences.dart";
import "../../transcript/handoff.dart";
import "../code_grammars.dart" show grammarOfFile;
import "../chat/widgets/markdown_text.dart";
import "../translation.dart";
import "editor_completion.dart";
import "editor_style.dart";
import "keyboard_autocorrect.dart";

/// An editor's controller over [text], keeping the line break the text was
/// written with: its `text` is then what a save writes back.
CodeLineEditingController documentController(String text) =>
    CodeLineEditingController.fromText(
      text,
      CodeLineOptions(
        lineBreak: text.contains("\r\n")
            ? TextLineBreak.crlf
            : TextLineBreak.lf,
      ),
    );

/// A document's text as the whole of a page: markdown rendered while it is
/// read, anything else in `re_editor`'s editor, read-only until [editing].
/// The caller owns [controller] and hears its edits there.
class DocumentEditor extends ConsumerWidget {
  const DocumentEditor({
    super.key,
    required this.controller,
    required this.name,
    required this.markdown,
    this.editing = false,
    this.placeholder,
    this.shortcuts = const {},
    this.completion,
    this.style = const CodeStyle(),
  });

  final CodeLineEditingController controller;

  /// The file's name, which says how it is highlighted.
  final String name;

  /// Rendered rather than shown as source while it is read.
  final bool markdown;
  final bool editing;
  final String? placeholder;

  /// The page's own keys, beside the reading ones.
  final Map<ShortcutActivator, VoidCallback> shortcuts;

  /// Autocomplete while editing, its menu under the text.
  final EditorCompletion? completion;

  final EditorStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mod = Theme.of(context).platform == TargetPlatform.macOS;
    SingleActivator key(LogicalKeyboardKey k) =>
        SingleActivator(k, control: !mod, meta: mod);
    final preferences = ref.watch(editorPreferencesProvider);
    final change = ref.read(editorPreferencesProvider.notifier);
    return CallbackShortcuts(
      bindings: {
        ...shortcuts,
        key(LogicalKeyboardKey.equal): () => change.scaleBy(0.1),
        key(LogicalKeyboardKey.minus): () => change.scaleBy(-0.1),
        key(LogicalKeyboardKey.digit0): () => change.scaleTo(1),
        if (style.followsPreferences)
          const SingleActivator(LogicalKeyboardKey.keyW, alt: true):
              change.toggleWrap,
      },
      // While editing the editor takes the focus itself, and an autofocus
      // here would win it from under it.
      child: Focus(
        autofocus: !editing,
        child: ListenableBuilder(
          listenable: Listenable.merge([?completion?.opened]),
          builder: (context, _) {
            final text = controller.text;
            if (text.isEmpty && !editing) {
              return Center(
                child: Text(placeholder ?? context.tr.view.thisFileIsEmpty),
              );
            }
            if (!editing && markdown) {
              return _markdown(context, ref, text, preferences.textScale);
            }
            return switch (completion) {
              final completion? when editing => Column(
                children: [
                  Expanded(child: _editor(context, preferences)),
                  CompletionMenu(completion: completion),
                ],
              ),
              _ => _editor(context, preferences),
            };
          },
        ),
      ),
    );
  }

  Widget _markdown(
    BuildContext context,
    WidgetRef ref,
    String text,
    double scale,
  ) {
    return MediaQuery.withClampedTextScaling(
      minScaleFactor: scale,
      maxScaleFactor: scale,
      child: SelectionArea(
        child: Scrollbar(
          child: SingleChildScrollView(
            primary: true,
            padding: const EdgeInsets.all(16),
            child: MarkdownText(
              text,
              onTapLink: (href) {
                final uri = Uri.tryParse(href);
                // A relative link names a workspace file, which is no URL.
                if (uri != null && uri.hasScheme) {
                  ref.read(linkOpenerProvider).open(context, uri);
                }
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _editor(BuildContext context, EditorPreferences preferences) {
    final theme = Theme.of(context);
    final base = style.textStyle(theme);
    final fontSize = base.fontSize! * preferences.textScale;
    final grammar = grammarOfFile(name);
    final scheme = theme.colorScheme;
    return KeyboardAutocorrect(
      enabled: style.autocorrects(preferences),
      child: CodeEditor(
        // Keyed so flipping read-only rebuilds the field with the caret it
        // should have, rather than carrying focus over from a read.
        key: ValueKey(editing),
        controller: controller,
        readOnly: !editing,
        autofocus: editing,
        hint: placeholder,
        wordWrap: style.wraps(preferences),
        shortcutOverrideActions: completion?.keyActions,
        padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
        style: CodeEditorStyle(
          fontSize: fontSize,
          fontFamily: base.fontFamily,
          fontFamilyFallback: base.fontFamilyFallback,
          fontHeight: base.height,
          textColor: scheme.onSurface,
          backgroundColor: scheme.surface,
          selectionColor: scheme.primary.withValues(alpha: 0.3),
          cursorColor: scheme.primary,
          cursorLineColor: editing ? scheme.surfaceContainerHighest : null,
          codeTheme: grammar == null
              ? null
              : CodeHighlightTheme(
                  languages: {
                    grammar.name: CodeHighlightThemeMode(mode: grammar.mode),
                  },
                  theme: theme.brightness == Brightness.dark
                      ? githubDarkTheme
                      : githubTheme,
                ),
        ),
        indicatorBuilder: (context, editing, chunks, notifier) => Row(
          children: [
            DefaultCodeLineNumber(
              controller: editing,
              notifier: notifier,
              textStyle: base.copyWith(
                fontSize: fontSize,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
              focusedTextStyle: base.copyWith(
                fontSize: fontSize,
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
