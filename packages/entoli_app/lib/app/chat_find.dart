import "package:flutter/foundation.dart" show ChangeNotifier;
import "package:entoli_core/transcript/find.dart" show DrawnMarkdown;

/// One chat's find: whether the bar is up, what was typed in it and which
/// match is picked out. The matches themselves are the conversation's to
/// answer, so this holds only what the field and its buttons change, and the
/// markdown find has drawn for this chat.
class ChatFind extends ChangeNotifier {
  /// What find has drawn of this chat's replies, kept across queries in it and
  /// dropped with the chat's session.
  final DrawnMarkdown drawn = DrawnMarkdown();

  bool _open = false;
  String _query = "";
  int _current = -1;
  int _focusTick = 0;

  bool get open => _open;

  /// What is in the field; kept when the bar closes, so opening it again
  /// starts from the last query.
  String get query => _query;

  /// The match picked out, an index into the chat's matches; -1 where there
  /// is none.
  int get current => _current;

  /// Bumped when the field should take the focus and select what it holds.
  int get focusTick => _focusTick;

  void openFind() {
    if (_open) return requestFocus();
    _open = true;
    notifyListeners();
  }

  void close() {
    if (!_open) return;
    _open = false;
    _current = -1;
    notifyListeners();
  }

  void toggle() => _open ? close() : openFind();

  void setQuery(String text) {
    if (text == _query) return;
    _query = text;
    _current = -1;
    notifyListeners();
  }

  void setCurrent(int index) {
    if (index == _current) return;
    _current = index;
    notifyListeners();
  }

  /// Step to the next match of [count], wrapping past the end.
  void next(int count) => _step(1, count);

  /// Step to the previous match of [count], wrapping past the start.
  void previous(int count) => _step(-1, count);

  void _step(int by, int count) {
    if (count <= 0) return setCurrent(-1);
    final from = _current < 0 ? (by > 0 ? -1 : 0) : _current;
    setCurrent((from + by) % count);
  }

  void requestFocus() {
    _focusTick++;
    notifyListeners();
  }
}
