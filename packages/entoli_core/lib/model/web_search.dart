import "shell.dart";

/// The tools a [WebSearch] answers, named here rather than beside them
/// because the log records the name and the chat draws it.
const websearchToolName = "websearch";
const webfetchToolName = "webfetch";

/// Web search and fetch, reached through DuckDuckGo Lite and plain HTTP. Like
/// [Shell], a fetch is a [ShellResult] so the agent words it the same way as
/// a command's outcome — the model reads one shape, whatever ran.
abstract class WebSearch {
  const WebSearch();

  /// Search the web for [query]. The hits are what the chat draws as a card
  /// and what the model reads, worded.
  Future<WebSearchResult> search(String query);

  /// Fetch [url] and return its text content with markup stripped.
  Future<ShellResult> fetch(String url);

  /// The page a browser shows [query]'s results on, where a search refused
  /// to a plain request can be run in the agent's browser instead; null
  /// where this search has no such page.
  Uri? searchPageUrl(String query) => null;

  /// Release any resources. The default is a no-op; [DuckDuckGoSearch]
  /// overrides it to close its HTTP client.
  void close() {}
}

/// What a search came back with: the hits, or why there are none.
class WebSearchResult {
  const WebSearchResult(this.hits) : failure = null;

  const WebSearchResult.failed(String this.failure) : hits = const [];

  final List<SearchHit> hits;
  final String? failure;

  bool get failed => failure != null;

  /// As the model reads it: numbered, each hit's URL on its own line for the
  /// model to hand to `webfetch`.
  ShellResult get worded {
    if (failure case final failure?) return ShellResult.failed(failure);
    if (hits.isEmpty) {
      return const ShellResult(returnCode: 0, output: "No results found.");
    }
    final text = [
      for (final (i, hit) in hits.indexed) "${i + 1}. ${hit.worded}",
    ].join("\n\n");
    return ShellResult(returnCode: 0, output: text);
  }
}

/// One result of a web search.
class SearchHit {
  const SearchHit({
    required this.title,
    required this.url,
    this.host = "",
    this.snippet = "",
  });

  final String title;

  /// Empty where the result's link could not be read.
  final String url;

  /// The address as the search engine displays it.
  final String host;
  final String snippet;

  String get worded => [
    title,
    if (url.isNotEmpty) "   $url",
    if (host.isNotEmpty && host != url) "   ($host)",
    if (snippet.isNotEmpty) "   $snippet",
  ].join("\n");

  Map<String, Object?> toJson() => {
    "title": title,
    "url": url,
    if (host.isNotEmpty) "host": host,
    if (snippet.isNotEmpty) "snippet": snippet,
  };

  factory SearchHit.fromJson(Map<String, dynamic> json) => SearchHit(
    title: json["title"] as String,
    url: json["url"] as String,
    host: json["host"] as String? ?? "",
    snippet: json["snippet"] as String? ?? "",
  );
}
