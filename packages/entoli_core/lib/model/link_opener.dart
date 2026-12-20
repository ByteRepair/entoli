import "package:flutter/widgets.dart";

/// Opens a link from rendered markdown, and an artifact the model rendered.
/// Android shows `http`/`https` in an in-app webview; everything else (and
/// every other platform) hands the URL to the external browser. Artifacts open
/// in an in-app webview on the phones and in the external browser on desktop.
abstract interface class LinkOpener {
  Future<void> open(BuildContext context, Uri url);

  /// A sign-in page whose result comes back to a program this app runs, by
  /// a callback to its own `localhost` listener: a CLI's sign-in. Opened
  /// without sending the app away where being away stops it — inside the
  /// app on the phones, since iOS suspends an app in the background and the
  /// callback would reach nobody — and in the external browser on desktop.
  /// [title] is what the page is for, said by the browser on the phones.
  /// False where nothing opened it.
  Future<bool> openSignIn(
    BuildContext context,
    Uri url, {
    required String title,
  });

  /// Open the artifact [artifactId] saved under [chatId]. [entryFile] is the
  /// filename in the artifact dir the viewer should open. The title is for the
  /// app bar of the in-app viewer, where there is one.
  Future<void> openArtifact(
    BuildContext context,
    String chatId,
    String artifactId, {
    required String entryFile,
    String? title,
  });
}
