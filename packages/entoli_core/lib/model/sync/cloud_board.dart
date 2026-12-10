/// A board in the user's own cloud account, where their devices leave each
/// other short notes by name. Only their devices read it, but the account's
/// provider may, so no note holds a secret. `entoli_cloud` is the iCloud one.
abstract interface class CloudBoard {
  /// Every note there is, by name.
  Future<Map<String, String>> read();

  /// Puts up [text] as [name], over what was there.
  Future<void> post(String name, String text);

  Future<void> takeDown(List<String> names);

  /// Whether the system suspends the app, and wakes it for a change here.
  bool get wakesApp;

  /// Calls [onChanged] whenever another device changed the board. A system
  /// that woke the app for it lets it sleep again once that completes.
  Future<void> listen(Future<void> Function() onChanged);
}
