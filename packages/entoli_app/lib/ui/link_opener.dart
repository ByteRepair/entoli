import "dart:async";
import "dart:io";

import "package:flutter/material.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/link_launcher.dart";
import "package:entoli_core/model/link_opener.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/web_view.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../core/l10n/translation.dart";
import "../core/platform/artifact_server.dart";
import "../core/platform/form_factor.dart";
import "../core/platform/remote_artifact.dart" show RemoteArtifacts;
import "../data/sync/sync_hub.dart";

/// Web, mail and phone links alone: anything else, `file:` included, would
/// hand the OS whatever scheme a model wrote.
@visibleForTesting
bool isOpenableLink(Uri url) =>
    const {"http", "https", "mailto", "tel"}.contains(url.scheme.toLowerCase());

/// Opens links from rendered markdown, and artifacts the model rendered: on
/// Android `http`/`https` open in the app's webview; artifacts are served from
/// loopback on every platform, opening in the app's webview on the phones and
/// the external browser on desktop. A mirror's artifact is fetched from its
/// home device first.
class PlatformLinkOpener implements LinkOpener {
  PlatformLinkOpener(
    this._store,
    this._launcher,
    this._webView, [
    this._artifacts,
    this._hub,
  ]) : _remote = _hub == null ? null : RemoteArtifacts(_hub);

  final ChatStore _store;
  final LinkLauncher _launcher;
  final WebView _webView;

  /// The app-wide loopback server artifacts are served from; null where the
  /// session could not start one.
  final ArtifactServer? _artifacts;

  /// Set in `main`, where the hub is built before the container is; null
  /// leaves every artifact on the local paths.
  final RemoteArtifacts? _remote;

  /// What the remote arm asks whether this chat is a mirror at all — the
  /// same null in tests that keeps sync-unaware callers on the local paths.
  final SyncHub? _hub;

  /// Where an artifact opens in the app's own webview on the phones: iOS has
  /// no app that will open a loopback URL in Entoli's container.
  static bool get _inAppArtifacts => isPhone;

  @override
  Future<void> open(BuildContext context, Uri url) async {
    // Model-written links come through here; artifacts open by their own path.
    if (!isOpenableLink(url)) {
      logFailure("link", "refused a link with scheme ${url.scheme}");
      return;
    }
    if (isAndroid && (url.scheme == "http" || url.scheme == "https")) {
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                _WebViewPage(url: url, launcher: _launcher, webView: _webView),
          ),
        ),
      );
      return;
    }
    await _launcher.openExternal(url);
  }

  /// The system's own in-app browser on the phones — SFSafariViewController,
  /// a Custom Tab — rather than the app's webview, which sign-in pages
  /// refuse, or the external browser, which leaves the app in the background.
  @override
  Future<bool> openSignIn(
    BuildContext context,
    Uri url, {
    required String title,
  }) async {
    if (url.scheme != "https") {
      logFailure("link", "refused a sign-in page with scheme ${url.scheme}");
      return false;
    }
    final opened = await (isPhone
        ? _launcher.openInAppBrowser(url, title: title)
        : _launcher.openExternal(url));
    if (!opened) logFailure("link", "nothing opened the sign-in page");
    return opened;
  }

  @override
  Future<void> openArtifact(
    BuildContext context,
    String chatId,
    String artifactId, {
    required String entryFile,
    String? title,
  }) async {
    final server = _artifacts;
    if (server == null) {
      _failedToOpen(context, "the artifact server is not running");
      return;
    }

    final project = await _store.projectOf(chatId);
    final remote = _remote;
    if (remote != null && _hub?.stateOf(chatId) != null) {
      final dir = await remote.fetch(chatId, artifactId, entryFile: entryFile);
      if (dir == null) {
        if (context.mounted) {
          notify(context, context.tr.chat.couldNotOpenTheArtifact);
        }
        return;
      }
      server.mount(
        project: project,
        chatId: chatId,
        artifactId: artifactId,
        dir: dir,
      );
    } else {
      final dir = await _store.artifactPath(
        chatId,
        artifactId,
        project: project,
      );
      if (!File("$dir/$entryFile").existsSync()) {
        if (context.mounted) {
          _failedToOpen(context, "the artifact entry file is missing");
        }
        return;
      }
      server.unmount(project: project, chatId: chatId, artifactId: artifactId);
    }

    final url = Uri.parse(
      server.urlFor(
        project: project,
        chatId: chatId,
        artifactId: artifactId,
        entryFile: entryFile,
      ),
    );
    if (!_inAppArtifacts) {
      await _launcher.openExternal(url);
      return;
    }
    if (!context.mounted) return;
    _openInApp(context, url, title);
  }

  void _openInApp(BuildContext context, Uri url, String? title) => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            _ArtifactWebViewPage(url: url, title: title, webView: _webView),
      ),
    ),
  );

  void _failedToOpen(BuildContext context, String reason) {
    logFailure("open", reason);
    notify(context, context.tr.chat.failedToOpenTheArtifact(error: reason));
  }
}

/// A web page in the app on Android, so a link tap keeps the user here; Copy
/// link and Open in browser act on the page navigated to, not the link opened.
class _WebViewPage extends StatefulWidget {
  const _WebViewPage({
    required this.url,
    required this.launcher,
    required this.webView,
  });

  final Uri url;
  final LinkLauncher launcher;
  final WebView webView;

  @override
  State<_WebViewPage> createState() => _WebViewPageState();
}

class _WebViewPageState extends State<_WebViewPage> {
  late Uri _at = widget.url;
  String? _title;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(
      title: _title ?? _at.host,
      actions: [
        PageAction.icon(
          icon: Icons.copy,
          label: context.tr.chat.copyLink,
          onPressed: () => copyToClipboard(
            context,
            "$_at",
            said: context.tr.chat.copiedLink,
          ),
        ),
        PageAction.icon(
          icon: Icons.open_in_browser,
          label: context.tr.chat.openInBrowser,
          onPressed: () =>
              catchAndSay(context, () => widget.launcher.openExternal(_at)),
        ),
      ],
    ),
    body: widget.webView.view(
      url: widget.url,
      onNavigated: (at, title) => setState(() {
        _at = at;
        _title = (title?.isEmpty ?? true) ? null : title;
      }),
    ),
  );
}

/// An artifact in the app's webview on the phones: the app-wide loopback server
/// serves it, and the injected script reloads it when it is republished. See
/// "Artifacts" in `packages/entoli_core/lib/agent/AGENTS.md`.
class _ArtifactWebViewPage extends StatefulWidget {
  const _ArtifactWebViewPage({
    required this.url,
    this.title,
    required this.webView,
  });

  final Uri url;
  final String? title;
  final WebView webView;

  @override
  State<_ArtifactWebViewPage> createState() => _ArtifactWebViewPageState();
}

class _ArtifactWebViewPageState extends State<_ArtifactWebViewPage> {
  /// What the page calls itself in its `<title>`, once it has loaded.
  String? _named;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(
      title: _named ?? widget.title ?? context.tr.transcript.artifact,
    ),
    body: widget.webView.view(
      url: widget.url,
      onNavigated: (_, title) {
        if (title != null && title.isNotEmpty && title != _named) {
          setState(() => _named = title);
        }
      },
    ),
  );
}
