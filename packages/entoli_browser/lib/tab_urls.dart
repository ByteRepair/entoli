import "dart:convert";
import "dart:io";

/// The last web address each chat's tab had, kept beside the profile so a tab
/// that was closed or whose browser died comes back to its page rather than
/// about:blank.
class TabUrls {
  TabUrls(this.file);

  final File file;
  Map<String, String> _urls = {};

  Map<String, String> get urls => Map.unmodifiable(_urls);

  void load() {
    try {
      if (!file.existsSync()) return;
      final raw = jsonDecode(file.readAsStringSync());
      if (raw is! Map) return;
      _urls = {
        for (final entry in raw.entries)
          if (entry.key is String && restorableUrl("${entry.value}"))
            entry.key as String: "${entry.value}",
      };
    } catch (_) {
      _urls = {};
    }
  }

  String? operator [](String chatId) => _urls[chatId];

  void remember(String chatId, String url) {
    if (!restorableUrl(url)) return;
    if (_urls[chatId] == url) return;
    _urls[chatId] = url;
    _save();
  }

  void forget(String chatId) {
    if (_urls.remove(chatId) == null) return;
    _save();
  }

  void clear() {
    _urls.clear();
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // Nothing to clean up if the file is already gone.
    }
  }

  void _save() {
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(_urls));
    } catch (_) {
      // Remembering the address is best effort; the browser still works.
    }
  }
}

/// Whether [url] is a page worth reopening: not blank and on the web.
bool restorableUrl(String url) {
  if (url.isEmpty || url == "about:blank") return false;
  final uri = Uri.tryParse(url);
  return uri != null && (uri.scheme == "http" || uri.scheme == "https");
}
