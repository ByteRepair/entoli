import "shell.dart";

/// The tools a [WebSearch] answers, named here because the log records the name
/// and the chat draws it.
const websearchToolName = "websearch";
const webfetchToolName = "webfetch";

/// Web search and fetch, reached through DuckDuckGo Lite and plain HTTP. A
/// fetch is a [ShellResult] like a command's, so the model reads one shape
/// whatever ran.
abstract class WebSearch {
  const WebSearch();

  Future<WebSearchResult> search(String query);

  Future<ShellResult> fetch(String url);

  /// The page a browser shows [query]'s results on, where a search refused a
  /// plain request can be run in the agent's browser instead; null where there
  /// is none.
  Uri? searchPageUrl(String query) => null;

  void close() {}
}

class WebSearchResult {
  const WebSearchResult(this.hits) : failure = null;

  const WebSearchResult.failed(String this.failure) : hits = const [];

  final List<SearchHit> hits;
  final String? failure;

  bool get failed => failure != null;

  /// As the model reads it: numbered, each hit's URL on its own line to hand to
  /// `webfetch`.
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
