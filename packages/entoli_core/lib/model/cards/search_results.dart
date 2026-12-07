import "../models.dart" show ToolCard;
import "../web_search.dart" show SearchHit;
import "card_data.dart";

/// What a web search found, as links to open.
class SearchResults extends CardData {
  const SearchResults({required this.query, required this.hits})
    : super(kindName, schema);

  static const kindName = "entoli.search";

  static const schema = 1;

  final String query;
  final List<SearchHit> hits;

  @override
  Map<String, Object?> toJson() => {
    "query": query,
    "hits": [for (final hit in hits) hit.toJson()],
  };

  static SearchResults? from(ToolCard card) => readCard(
    card,
    kindName,
    schema,
    (json) => SearchResults(
      query: json["query"] as String,
      hits: [
        for (final hit in json["hits"] as List)
          SearchHit.fromJson(hit as Map<String, dynamic>),
      ],
    ),
  );
}
