import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;

import "../../model/file_handoff.dart";
import "../../model/l10n/translation.dart";
import "../../model/workspace.dart";
import "../../transcript/handoff.dart";
import "../../transcript/storage.dart";
import "../translation.dart";
import "../widgets/busy.dart";
import "../widgets/dialogs.dart";
import "../widgets/discard_guard.dart";
import "../widgets/empty_pane.dart";
import "../widgets/nav_drawer.dart" show navBreakpoint;
import "../widgets/page_bar.dart";
import "../widgets/side_panel_frame.dart";
import "../widgets/text_file_page.dart";
import "workspace_tree.dart";
import "workspace_tree_view.dart";

export "workspace_tree_view.dart" show WorkspaceEmpty;

/// Opens the explorer at [root] on this device, its sidebar saying [title].
Future<void> openWorkspace(
  BuildContext context, {
  required String root,
  required String title,
  bool readOnly = false,
  WorkspaceEmpty? whenEmpty,
}) {
  final workspace = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(workspaceProvider);
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => WorkspacePage(
        workspace: workspace,
        root: root,
        title: title,
        readOnly: readOnly,
        whenEmpty: whenEmpty,
      ),
    ),
  );
}

/// A workspace: its tree in the sidebar, the way the chat page has its chats,
/// and the file picked from it open in the main view. Listing, creating a
/// folder and deleting are on every platform; the routes out of the app are
/// `FileHandoff`'s, and each is offered only where it leads somewhere — see
/// AGENTS.md, "The workspace explorer".
class WorkspacePage extends ConsumerStatefulWidget {
  const WorkspacePage({
    super.key,
    required this.workspace,
    required this.root,
    required this.title,
    this.readOnly = false,
    this.whenEmpty,
    this.banner,
  });

  /// What [root] is in.
  final Workspace workspace;

  /// The folder the explorer cannot go above.
  final String root;

  /// What the sidebar says: whose workspace this is.
  final String title;

  /// Browsed and read, nothing made or deleted: a shared chat's workspace.
  final bool readOnly;

  /// What an empty workspace says. Null is that the agent's files land here.
  final WorkspaceEmpty? whenEmpty;

  /// Over the open file, or the tree where that is the page: whose device
  /// the files are on.
  final Widget? banner;

