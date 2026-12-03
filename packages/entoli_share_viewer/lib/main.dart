import "dart:typed_data";

import "package:entoli_core/transcript/handoff.dart";
import "package:entoli_core/transcript/storage.dart";
import "package:entoli_core/transcript/host.dart";
import "package:entoli_core/view/transcript_bindings.dart";
import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/view/chat/activity/card.dart";
import "package:entoli_core/view/theme.dart";
import "package:entoli_links/entoli_links.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show Override;
import "package:flutter_web_plugins/url_strategy.dart";

import "home_page.dart";
import "opened_chat.dart";
import "shared_chat_hand_off.dart";
import "shared_chat_host.dart";
import "shared_chat_page.dart";
import "web_hand_offs.dart";

Future<void> main() async {
  // The chat is the fragment, which Flutter's routing would rewrite.
  setUrlStrategy(null);
  WidgetsFlutterBinding.ensureInitialized();
  final payload = Uri.base.fragment;
  if (payload.isEmpty) {
    runApp(const ViewerApp());
    return;
  }
  final zip = shareZipOf(payload);
  final opened = zip == null
      ? null
      : await OpenedChat.open(zip, payload: payload);
  runApp(
    opened == null
        ? const MaterialApp(home: _NotAShare())
        : ViewerApp(opened: opened),
  );
}

/// The page: the chat a link opened, or with none, the home page, which
/// opens a chat file in its place.
class ViewerApp extends StatefulWidget {
  const ViewerApp({super.key, this.opened});

  /// The chat the link opened, which the page stays on.
  final OpenedChat? opened;

  @override
  State<ViewerApp> createState() => _ViewerAppState();
}

class _ViewerAppState extends State<ViewerApp> {
  static const _files = WebChatFiles();

  /// A browser's way out of the page is a new tab, which url_launcher opens.
  static const _launcher = PluginLinkLauncher();

  late OpenedChat? _opened = widget.opened;
  String? _problem;

  @override
  void initState() {
    super.initState();
    // Always listened for, so a drop never navigates the tab away; a chat a
    // link opened stays.
    _files.listen((zip) {
      if (widget.opened == null) _open(zip);
    });
  }

  /// [zip] in place of what is shown, or the home page saying why not.
  Future<void> _open(Uint8List zip) async {
    final opened = await OpenedChat.open(zip);
    if (!mounted) return;
    setState(() {
      _opened = opened;
      _problem = opened == null
          ? "That file is incomplete or not a chat exported from Entoli."
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final opened = _opened;
    return ProviderScope(
      // A chat's bindings are its own: a new one is a new scope.
      key: ObjectKey(opened),
      overrides: opened == null ? transcriptOverrides : _bindings(opened),
      child: MaterialApp(
        title: "Entoli",
        debugShowCheckedModeBanner: false,
        theme: entoliTheme(Brightness.light),
        darkTheme: entoliTheme(Brightness.dark),
        home: opened == null
            ? HomePage(files: _files, onChosen: _open, problem: _problem)
            : SharedChatPage(
                chat: opened.chat,
                payload: opened.payload,
                launcher: _launcher,
                // A chat from a file goes back to the page that chose it.
                onClose: widget.opened == null
                    ? () => setState(() => _opened = null)
                    : null,
              ),
      ),
    );
  }

  /// Every port the page needs for [opened], as the app's `main` binds its.
  static List<Override> _bindings(OpenedChat opened) => [
    ...transcriptOverrides,
    fileSystemProvider.overrideWithValue(opened.fs),
    transcriptHostProvider.overrideWithValue(
      SharedChatHost(opened.chat, store: opened.store, config: opened.config),
    ),
    transcriptHandOffProvider.overrideWithValue(SharedChatHandOff.new),
    fileHandoffProvider.overrideWithValue(WebFileHandoff(opened.fs)),
    linkOpenerProvider.overrideWithValue(
      WebLinkOpener(opened.fs, opened.store, _launcher),
    ),
  ];
}

class _NotAShare extends StatelessWidget {
  const _NotAShare();

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(child: Text("This link is incomplete or not a shared chat.")),
  );
}
