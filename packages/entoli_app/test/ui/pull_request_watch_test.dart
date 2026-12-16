import "dart:async";
import "dart:convert";

import "package:entoli_app/app/pull_request_watch.dart";
import "package:entoli_app/data/pull_requests/pull_request_finder.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/shell.dart"
    show ShellResult, UnavailableShell;
import "package:entoli_shell/host_project_folders.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";

import "../data/builtin/builtin_fakes.dart" show FakeShell;
import "../harness.dart";

const _open = PullRequest(
  url: "https://github.com/me/app/pull/1",
  number: 1,
  title: "One",
  state: PullRequestState.open,
);
final _merged = _open.copyWith(state: PullRequestState.merged);

void main() {
  late TestApp app;
  late _Finder finder;
  late PullRequestWatch watch;
  late int changes;

  setUp(() {
    app = TestApp.create();
    finder = _Finder();
    changes = 0;
    watch = PullRequestWatch(
      app.repo,
      finder,
      app.backend.runningTurns,
      chats: app.repo.listChats,
      onChanged: () => changes++,
    );
  });
  tearDown(() {
    watch.dispose();
    app.dispose();
  });

  Future<String> newChat() async => (await app.repo.createChat()).state.id;

  Future<List<PullRequest>> saved(String id) async =>
      (await app.repo.loadState(id))!.pullRequests;

  test("a chat's are looked up as its turn ends", () async {
    final id = await newChat();

    app.backend.runningTurns.value = {id};
    expect(finder.asked, isEmpty);
    app.backend.runningTurns.value = const {};
    await watch.refresh(id);

    expect(await saved(id), [_open]);
    expect(changes, 1);
  });

  test("only a chat with an open one is asked about again", () async {
    final open = await newChat();
    final merged = await newChat();
    await watch.refresh(open);
    finder.found = [_merged];
    await watch.refresh(merged);
    finder.asked.clear();

    await watch.refreshOpen();

    expect(finder.asked, [open]);
    expect(await saved(open), [_merged]);
  });

  test("a merge shows in the list on coming back to the app", () async {
    final app = TestApp.create(shell: _mergedShell());
    addTearDown(app.dispose);
    final id = (await app.repo.createChat()).state.id;
    await app.repo.setPullRequests(id, [_open]);
    final shown = Completer<void>();
    app.container
      ..read(pullRequestWatchProvider)
      ..listen(chatListProvider, (_, chats) {
        final listed = chats.value?.single.pullRequests;
        if (listed?.single == _merged && !shown.isCompleted) shown.complete();
      });

    app.container.read(appResumesProvider.notifier).resumed();

    await shown.future;
  });
}

/// Commands on the host, where `gh` says every pull request is merged.
FakeShell _mergedShell() => FakeShell(
  (_) => ShellResult(
    returnCode: 0,
    output: jsonEncode({..._merged.toJson(), "state": "MERGED"}),
  ),
  folders: const HostProjectFolders(UnavailableShell(), LocalFileSystem()),
);

class _Finder implements PullRequestFinder {
  List<PullRequest> found = const [_open];

  /// The chats asked about.
  final asked = <String>[];

  @override
  Future<List<PullRequest>> find(ChatState chat) async {
    asked.add(chat.id);
    return found;
  }
}
