import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:entoli_app/app/pull_request_watch.dart";
import "package:entoli_app/app/selection.dart";
import "package:entoli_app/data/pull_requests/pull_request_finder.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/shell.dart"
    show ShellResult, UnavailableShell;
import "package:entoli_shell/host_project_folders.dart";
import "package:fake_async/fake_async.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";

import "../data/builtin/builtin_fakes.dart" show FakeShell;
import "../fakes.dart" show FakeChatStore;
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

  test("a chat's are looked up as its turn starts and as it ends", () async {
    final id = await newChat();

    app.backend.runningTurns.value = {id};
    await watch.refresh(id);
    expect(await saved(id), [_open]);

    finder.found = [_merged];
    app.backend.runningTurns.value = const {};
    await watch.refresh(id);
    expect(await saved(id), [_merged]);

    expect(finder.asked, [id, id]);
    expect(changes, 2);
  });

  test("a merge shows in the list as the chat's next turn starts", () async {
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

    app.backend.runningTurns.value = {id};

    await shown.future;
  });

  test("opening a chat looks its pull requests up", () async {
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

    app.container.read(selectedChatIdProvider.notifier).select(id);

    await shown.future;
  });

  test(
    "a chat is looked up on open, at most once every thirty seconds",
    () async {
      final id = await newChat();
      var now = DateTime(2026, 1, 1, 12);
      final opened = PullRequestWatch(
        app.repo,
        finder,
        app.backend.runningTurns,
        onChanged: () {},
        clock: Clock(() => now),
      );
      addTearDown(opened.dispose);

      await opened.opened(id);
      expect(finder.asked, [id]);

      now = now.add(const Duration(seconds: 29));
      await opened.opened(id);
      expect(finder.asked, [id]);

      now = now.add(const Duration(seconds: 1));
      finder.found = [_merged];
      await opened.opened(id);
      expect(finder.asked, [id, id]);
      expect(await saved(id), [_merged]);
    },
  );

  test(
    "the five most recently updated chats are looked up every three minutes",
    () async {
      final app = TestApp.create(store: FakeChatStore());
      addTearDown(app.dispose);
      final ids = <String>[];
      for (var i = 0; i < 6; i++) {
        final chat = await app.repo.createChat();
        await app.repo.saveState(
          chat.state.copyWith(updatedAt: DateTime(2026, 1, 1, i)),
        );
        ids.add(chat.state.id);
      }
      final finder = _Finder();
      fakeAsync((async) {
        final watch = PullRequestWatch(
          app.repo,
          finder,
          app.backend.runningTurns,
          onChanged: () {},
        );
        async.flushMicrotasks();
        expect(finder.asked, isEmpty);

        async.elapse(const Duration(minutes: 3));
        async.flushMicrotasks();
        expect(finder.asked, ids.reversed.take(5).toList());

        finder.asked.clear();
        async.elapse(const Duration(minutes: 3));
        async.flushMicrotasks();
        expect(finder.asked, ids.reversed.take(5).toList());

        watch.dispose();
      });
    },
  );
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
