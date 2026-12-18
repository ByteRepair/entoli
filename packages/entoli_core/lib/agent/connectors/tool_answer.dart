import "dart:convert";

import "../../model/cards/card_data.dart";
import "../../model/models.dart";

/// What a connector's tool answers a call with: the [output] the model
/// reads, a [card] the user sees beside it, and the app's own [notes] on it.
/// One that [failed] is answered as a failure, its output saying why.
///
/// A string is the app's own words ("Sent."), and anything else is what the
/// device holds, which other people may have written. Text out of a file is
/// [ToolAnswer.quoting].
class ToolAnswer {
  ToolAnswer(
    Object? data, {
    CardData? card,
    this.notes = const [],
    this.failed = false,
  }) : output = data is String ? data : jsonEncode(data),
       card = card?.card,
       quotesOthers = data is! String;

  ToolAnswer.quoting(this.output, {this.failed = false})
    : card = null,
      notes = const [],
      quotesOthers = true;

  /// What a tool's `perform` returned, most returning their data alone.
  factory ToolAnswer.of(Object? returned) =>
      returned is ToolAnswer ? returned : ToolAnswer(returned);

  final String output;
  final ToolCard? card;
  final List<String> notes;
  final bool quotesOthers;
  final bool failed;

  /// [result] with what goes beside its output.
  ToolResult beside(ToolResult result, {required bool trusted}) => result
      .copyWith(card: card, notes: notes, untrusted: quotesOthers && !trusted);
}
