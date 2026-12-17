/// Which texts hold each word, for finding the ones a query is about.
class WordIndex {
  const WordIndex(this.terms);

  /// Over [texts], by id.
  factory WordIndex.of(Map<String, String> texts) {
    final terms = <String, List<String>>{};
    for (final MapEntry(key: id, value: text) in texts.entries) {
      for (final term in {...tokenize(text)}) {
        terms.putIfAbsent(term, () => []).add(id);
      }
    }
    return WordIndex(terms);
  }

  /// Each word's ids.
  final Map<String, List<String>> terms;

  /// The ids sharing a word with [query], scored: a word counts for more the
  /// fewer texts hold it.
  Map<String, double> scores(String query) {
    final scores = <String, double>{};
    for (final term in {...tokenize(query)}) {
      final ids = terms[term] ?? const [];
      for (final id in ids) {
        scores[id] = (scores[id] ?? 0) + 1 / ids.length;
      }
    }
    return scores;
  }
}

/// The words the index and the query share: lowercased runs of letters and
/// digits, two or more long. Nothing fancier — what is searched is hundreds of
/// entries, not a corpus.
List<String> tokenize(String text) {
  final words = <String>[];
  for (final match in RegExp(r"[a-z0-9]+").allMatches(text.toLowerCase())) {
    final word = match.group(0)!;
    if (word.length >= 2) words.add(word);
  }
  return words;
}
