import "dart:async";
import "dart:convert";
import "dart:js_interop";
import "dart:typed_data";

import "package:entoli_core/model/artifact_style.dart" show injectBaseStyles;
import "package:entoli_core/model/chat_share.dart" show chatFileExtension;
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/file_handoff.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/link_launcher.dart";
import "package:entoli_core/model/link_opener.dart";
import "package:entoli_core/view/translation.dart";
import "package:file/file.dart";
import "package:flutter/widgets.dart";
import "package:path/path.dart" as p;
import "package:web/web.dart" as web;

import "home_page.dart" show ChatFiles;

/// A shared workspace's way out of the page: a file is downloaded, the one
/// thing a browser does with a file it is handed; there is no file manager and
/// nothing is shared into a read-only chat.
class WebFileHandoff implements FileHandoff {
  const WebFileHandoff(this.fs);

  final FileSystem fs;

  @override
  Future<void> open(String path) async {
    final bytes = await fs.file(path).readAsBytes();
    final url = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS));
    (web.HTMLAnchorElement()
          ..href = url
          ..download = p.basename(path))
        .click();
    // Not at once: a browser may still be starting the download.
    Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  }

  @override
  Phrase? get fileManager => null;

  @override
  Future<void> reveal(String dir) async {}

  @override
  bool get canShare => false;

  @override
  Future<void> export(List<String> paths) async {
    for (final path in paths) {
      await open(path);
    }
  }

  @override
  Future<List<IncomingFile>> takeShare() async => const [];

  @override
  Future<Uint8List> readOpened(OpenedFile file) =>
      throw UnsupportedError("a page is opened with no file");

  @override
  Stream<void> get shareArrived => const Stream.empty();
}

/// A link in a stranger's chat: a web page opens in a tab of its own, and
/// anything else a model wrote is not followed; an artifact's page opens in a
/// tab as it was published, without the files beside it.
class WebLinkOpener implements LinkOpener {
  const WebLinkOpener(this.fs, this.store, this.launcher);

  final FileSystem fs;
  final ChatStore store;

  /// A browser's external application is a new tab.
  final LinkLauncher launcher;

  @override
  Future<void> open(BuildContext context, Uri url) async {
    if (url.scheme != "https" && url.scheme != "http") return;
    await launcher.openExternal(url);
  }

  @override
  Future<bool> openSignIn(
    BuildContext context,
    Uri url, {
    required String title,
  }) async {
    await open(context, url);
    return true;
  }

  @override
  Future<void> openArtifact(
    BuildContext context,
    String chatId,
    String artifactId, {
    required String entryFile,
    String? title,
  }) async {
    final untitled = context.tr.transcript.artifact;
    final dir = await store.artifactPath(chatId, artifactId);
    final file = fs.file(p.join(dir, entryFile));
    if (!file.existsSync()) return;
    final html = injectBaseStyles(
      utf8.decode(await file.readAsBytes(), allowMalformed: true),
    );
    final tab = web.window.open("", "_blank");
    if (tab == null) return;
    // A stranger's page, so in a sandboxed frame with an origin of its own: a
    // blob of it would run as this origin, with this tab as its opener.
    tab.opener = null;
    final doc = tab.document;
    doc.title = title ?? untitled;
    final frame = doc.createElement("iframe") as web.HTMLIFrameElement
      ..setAttribute(
        "sandbox",
        "allow-scripts allow-forms allow-modals allow-popups allow-downloads",
      )
      ..srcdoc = html.toJS;
    frame.style.cssText =
        "position:fixed;inset:0;width:100%;height:100%;border:0";
    (doc.body ?? doc.documentElement)?.append(frame);
  }
}

/// A chat file into the page: the browser's chooser, or one dropped on the
/// window anywhere.
class WebChatFiles implements ChatFiles {
  const WebChatFiles();

  @override
  void choose(void Function(Uint8List bytes) chosen) {
    final input = web.HTMLInputElement()
      ..type = "file"
      ..accept = ".$chatFileExtension,.zip";
    void changed(web.Event _) {
      final file = input.files?.item(0);
      if (file != null) _read(file).then(chosen);
    }

    input.addEventListener("change", changed.toJS);
    input.click();
  }

  @override
  void listen(void Function(Uint8List bytes)? dropped) {
    // Without the dragover cancelled, a browser opens the file in place.
    void over(web.Event event) => event.preventDefault();
    void drop(web.DragEvent event) {
      event.preventDefault();
      final file = event.dataTransfer?.files.item(0);
      if (file != null && dropped != null) _read(file).then(dropped);
    }

    web.window.addEventListener("dragover", over.toJS);
    web.window.addEventListener("drop", drop.toJS);
  }

  /// [file]'s bytes, or none where the browser could not read it: empty,
  /// which is no chat, so the page says so.
  static Future<Uint8List> _read(web.File file) async {
    try {
      return (await file.arrayBuffer().toDart).toDart.asUint8List();
    } catch (_) {
      return Uint8List(0);
    }
  }
}
