/// [context] as the terms to listen for, for a service that takes those
/// rather than text. Short words are left out: they are heard well enough,
/// and a list is best kept small.
List<String> vocabularyOf(String context) => {
  for (final word in _word.allMatches(context))
    if (word[0]!.length > 3) word[0]!,
}.take(100).toList();

final _word = RegExp(r"[\p{L}\p{N}]+(?:[_.'’-][\p{L}\p{N}]+)*", unicode: true);
