import "package:flutter/widgets.dart";

import "../../../model/cards/card_data.dart";
import "../../../model/models.dart" show ToolCard;
import "../../../transcript/activity.dart" show CardWrite;
import "layout_card.dart";

/// Draws one kind of card: reads the card's JSON into its [T], and builds
/// the widget from that. A renderer that cannot read a card draws nothing,
/// and the call's label stands alone.
abstract class CardRenderer<T extends CardData> {
  const CardRenderer(this.kind, this._read);

  /// The [ToolCard.kind] it draws.
  final String kind;

  final T? Function(ToolCard card) _read;

  /// [data] drawn in chat [chatId].
  Widget build(BuildContext context, T data, String chatId);

  /// [card] drawn, or null where it cannot be read.
  Widget? draw(BuildContext context, ToolCard card, String chatId) {
    final data = (_parsed[card] ??= _read(card)) as T?;
    return data == null ? null : build(context, data, chatId);
  }
}

/// A card's data once read, so a rebuild does not parse its JSON again.
final _parsed = Expando<CardData>("parsed card");

/// Where renderers come from: the app's own today, the marketplace's later.
abstract interface class CardSource {
  List<CardRenderer> get renderers;
}

/// Every renderer this build has, by kind. The first source to claim a kind
/// keeps it, so a later source cannot redraw the app's own cards.
class CardCatalog {
  CardCatalog(List<CardSource> sources) {
    for (final source in sources) {
      for (final renderer in source.renderers) {
        _byKind.putIfAbsent(renderer.kind, () => renderer);
      }
    }
  }

  final _byKind = <String, CardRenderer>{};

  /// [card] drawn, or null where no renderer here can draw it. A card with
  /// its own layout is a skill's, drawn from that whatever its kind says, at
  /// the [state] it was moved to and moved by [write].
  Widget? draw(
    BuildContext context,
    ToolCard card,
    String chatId, {
    Map<String, dynamic>? state,
    CardWrite? write,
  }) => card.layout != null
      ? drawLayout(card, state: state, write: write)
      : _byKind[card.kind]?.draw(context, card, chatId);
}
