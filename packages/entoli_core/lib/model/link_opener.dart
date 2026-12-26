import "package:flutter/widgets.dart";

/// Opens a link from rendered markdown, and an artifact the model rendered;
/// Android shows `http`/`https` in an in-app webview, every other platform hands
/// the URL to the external browser. Artifacts are loopback HTTP on every
/// platform: in an in-app webview on the phones and the external browser on
/// desktop.
abstract interface class LinkOpener {
  Future<void> open(BuildContext context, Uri url);

  /// A sign-in page whose result comes back to a CLI's own `localhost` listener,
  /// opened in the app on the phones since iOS suspends an app in the background
  /// and the callback would reach nobody; false where nothing opened it.
  Future<bool> openSignIn(
    BuildContext context,
    Uri url, {
    required String title,
  });

  /// Open the artifact [artifactId] saved under [chatId]; [entryFile] is the
  /// filename in the artifact dir to open, and [title] is the app bar of the
  /// in-app viewer where there is one.
  Future<void> openArtifact(
    BuildContext context,
    String chatId,
    String artifactId, {
    required String entryFile,
    String? title,
  });
}
