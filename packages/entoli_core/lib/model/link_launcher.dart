/// A URL handed to the platform; which schemes may reach it is the caller's to
/// decide.
abstract interface class LinkLauncher {
  Future<bool> openExternal(Uri url);

  /// Opens [url] in the system's in-app browser so the app stays in the
  /// foreground; false where nothing took it.
  Future<bool> openInAppBrowser(Uri url, {required String title});
}
