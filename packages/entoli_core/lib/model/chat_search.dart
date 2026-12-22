import "models.dart";

/// The chats whose title holds [query]; searching what was *said* would mean
/// reading every `conv.jsonl` off disk on every keystroke.
List<ChatState> chatsMatching(Iterable<ChatState> chats, String query) {
  final needle = searchNeedle(query);
  return chats.where((c) => titleMatches(c, needle)).toList();
}

/// What a typed query compares as; hoisted out of the loop so the needle is not
/// lowercased once per chat.
String searchNeedle(String query) => query.trim().toLowerCase();

/// The one rule either list searches by, so the local one and a paired device's
/// cannot disagree; [needle] is already through [searchNeedle].
bool titleMatches(ChatState chat, String needle) =>
    chat.title.orUntitled.toLowerCase().contains(needle);
