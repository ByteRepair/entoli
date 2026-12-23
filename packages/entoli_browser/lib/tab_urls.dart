import "dart:convert";
import "dart:io";

import "package:entoli_core/model/log.dart";

/// The last web address each chat's tab had, kept beside the profile so a tab
/// that was closed or whose browser died comes back to its page rather than
/// about:blank.
class TabUrls {
  TabUrls(this.file);

  final File file;
  Map<String, String> _urls = {};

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
    } catch (e) {
      logFailure(
        "browser",
        "the remembered tab addresses could not be read",
        e,
      );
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
    } catch (e) {
      logFailure(
        "browser",
        "the remembered tab addresses could not be deleted",
        e,
      );
    }
  }

  void _save() {
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(_urls));
    } catch (e) {
      logFailure(
        "browser",
        "the remembered tab addresses could not be saved",
        e,
      );
    }
  }
}

/// Whether [url] is a page worth reopening: not blank and on the web.
bool restorableUrl(String url) {
  if (url.isEmpty || url == "about:blank") return false;
  final uri = Uri.tryParse(url);
  return uri != null && (uri.scheme == "http" || uri.scheme == "https");
}
