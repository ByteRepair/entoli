import "dart:math" as math;

import "package:unorm_dart/unorm_dart.dart" as unorm;

/// One part of what a search looks through. A word found in a heavier part
/// counts for more.
typedef SearchField = ({String text, double weight});

/// [score] ranks the hits of one query. [share] stands on its own: a word
/// only this item holds is worth 1, and one that four hold a quarter.
typedef SearchHit<T> = ({T item, double score, double share});

/// Finds the items a query is about, whatever the accents, the word endings
/// and the typos.
///
/// A query word scores an item by how close the item's nearest word is, how
/// heavy the field holding it is, and how few items the word finds: one that
/// is in every item says nothing about any of them. The words' scores add up.
class TextSearch<T> {
  TextSearch(Iterable<T> items, Iterable<SearchField> Function(T item) fields)
    : _items = items.toList() {
    for (final (at, item) in _items.indexed) {
      for (final field in fields(item)) {
        for (final word in searchWords(field.text)) {
          final sameInitial = _vocabulary.putIfAbsent(word[0], () => {});
          _raise(sameInitial.putIfAbsent(word, () => {}), at, field.weight);
        }
      }
    }
  }

  /// A hit scoring less than this share of the best one is left out: it
  /// matched the query's least telling words.
  static const _worthShowing = 0.3;

  final List<T> _items;

  /// By first letter, each word's items and the heaviest field it is in there.
  final Map<String, Map<String, Map<int, double>>> _vocabulary = {};

  /// Every item sharing anything with [query], the best first and equals in
  /// the order they were given.
  List<SearchHit<T>> hits(String query) {
    final scores = <int, double>{};
    final shares = <int, double>{};
    for (final word in searchWords(query).toSet()) {
      final found = _find(word);
      final rarity = math.log((_items.length + 1) / found.length);
      for (final MapEntry(key: at, value: match) in found.entries) {
        scores[at] = (scores[at] ?? 0) + match * rarity;
        shares[at] = (shares[at] ?? 0) + match / found.length;
      }
    }
    final ranked = scores.keys.toList()
      ..sort((a, b) {
        final byScore = scores[b]!.compareTo(scores[a]!);
        return byScore != 0 ? byScore : a.compareTo(b);
      });
    return [
      for (final at in ranked)
        (item: _items[at], score: scores[at]!, share: shares[at]!),
    ];
  }

  /// The items [query] is most about, [limit] at most.
  List<T> closest(String query, {required int limit}) {
    final found = hits(query);
    return [
      for (final hit in found.take(limit))
        if (hit.score >= found.first.score * _worthShowing) hit.item,
    ];
  }

  /// The items holding [word] or another form of it. Only a word nothing holds
  /// is taken for a typo, so one spelled right never finds its lookalikes.
  Map<int, double> _find(String word) {
    final forms = _matching(word, _formCloseness);
    return forms.isNotEmpty ? forms : _matching(word, _typoCloseness);
  }

  /// Words are compared with those of the same first letter, the one letter
  /// typing seldom gets wrong.
  Map<int, double> _matching(
    String word,
    double Function(String word, String other) closenessOf,
  ) {
    final found = <int, double>{};
    for (final MapEntry(key: other, value: items)
        in (_vocabulary[word[0]] ?? const {}).entries) {
      final closeness = closenessOf(word, other);
      if (closeness == 0) continue;
      for (final MapEntry(key: at, value: weight) in items.entries) {
        // Squared, so that one near word never outdoes two exact ones.
        _raise(found, at, closeness * closeness * weight);
      }
    }
    return found;
  }

  static void _raise(Map<int, double> values, int at, double value) =>
      values[at] = math.max(values[at] ?? 0, value);
}

/// The words of [text] as a search compares them: lowercase, without accents,
/// two characters or longer.
List<String> searchWords(String text) => [
  for (final match in _word.allMatches(text))
    if (_folded(match[0]!) case final word when word.length > 1) word,
];

final _word = RegExp(r"[\p{L}\p{M}\p{N}]+", unicode: true);

/// The accents of Latin, Greek and Cyrillic, once split from their letters.
final _accents = RegExp("[̀-ͯ]");

final _plain = RegExp(r"^[a-zA-Z0-9]+$");

/// A plain word is only lowercased: normalizing is most of what a search costs.
String _folded(String word) => _plain.hasMatch(word)
    ? word.toLowerCase()
    : unorm
          .nfkc(unorm.nfkd(word).replaceAll(_accents, ""))
          .toLowerCase()
          .replaceAll("ς", "σ");

/// Below this a word has no forms and no typos, only itself: too many short
/// words are a letter apart.
const _shortestInexact = 4;

/// 1 for the same word, and for a word that differs in its ending ("invoice"
/// and "invoices", "translate" and "translation") the share of the longer one
/// they begin with. 0 for anything else.
double _formCloseness(String a, String b) {
  if (a == b) return 1;
  final (shorter, longer) = a.length < b.length ? (a, b) : (b, a);
  if (shorter.length < _shortestInexact) return 0;
  var begun = 0;
  while (begun < shorter.length &&
      shorter.codeUnitAt(begun) == longer.codeUnitAt(begun)) {
    begun++;
  }
  final share = begun / longer.length;
  // A whole word inside the other is better evidence than two that part ways.
  return share < (begun == shorter.length ? 0.5 : 0.7) ? 0 : share;
}

/// Less the more of the word is mistyped, and 0 past one mistake in every
/// four letters.
double _typoCloseness(String a, String b) {
  final longer = math.max(a.length, b.length);
  final allowed = longer ~/ 4;
  if (math.min(a.length, b.length) < _shortestInexact ||
      (a.length - b.length).abs() > allowed) {
    return 0;
  }
  final mistakes = _mistakes(a, b);
  return mistakes > allowed ? 0 : 1 - mistakes / longer;
}

/// How many letters were missed, added, swapped with the next one or typed
/// wrong between [a] and [b]: their optimal string alignment distance.
int _mistakes(String a, String b) {
  var beforeLast = <int>[];
  var last = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final row = [i];
    for (var j = 1; j <= b.length; j++) {
      final same = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1);
      var least = math.min(
        math.min(last[j], row[j - 1]) + 1,
        last[j - 1] + (same ? 0 : 1),
      );
      if (i > 1 &&
          j > 1 &&
          a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
          a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
        least = math.min(least, beforeLast[j - 2] + 1);
      }
      row.add(least);
    }
    beforeLast = last;
    last = row;
  }
  return last.last;
}