  @override
  ConsumerState<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends ConsumerState<WorkspacePage>
    implements WorkspaceActions {
  late final _workspace = widget.workspace;
  late final _tree = WorkspaceTree(_workspace, widget.root);

  /// A notifier rather than state: the bar is two logical pixels, and a
  /// `setState` for it would rebuild the tree twice per tap.
  final _busy = ValueNotifier(false);

  /// Whether the open file has unsaved edits, which leaving it asks about.
  final _edited = ValueNotifier(false);

  FileHandoff get _handoff => ref.read(fileHandoffProvider);

  @override
  void initState() {
    super.initState();
    _tree.read(_tree.root);
  }

  @override
  void dispose() {
    _tree.dispose();
    _busy.dispose();
    _edited.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() work) =>
      whileBusy(context, _busy, work);

  /// Whether the open file may be left: nothing unsaved, or the user says so.
  Future<bool> _mayLeaveFile() async =>
      !_edited.value ||
      await confirmDiscard(
        context,
        title: TextFileView.discardTitle.said(context.tr),
        message: TextFileView.discardMessage(
          context.tr,
          p.basename(_tree.opened!),
        ),
      );

  /// Bumped for each file shown, keying its view: a rename moves the open
  /// file without reopening it, so what is typed in it stays.
  var _showing = 0;

  void _show(String? path) {
    _edited.value = false;
    _showing++;
    _tree.opened = path;
  }

  Future<void> _closeFile() async {
    if (await _mayLeaveFile() && mounted) _show(null);
  }

  /// The name said text and the bytes disagree: back to the tree, and the
  /// file to another app.
  void _notText() {
    final path = _tree.opened!;
    _show(null);
    _guard(() => _handoff.open(path));
  }

  @override
  bool get canChange => !widget.readOnly;

  @override
  bool get canShare => _workspace.isOnDevice && _handoff.canShare;

  @override
  bool get canOpenElsewhere => _workspace.isOnDevice;

  @override
  Phrase? get fileManager =>
      _workspace.isOnDevice ? _handoff.fileManager : null;

  /// A text file is read here and everything else is another app's; the
  /// name is all this can decide on, and the view hands back what is not.
  /// With no app to hand it to, the view says so.
  @override
  Future<void> openFile(WorkspaceNode file) => _open(file.path);

  Future<void> _open(String path) async {
    if (canOpenElsewhere && !looksTextual(p.basename(path))) {
      return _guard(() => _handoff.open(path));
    }
    if (path == _tree.opened) return;
    if (_tree.opened != null && !await _mayLeaveFile()) return;
    if (mounted) _show(path);
  }

  @override
  Future<void> newFolder(String dir) async {
    final name = await _askName(context.tr.view.newFolder);
    if (name == null || !mounted) return;
    await _guard(() async {
      await _workspace.createFolder(dir, name);
      await _tree.reveal(dir);
    });
  }

  @override
  Future<void> newFile(String dir) async {
    final name = await _askName(context.tr.view.newFile);
    if (name == null || !mounted) return;
    String? made;
    await _guard(() async {
      made = await _workspace.createFile(dir, name);
      // A name with a slash made folders on the way; the file's own shows.
      await _tree.reveal(p.dirname(made!));
    });
    // An empty file of a kind not read here is nothing to hand another app.
    if (made case final path? when mounted && looksTextual(p.basename(path))) {
      await _open(path);
    }
  }

  Future<String?> _askName(String title) => promptForText(
    context,
    title: title,
    initial: "",
    hint: context.tr.common.nameLabel,
    confirmLabel: context.tr.view.create,
  );

  @override
  Future<void> delete(List<String> paths, {bool folder = true}) async {
    if (paths.isEmpty) return;
    final agreed = await confirm(
      context,
      title: paths.length == 1
          ? context.tr.view.deleteName(name: p.basename(paths.first))
          : context.tr.view.deleteNItems(n: paths.length),
      message: folder
          ? context.tr.view.aFolderGoesWithEverything
          : context.tr.view.thisCannotBeUndone,
      confirmLabel: context.tr.common.delete,
      destructive: true,
    );
    if (!agreed || !mounted) return;
    await _guard(() async {
      await _workspace.deleteEntries(paths);
      // A file deleted under the view is gone, edits and all.
      if (_tree.opened case final opened?
          when paths.any((d) => d == opened || p.isWithin(d, opened))) {
        _show(null);
      }
      _tree.clearSelection();
      await _tree.reread(paths);
    });
  }

  @override
  Future<void> share(List<String> paths) async {
    if (paths.isEmpty) return;
    await _guard(() => _handoff.export(paths));
    if (mounted) _tree.clearSelection();
  }

  @override
  Future<void> openElsewhere(String path) => _guard(() => _handoff.open(path));

  @override
  Future<void> rename(WorkspaceNode node) async {
    final name = await promptForText(
      context,
      title: context.tr.common.rename,
      initial: node.name,
      hint: context.tr.common.nameLabel,
      confirmLabel: context.tr.common.rename,
    );
    if (name == null || name == node.name || !mounted) return;
    await _guard(() async {
      final from = node.path;
      final to = await _workspace.rename(from, name);
      // The open file goes with it, edits and all: its view is keyed per open.
      _tree.moved(from, to);
      await _tree.reread([to]);
    });
  }

  @override
  Future<void> showInFileManager(String dir) =>
      _guard(() => _handoff.reveal(dir));

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // Measured as the frame measures: narrow, the open file is a page in
    // front of the tree, and back returns to the tree through the frame.
    builder: (context, box) => _layout(box.maxWidth < navBreakpoint),
  );

  Widget _layout(bool narrow) => ListenableBuilder(
    listenable: Listenable.merge([_tree, _edited]),
    // Its own builder listens to the tree; this one need not rebuild it.
    child: WorkspaceTreePanel(
      tree: _tree,
      title: widget.title,
      actions: this,
      busy: _busy,
      whenEmpty: widget.whenEmpty,
      banner: narrow ? widget.banner : null,
    ),
    builder: (context, panel) {
      final opened = _tree.opened;
      final fileInFront = narrow && opened != null;
      return PopScope(
        canPop: !_tree.selecting && !_edited.value && !fileInFront,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || fileInFront) return;
          if (_tree.selecting) return _tree.clearSelection();
          if (await _mayLeaveFile() && context.mounted) {
            Navigator.of(context).pop();
          }
        },
        child: SidePanelFrame(
          narrow: SidePanelNarrow.page(
            contentShown: opened != null,
            onHideContent: _closeFile,
          ),
          panel: panel!,
          child: opened == null
              ? Column(
                  children: [
                    ?widget.banner,
                    Expanded(
                      child: EmptyPane(
                        icon: Icons.description_outlined,
                        title: context.tr.view.noFileOpen,
                        detail: context.tr.view.pickAFileInThe,
                      ),
                    ),
                  ],
                )
              : TextFileView(
                  key: ValueKey(_showing),
                  document: FileDocument(opened, workspace: _workspace),
                  banner: widget.banner,
                  name: p.basename(opened),
                  readOnly: widget.readOnly,
                  edited: _edited,
                  onNotText: canOpenElsewhere ? _notText : null,
                  leading: narrow ? PageLeading.back : PageLeading.none,
                  onBack: narrow ? _closeFile : null,
                  spreadMenu: !narrow,
                ),
        ),
      );
    },
  );
}
