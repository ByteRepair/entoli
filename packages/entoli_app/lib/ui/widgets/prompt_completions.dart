import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/widgets/agent_picture.dart";
import "package:entoli_core/view/widgets/editor_completion.dart";

import "../../app/completion.dart";
import "../../app/composer.dart" show completionAccepted, triggerOpened;

/// The app's `/skills` and `@agents` in the document editor, by the
/// composer's rules: a skill only at the very start, an agent wherever a word
/// begins, and nothing in a `!` shell line.
class PromptCompletions extends CompletionSource {
  const PromptCompletions({
    required this.options,
    required this.tr,
    this.project,
    this.device,
  });

  final Translations tr;

  /// What each kind offers, from the library the text will be read with.
  final Map<CompletionKind, List<CompletionOption>> options;

  /// Where an agent's face is looked up.
  final String? project;

  /// A paired device's library, whose agents have no face here.
  final String? device;

  @override
  List<CompletionItem> complete(CompletionRequest request) {
    final token = completionTokenIn(request.text, request.caret);
    if (token == null) return const [];
    final offered = options[token.kind] ?? const [];
    return [
      for (final option in matchingCompletions(offered, token.query))
        CompletionItem(
          label: "${token.kind.trigger}${option.name}",
          detail: option.argumentHint,
          description: option.description,
          leading: _faceOf(token.kind, option.name),
          edit: _edit(
            request,
            completionAccepted(request.text, token, request.caret, option.name),
          ),
        ),
    ];
  }

  @override
  List<CompletionStarter> get starters => [
    for (final kind in CompletionKind.values)
      CompletionStarter(
        label: kind.label.said(tr),
        hint: kind.trigger,
        edit: (request) =>
            _edit(request, triggerOpened(request.text, request.caret, kind)),
      ),
  ];

  AgentPicture? _faceOf(CompletionKind kind, String name) =>
      kind == CompletionKind.agent && device == null
      ? AgentPicture(name: name, project: project, size: 26)
      : null;

  static TextEdit _edit(
    CompletionRequest request,
    ({String text, int caret}) after,
  ) => TextEdit.between(request.text, after.text, caret: after.caret);
}
