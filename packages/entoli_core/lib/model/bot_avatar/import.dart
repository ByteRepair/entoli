// Pasted text — usually a model's reply — read as Bot Avatar definitions. A
// port of the Open Bot Avatar editor's `parseImport.ts` (MIT).
import "dart:convert";

import "../l10n/translation.dart";
import "definition.dart";

sealed class BotAvatarImport {
  const BotAvatarImport(this.notes);

  /// What the reader did to the text on the way, said honestly.
  final List<Phrase> notes;

  /// Read [text]: the JSON inside a code fence, or between the first
  /// bracket and the last, or the whole of it — one definition or a list.
  factory BotAvatarImport.parse(String text) {
    if (text.trim().isEmpty) {
      return BotAvatarImportFailed(
        [Phrase((tr) => tr.model.nothingToImportYet)],
        [Phrase((tr) => tr.model.pasteTheJsonAModel)],
        [],
      );
    }
    final (json, notes) = _extract(text);
    Object? data;
    try {
      data = jsonDecode(json);
    } on FormatException catch (e) {
      return BotAvatarImportFailed(
        [Verbatim("Not valid JSON: ${e.message}")],
        _syntaxHints(json),
        notes,
      );
    }
    final items = data is List ? data : [data];
    if (items.isEmpty) {
      return BotAvatarImportFailed(
        [Phrase((tr) => tr.model.theListIsEmpty)],
        [Phrase((tr) => tr.model.pasteOneDefinitionObjectOr)],
        notes,
      );
    }
    final values = <BotAvatarDefinition>[];
    final errors = <Phrase>[];
    for (var i = 0; i < items.length; i++) {
      // A whole spec pasted back in is its definition.
      var item = items[i];
      if (item is Map && item.containsKey("definition")) {
        item = item["definition"];
      }
      switch (BotAvatarDefinition.validate(item)) {
        case BotAvatarValid(:final definition):
          values.add(definition);
        case BotAvatarInvalid(errors: final found):
          final prefix = items.length > 1 ? "Item ${i + 1}: " : "";
          errors.addAll(found.map((e) => Verbatim("$prefix$e")));
      }
    }
    if (errors.isNotEmpty) {
      return BotAvatarImportFailed(errors, [
        Phrase((tr) => tr.model.sendTheseErrorsBackTo),
        Phrase((tr) => tr.model.keepGeometryOnlyOneBody),
      ], notes);
    }
    return BotAvatarImported(values, [
      ...notes,
      if (items.length > 1) Verbatim("Imported ${values.length} definitions."),
    ]);
  }
}

final class BotAvatarImported extends BotAvatarImport {
  const BotAvatarImported(this.definitions, super.notes);
  final List<BotAvatarDefinition> definitions;
}

final class BotAvatarImportFailed extends BotAvatarImport {
  const BotAvatarImportFailed(this.errors, this.hints, super.notes);
  final List<Phrase> errors;
  final List<Phrase> hints;
}

final _fence = RegExp(r"```[a-zA-Z0-9_-]*\s*\n([\s\S]*?)```");

(String, List<Phrase>) _extract(String text) {
  final trimmed = text.trim();
  final fence = _fence.firstMatch(trimmed);
  if (fence != null) {
    final inner = fence[1]!.trim();
    return (
      inner,
      [if (inner != trimmed) Phrase((tr) => tr.model.usedTheJsonInsideThe)],
    );
  }
  final first = trimmed.indexOf(RegExp(r"[\[{]"));
  if (first > 0) {
    final close = trimmed[first] == "{" ? "}" : "]";
    final last = trimmed.lastIndexOf(close);
    if (last > first) {
      return (
        trimmed.substring(first, last + 1),
        [Phrase((tr) => tr.model.ignoredTextOutsideTheJson)],
      );
    }
  }
  return (trimmed, const []);
}

List<Phrase> _syntaxHints(String source) {
  final s = source.trim();
  return <Phrase>[
    if (RegExp(r",\s*[}\]]").hasMatch(source))
      Phrase((tr) => tr.model.removeTrailingCommasBeforeOr),
    if (RegExp(r"'[^']*'\s*:").hasMatch(source))
      Phrase((tr) => tr.model.useDoubleQuotesForKeys),
    if (source.contains("//") || source.contains("/*"))
      Phrase((tr) => tr.model.removeCommentsJsonDoesNot),
    if (!s.endsWith("}") && !s.endsWith("]"))
      Phrase((tr) => tr.model.theReplyLooksCutOff),
  ].ifEmpty([Phrase((tr) => tr.model.pasteTheModelsReplyExactly)]);
}

extension<T> on List<T> {
  List<T> ifEmpty(List<T> fallback) => isEmpty ? fallback : this;
}
