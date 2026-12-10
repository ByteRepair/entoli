import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart" show CompletionKind;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/view/chat/widgets/markdown_text.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/text_file_page.dart";

import "../../core/l10n/phrases.dart";
import "../../providers.dart" show completionsProvider;
import "prompt_completions.dart";
import "resettable_field.dart";

/// Prose the model reads — a trigger's prompt, an agent's system prompt, a
/// set of instructions — shown as the chat will render it, the preview itself
/// opening [PromptEditor] to change it. Formatted rather than raw: it is
/// markdown everywhere it is read, so a list in it is checked here. Written
/// once and read many times afterwards, so the page it sits on shows it, and
/// one long enough to need the room gets a whole page to grow in rather than
/// a box a few lines tall.
class PromptField extends StatelessWidget {
  const PromptField({
    super.key,
    required this.label,
    required this.value,
    required this.hint,
    this.onChanged,
    this.onEdit,
    this.project,
    this.completions = true,
    this.editable = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  final String label;
  final String value;
  final String hint;

  /// Given the edited text, where [PromptEditor] edits it.
  final ValueChanged<String>? onChanged;

  /// Opens the editor in place of [PromptEditor], where the page that holds
  /// the field opens its own: a core page's prompt. [onChanged] is then not
  /// called.
  final Future<void> Function()? onEdit;

  /// See [PromptEditor.project] and [PromptEditor.completions].
  final String? project;
  final bool completions;

  final bool editable;
  final EdgeInsets padding;

  /// Tall enough to read what it says, short enough that a long system
  /// prompt does not push the rest of its page out of sight.
  static const _previewHeight = 320.0;

  /// A few lines even when short or empty, so it reads as a passage to open
  /// rather than a one-line field.
  static const _previewMinHeight = 96.0;

  Future<void> _edit(BuildContext context) async {
    if (onEdit case final edit?) return edit();
    final edited = await PromptEditor.open(
      context,
      title: label,
      text: value,
      hint: hint,
      project: project,
      completions: completions,
    );
    if (edited != null) onChanged?.call(edited);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LabelledField(
      label: label,
      padding: padding,
      child: Semantics(
        button: editable,
        label: editable
            ? context.tr(SettingsPhrase.editLabel, {
                "label": label.toLowerCase(),
              })
            : null,
        child: InkWell(
          onTap: editable ? () => _edit(context) : null,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            constraints: const BoxConstraints(
              minHeight: _previewMinHeight,
              maxHeight: _previewHeight,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            // Clipped rather than overflowing: the whole of it is a tap
            // away, and this is only the look of it. The tap lands on the
            // box, not on a link in the markdown.
            child: IgnorePointer(
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: value.trim().isEmpty
                    ? Text(
                        hint,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    : MarkdownText(value),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [PromptField]'s text in the workspace editor's file view, with its
/// preview, text size and wrapping. Where [completions] holds, `/skills` and
/// `@agents` complete as they do in the composer — a trigger's prompt and an
/// agent's are dispatched through the same library. Instructions do not: an
/// `@` there is a file to pull in, and offering agents would mislead.
///
/// Pops the new text, or nothing where it was discarded.
class PromptEditor extends ConsumerWidget {
  const PromptEditor({
    super.key,
    required this.title,
    required this.text,
    required this.hint,
    this.project,
    this.device,
    this.completions = true,
    this.saveLabel,
  });

  final String title;
  final String text;
  final String hint;

  /// The project whose library the `/` and `@` menus offer. Null is the
  /// default project, the way it is everywhere a project is named.
  final String? project;

  /// The paired device whose project [project] is, where it is not this
  /// one's: a mirrored chat's message is composed against its home's library.
  final String? device;

  final bool completions;

  /// Save where the text is written back, Send where it goes on to the model
  /// at once (a message edited).
  final Phrase? saveLabel;

  static Future<String?> open(
    BuildContext context, {
    required String title,
    required String text,
    required String hint,
    String? project,
    String? device,
    bool completions = true,
    Phrase? saveLabel,
  }) => Navigator.of(context).push<String>(
    MaterialPageRoute(
      builder: (_) => PromptEditor(
        title: title,
        text: text,
        hint: hint,
        project: project,
        device: device,
        completions: completions,
        saveLabel: saveLabel,
      ),
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ProjectRef library = (device: device, project: project);
    return TextFilePage(
      document: DraftDocument(
        text: text,
        hint: hint,
        saveLabel: saveLabel ?? CommonPhrase.save,
      ),
      name: title,
      completions: completions
          ? PromptCompletions(
              tr: context.tr,
              options: {
                for (final kind in CompletionKind.values)
                  kind: ref.watch(
                    completionsProvider((project: library, kind: kind)),
                  ),
              },
              project: project,
              device: device,
            )
          : null,
    );
  }
}
